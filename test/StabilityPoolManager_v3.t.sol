// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";

import {IMinter_v4} from "@harbor/interfaces/IMinter_v4.sol";
import {IMultipleRewardAccumulator_v3} from "@harbor/interfaces/IMultipleRewardAccumulator_v3.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {Minter_v4} from "@harbor/minter/Minter_v4.sol";
import {StabilityPoolManager_v3} from "@harbor/minter/StabilityPoolManager_v3.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {HarborDeployRun} from "@harbor-test/HarborDeployRun.sol";
import {TestStabilityPoolManagerSetUp_rebalanceThreshold130} from "@harbor-test/StabilityPoolManager.t.sol";
import {TestMinterMarketConfig} from "@harbor-test/config/TestMinterMarketConfig.sol";
import {TestMinterMarketConfig_rebalanceThreshold130} from "@harbor-test/config/TestMinterMarketConfig_rebalanceThreshold130.sol";
import {MarketDeployRun} from "@harbor-test/harness/MarketDeployRun.sol";
import {MockStabilityPoolMarketDeployRun} from "@harbor-test/harness/MockStabilityPoolMarketDeployRun.sol";
import {MockWrappedPriceOracle} from "@harbor-test/mocks/MockWrappedPriceOracle.sol";

/// @notice The unit-test market cut with `Minter_v4` as its minter and `StabilityPoolManager_v3` as its manager, both
///         installed through the deploy's own override points.
contract MinterV4ManagerV3MarketDeployRun is MockStabilityPoolMarketDeployRun {
    constructor(
        address owner_,
        address treasury_,
        TestMinterMarketConfig marketConfig_
    ) MockStabilityPoolMarketDeployRun(owner_, treasury_, HarborDeployRun.Cut.Market, marketConfig_) {}

    function deployMinterImplementation(
        DeploymentTypes.State memory stateData,
        string memory key,
        MarketAddresses memory addresses
    ) internal override returns (address impl) {
        impl = address(new Minter_v4(addresses.wrappedCollateral, addresses.pegged, addresses.leveraged));
        _recordImplementation(stateData, key, "@harbor/minter/Minter_v4.sol", "Minter_v4", impl);
    }

    function deployStabilityPoolManagerImplementation(
        DeploymentTypes.State memory stateData,
        string memory key,
        MarketAddresses memory addresses
    ) internal override returns (address impl) {
        impl = address(
            new StabilityPoolManager_v3(
                addresses.minter,
                addresses.wrappedCollateral,
                addresses.pegged,
                addresses.leveraged,
                addresses.collateralPool,
                addresses.leveragedPool
            )
        );
        _recordImplementation(
            stateData,
            key,
            "@harbor/minter/StabilityPoolManager_v3.sol",
            "StabilityPoolManager_v3",
            impl
        );
    }
}

