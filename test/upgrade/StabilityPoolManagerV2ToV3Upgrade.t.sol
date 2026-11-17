// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IBaoOwnable} from "@bao/interfaces/IBaoOwnable.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";

import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {IYieldVaultManager} from "@harbor/interfaces/IYieldVaultManager.sol";
import {Minter_v3} from "@harbor/minter/Minter_v3.sol";
import {Minter_v4} from "@harbor/minter/Minter_v4.sol";
import {StabilityPoolManager_v2} from "@harbor/minter/StabilityPoolManager_v2.sol";
import {StabilityPoolManager_v3} from "@harbor/minter/StabilityPoolManager_v3.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {HarborDeployRun} from "@harbor-test/HarborDeployRun.sol";
import {TestStabilityPoolManagerSetUp_rebalanceThreshold130} from "@harbor-test/StabilityPoolManager.t.sol";
import {TestMinterMarketConfig} from "@harbor-test/config/TestMinterMarketConfig.sol";
import {TestMinterMarketConfig_rebalanceThreshold130} from "@harbor-test/config/TestMinterMarketConfig_rebalanceThreshold130.sol";
import {MarketDeployRun} from "@harbor-test/harness/MarketDeployRun.sol";
import {MockStabilityPoolMarketDeployRun} from "@harbor-test/harness/MockStabilityPoolMarketDeployRun.sol";
import {MockWrappedPriceOracle} from "@harbor-test/mocks/MockWrappedPriceOracle.sol";
import {MockYieldVault} from "@harbor-test/mocks/MockYieldVault.sol";

/// @notice The unit-test market cut with `Minter_v3` as its minter and `StabilityPoolManager_v2` as its manager, both
///         installed through the deploy's own override points, whatever versions the deploy builds.
contract MinterV3ManagerV2MarketDeployRun is MockStabilityPoolMarketDeployRun {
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
        impl = address(new Minter_v3(addresses.wrappedCollateral, addresses.pegged, addresses.leveraged));
        _recordImplementation(stateData, key, "@harbor/minter/Minter_v3.sol", "Minter_v3", impl);
    }

    function deployStabilityPoolManagerImplementation(
        DeploymentTypes.State memory stateData,
        string memory key,
        MarketAddresses memory addresses
    ) internal override returns (address impl) {
        impl = address(
            new StabilityPoolManager_v2(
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
            "@harbor/minter/StabilityPoolManager_v2.sol",
            "StabilityPoolManager_v2",
            impl
        );
    }
}