/// @notice What `StabilityPoolManager_v3` changes: it reads the Minter's count from the pegged token, so it runs a
///         market whose Minter keeps no count of its own.
/// @dev The collateral is priced at 2000 pegged tokens, at a rate of 1. The market holds 125 collateral tokens of
///      backing against 200,000 pegged tokens, a ratio of 1.25, below the rebalance threshold of 1.3.
contract TestStabilityPoolManagerV3 is TestStabilityPoolManagerSetUp_rebalanceThreshold130 {
    function newDeployRun() internal override returns (MarketDeployRun) {
        return
            new MinterV4ManagerV3MarketDeployRun(
                owner(),
                treasury(),
                new TestMinterMarketConfig_rebalanceThreshold130()
            );
    }

    function setUp() public override {
        super.setUp();
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(2000 ether, 1 ether);
        setUp_collateral(100 ether, 25 ether, user);
    }

    function _deposit(address pool, uint256 amount) internal {
        vm.startPrank(user);
        IERC20(peggedToken).approve(pool, amount);
        IStabilityPool_v3(pool).deposit(amount, user, 0);
        vm.stopPrank();
    }

    function _peggedInThePools() internal view returns (uint256) {
        return
            IERC20(peggedToken).balanceOf(stabilityPoolCollateral) +
            IERC20(peggedToken).balanceOf(stabilityPoolLeveraged);
    }

    /// The manager answers whether a rebalance is offered for a Minter that keeps no count of its own, from the
    /// pegged token's count: offered below the threshold with deposits to give, and not above it.
    function test_rebalanceable_readsTheCountFromTheToken() public {
        _deposit(stabilityPoolCollateral, 50_000 ether);
        assertEq(
            IStabilityPoolManager_v2(stabilityPoolManager).rebalanceThreshold(),
            1.3 ether,
            "fixture: a threshold of 1.3"
        );
        assertEq(IMinter_v4(minter).collateralRatio(), 1.25 ether, "fixture: a ratio of 1.25");

        assertTrue(IStabilityPoolManager_v2(stabilityPoolManager).rebalanceable(), "below the threshold: offered");

        // 125 x 2400 / 200,000
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(2400 ether, 1 ether);
        assertEq(IMinter_v4(minter).collateralRatio(), 1.5 ether, "fixture: a ratio of 1.5");
        assertFalse(IStabilityPoolManager_v2(stabilityPoolManager).rebalanceable(), "above the threshold: not offered");
    }

    /// Below the peg, with more deposited in the pools than the Minter minted - the rest minted by the token's other
    /// market - a rebalance takes the Minter's whole count from the pools, and no more: they keep the rest.
    function test_rebalance_sizesEachLegWithinTheTokensCount() public {
        uint256 count = IPeggedToken_v1(peggedToken).mintedBy(minter);
        assertEq(count, 200_000 ether, "fixture: 200,000 pegged tokens minted");
        _mintPegged(user, count);
        _deposit(stabilityPoolCollateral, count / 2);
        _deposit(stabilityPoolLeveraged, count);
        // 125 x 1440 / 200,000
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(1440 ether, 1 ether);
        assertEq(IMinter_v4(minter).collateralRatio(), 0.9 ether, "fixture: a ratio of 0.9, below the peg");
        uint256 inThePoolsBefore = _peggedInThePools();
        assertGt(inThePoolsBefore, count, "fixture: the pools hold more than the Minter minted");

        IStabilityPoolManager_v2(stabilityPoolManager).rebalance(bountyReceiver, 0);

        assertEq(IPeggedToken_v1(peggedToken).mintedBy(minter), 0, "the Minter's whole count is taken");
        assertEq(inThePoolsBefore - _peggedInThePools(), count, "the pools give up exactly that count");
        assertEq(IMinter_v4(minter).collateralTokenBalance(), 0, "and are paid the whole backing");
    }

    /// Below the peg, a pool that can give more than the Minter minted, and is held by its `maxLiquidationReward`, is
    /// sized at what that reward pays for out of the Minter's count. So its shortfall slides to the other pool, and the
    /// rebalance still takes the whole count.
    function test_rebalance_aPoolHeldByItsMaxLiquidationReward_passesItsShortfallWithinTheTokensCount() public {
        uint256 count = IPeggedToken_v1(peggedToken).mintedBy(minter);
        assertEq(count, 200_000 ether, "fixture: 200,000 pegged tokens minted");
        _mintPegged(user, 2 * count);
        _deposit(stabilityPoolCollateral, count);
        _deposit(stabilityPoolLeveraged, 2 * count);
        // 125 x 1440 / 200,000
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(1440 ether, 1 ether);
        assertEq(IMinter_v4(minter).collateralRatio(), 0.9 ether, "fixture: a ratio of 0.9, below the peg");
        assertGt(
            IStabilityPool_v3(stabilityPoolLeveraged).maxAssetLoss(),
            count,
            "fixture: the leveraged pool can give more than the Minter minted"
        );
        // The whole count redeems for the whole backing, so a fifth of the backing pays for a fifth of the count.
        // slither-disable-next-line unused-return no pegged is converted, so no leveraged is minted
        (uint256 forTheCount, ) = IMinter_v4(minter).freeRedeemDryRun(count, 0);
        assertEq(forTheCount, 125 ether, "fixture: the whole count redeems for the whole backing");
        vm.mockCall(
            stabilityPoolLeveraged,
            abi.encodeWithSelector(IMultipleRewardAccumulator_v3.maxLiquidationReward.selector),
            abi.encode(forTheCount / 5)
        );
        uint256 collateralPoolBefore = IERC20(peggedToken).balanceOf(stabilityPoolCollateral);
        uint256 leveragedPoolBefore = IERC20(peggedToken).balanceOf(stabilityPoolLeveraged);

        IStabilityPoolManager_v2(stabilityPoolManager).rebalance(bountyReceiver, 0);

        assertEq(
            leveragedPoolBefore - IERC20(peggedToken).balanceOf(stabilityPoolLeveraged),
            count / 5,
            "the leveraged pool gives what its maxLiquidationReward pays for"
        );
        assertEq(
            collateralPoolBefore - IERC20(peggedToken).balanceOf(stabilityPoolCollateral),
            count - count / 5,
            "the collateral pool gives the rest"
        );
        assertEq(IPeggedToken_v1(peggedToken).mintedBy(minter), 0, "the Minter's whole count is taken");
    }
}