/// @notice Upgrading a StabilityPoolManager from v2 to v3 works, and preserves everything the contract exposes.
/// @dev The PENDING upgrade: mainnet runs `StabilityPoolManager_v2` and `StabilityPoolManager_v3` is this repo's
///      source. A fixture the deploy builds, not forked state: the upgrade MECHANICS - the proxy accepts the new
///      implementation, the terms, the receiver and the registered yield vaults survive it, and the manager still
///      rebalances afterwards, with its Minter on v3 and on v4.
///
///      The collateral is priced at 2000 pegged tokens, at a rate of 1: 125 collateral tokens of backing against
///      200,000 pegged tokens, a ratio of 1.25, below the rebalance threshold of 1.3.
contract StabilityPoolManagerV2ToV3UpgradeTest is TestStabilityPoolManagerSetUp_rebalanceThreshold130 {
    function newDeployRun() internal override returns (MarketDeployRun) {
        return
            new MinterV3ManagerV2MarketDeployRun(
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

    /// @dev A plain implementation swap: the proxy has consumed its initializer as v2, so the storage layouts have to
    ///      line up on their own.
    function _upgradeManagerToV3() private {
        address implementation = address(
            new StabilityPoolManager_v3(
                minter,
                wrappedCollateralToken,
                peggedToken,
                leveragedToken,
                stabilityPoolCollateral,
                stabilityPoolLeveraged
            )
        );
        vm.startPrank(owner());
        UUPSUpgradeable(stabilityPoolManager).upgradeToAndCall(implementation, "");
        vm.stopPrank();
    }

    function _upgradeMinterToV4() private {
        address implementation = address(new Minter_v4(wrappedCollateralToken, peggedToken, leveragedToken));
        vm.startPrank(owner());
        UUPSUpgradeable(minter).upgradeToAndCall(implementation, "");
        vm.stopPrank();
    }

    /// @dev Everything the manager exposes that the upgrade must not disturb.
    struct ManagerState {
        uint256 rebalanceBountyRatio;
        uint256 rebalanceBountyCeiling;
        uint256 rebalanceCutRatio;
        uint256 rebalanceThreshold;
        uint256 harvestBountyRatio;
        uint256 harvestBountyCeiling;
        uint256 harvestCutRatio;
        address feeReceiver;
        address owner;
        uint256 yieldVaultCount;
        address firstYieldVault;
    }

    function _readManagerState() private view returns (ManagerState memory state) {
        state.rebalanceBountyRatio = IStabilityPoolManager_v2(stabilityPoolManager).rebalanceBountyRatio();
        state.rebalanceBountyCeiling = IStabilityPoolManager_v2(stabilityPoolManager).rebalanceBountyCeiling();
        state.rebalanceCutRatio = IStabilityPoolManager_v2(stabilityPoolManager).rebalanceCutRatio();
        state.rebalanceThreshold = IStabilityPoolManager_v2(stabilityPoolManager).rebalanceThreshold();
        state.harvestBountyRatio = IStabilityPoolManager_v2(stabilityPoolManager).harvestBountyRatio();
        state.harvestBountyCeiling = IStabilityPoolManager_v2(stabilityPoolManager).harvestBountyCeiling();
        state.harvestCutRatio = IStabilityPoolManager_v2(stabilityPoolManager).harvestCutRatio();
        state.feeReceiver = IStabilityPoolManager_v2(stabilityPoolManager).feeReceiver();
        state.owner = IBaoOwnable(stabilityPoolManager).owner();
        state.yieldVaultCount = IYieldVaultManager(stabilityPoolManager).yieldVaultCount();
        state.firstYieldVault = IYieldVaultManager(stabilityPoolManager).yieldVault(0);
    }

    function _deposit(address pool, uint256 amount) internal {
        vm.startPrank(user);
        IERC20(peggedToken).approve(pool, amount);
        IStabilityPool_v3(pool).deposit(amount, user, 0);
        vm.stopPrank();
    }

    /// The fixture really is replaced: without this every comparison could pass on an upgrade that did nothing.
    function test_theUpgradeActuallyReplacesTheImplementation() public {
        bytes32 implementationSlot = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;
        address before = address(uint160(uint256(vm.load(stabilityPoolManager, implementationSlot))));

        _upgradeManagerToV3();

        address afterUpgrade = address(uint160(uint256(vm.load(stabilityPoolManager, implementationSlot))));
        assertNotEq(afterUpgrade, before, "the proxy points at a different implementation");
        assertGt(afterUpgrade.code.length, 0, "and that implementation exists");
    }

    /// Every term, the threshold, the fee receiver, the owner and the registered yield vaults survive the upgrade,
    /// each set away from its deployed value first so a reset would show.
    function test_upgradeFromV2_termsAndYieldVaultsSurvive() public {
        address managerFeeReceiver = makeAddr("managerFeeReceiver");
        address yieldVault = address(new MockYieldVault(false));
        vm.startPrank(owner());
        IStabilityPoolManager_v2(stabilityPoolManager).updateHarvestConfig(0.01 ether, 2 ether, 0.03 ether);
        IStabilityPoolManager_v2(stabilityPoolManager).updateRebalanceConfig(0.02 ether, 3 ether, 0.04 ether);
        IStabilityPoolManager_v2(stabilityPoolManager).updateRebalanceThreshold(1.4 ether);
        IStabilityPoolManager_v2(stabilityPoolManager).updateFeeReceiver(managerFeeReceiver);
        IYieldVaultManager(stabilityPoolManager).addYieldVault(yieldVault);
        vm.stopPrank();
        ManagerState memory before = _readManagerState();
        assertEq(before.rebalanceThreshold, 1.4 ether, "fixture: the threshold moved");
        assertEq(before.firstYieldVault, yieldVault, "fixture: the yield vault registered");

        _upgradeManagerToV3();
        ManagerState memory afterUpgrade = _readManagerState();

        assertEq(afterUpgrade.rebalanceBountyRatio, before.rebalanceBountyRatio, "rebalance bounty ratio");
        assertEq(afterUpgrade.rebalanceBountyCeiling, before.rebalanceBountyCeiling, "rebalance bounty ceiling");
        assertEq(afterUpgrade.rebalanceCutRatio, before.rebalanceCutRatio, "rebalance cut ratio");
        assertEq(afterUpgrade.rebalanceThreshold, before.rebalanceThreshold, "rebalance threshold");
        assertEq(afterUpgrade.harvestBountyRatio, before.harvestBountyRatio, "harvest bounty ratio");
        assertEq(afterUpgrade.harvestBountyCeiling, before.harvestBountyCeiling, "harvest bounty ceiling");
        assertEq(afterUpgrade.harvestCutRatio, before.harvestCutRatio, "harvest cut ratio");
        assertEq(afterUpgrade.feeReceiver, before.feeReceiver, "fee receiver");
        assertEq(afterUpgrade.owner, before.owner, "owner");
        assertEq(afterUpgrade.yieldVaultCount, before.yieldVaultCount, "yield vault count");
        assertEq(afterUpgrade.firstYieldVault, before.firstYieldVault, "the yield vault");
    }

    /// The upgraded manager answers for its Minter still on v3, and rebalances once the Minter is on v4 as well: the
    /// order of an upgrade that moves the manager first.
    function test_upgradeFromV2_rebalancesWithTheMinterOnV3ThenOnV4() public {
        _deposit(stabilityPoolCollateral, 50_000 ether);

        _upgradeManagerToV3();
        assertTrue(IStabilityPoolManager_v2(stabilityPoolManager).rebalanceable(), "offered with the Minter on v3");

        _upgradeMinterToV4();
        assertTrue(IStabilityPoolManager_v2(stabilityPoolManager).rebalanceable(), "offered with the Minter on v4");
        uint256 countBefore = IPeggedToken_v1(peggedToken).mintedBy(minter);
        uint256 liquidated = IStabilityPoolManager_v2(stabilityPoolManager).rebalance(bountyReceiver, 0);

        assertGt(liquidated, 0, "the rebalance takes pegged");
        assertEq(IPeggedToken_v1(peggedToken).mintedBy(minter), countBefore - liquidated, "from the Minter's count");
    }
}
