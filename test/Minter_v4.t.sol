// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IMintable} from "@bao/interfaces/IMintable.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";

import {IMinter_v4} from "@harbor/interfaces/IMinter_v4.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IPeggedTokenMarket_v1} from "@harbor/interfaces/IPeggedTokenMarket_v1.sol";
import {Minter_v4} from "@harbor/minter/Minter_v4.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {HarborDeployRun} from "@harbor-test/HarborDeployRun.sol";
import {TestMinterSetUp} from "@harbor-test/Minter_base.t.sol";
import {TestMinterMarketConfig} from "@harbor-test/config/TestMinterMarketConfig.sol";
import {MarketDeployRun} from "@harbor-test/harness/MarketDeployRun.sol";
import {MockPeggedTokenMarket} from "@harbor-test/mocks/MockPeggedTokenMarket.sol";
import {MockWrappedPriceOracle} from "@harbor-test/mocks/MockWrappedPriceOracle.sol";

/// @notice The unit-test market's deploy run with `Minter_v4` as its minter, installed through the deploy's own
///         override point.
contract MinterV4MarketDeployRun is MarketDeployRun {
    constructor(
        address owner_,
        address treasury_,
        TestMinterMarketConfig marketConfig_
    ) MarketDeployRun(owner_, treasury_, HarborDeployRun.Cut.Minter, marketConfig_) {}

    function deployMinterImplementation(
        DeploymentTypes.State memory stateData,
        string memory key,
        MarketAddresses memory addresses
    ) internal override returns (address impl) {
        impl = address(new Minter_v4(addresses.wrappedCollateral, addresses.pegged, addresses.leveraged));
        _recordImplementation(stateData, key, "@harbor/minter/Minter_v4.sol", "Minter_v4", impl);
    }
}

/// @notice What `Minter_v4` changes: the market's count is the pegged token's, the fee-paying pegged redeem is the
///         pegged token's alone and burns a part it pays nothing for, and the fee-paying pegged mints refuse while
///         the pegged token's fair value is below 1.
/// @dev Every test prices the collateral at 2000 pegged tokens, at a rate of 1. A wei of pegged is then worth a
///      two-thousandth of a wei of collateral, so a redemption of it pays nothing.
contract TestMinterV4 is TestMinterSetUp {
    address user;

    function newDeployRun() internal override returns (MarketDeployRun) {
        return new MinterV4MarketDeployRun(owner(), treasury(), new TestMinterMarketConfig());
    }

    function setUp() public override {
        super.setUp();
        user = makeAddr("user");
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(2000 ether, 1 ether);
    }

    /// @dev The market with 180 collateral tokens of backing and 200,000 pegged tokens minted, a ratio of 1.8, and
    ///      the other market of the pegged token with as many minted, priced at `otherPrice`. The fair value is then
    ///      the average of 1 and `otherPrice`.
    function _twoMarkets(uint256 otherPrice) internal {
        setUp_collateral(100 ether, 80 ether, user);
        _mintPegged(user, 200_000 ether);
        MockPeggedTokenMarket(otherMarket).setPrice(otherPrice);
        MockPeggedTokenMarket(otherMarket).setWrappedPerPegged(1 ether);
    }

    /// The market's count is the pegged token's: a count moved on the token alone, with nothing deposited, moves the
    /// collateral ratio, the pegged token's price and the leverage cap, in the Minter and in its dry runs.
    function test_theMintersCountIsTheTokens() public {
        setUp_collateral(100 ether, 80 ether, user);
        uint256 backing = IMinter_v4(minter).collateralTokenBalance();
        uint256 count = IPeggedToken_v1(peggedToken).mintedBy(minter);
        assertEq(backing, 180 ether, "fixture: 180 collateral tokens of backing");
        assertEq(count, 200_000 ether, "fixture: 200,000 pegged tokens minted");
        assertEq(IMinter_v4(minter).collateralRatio(), 1.8 ether, "fixture: a ratio of 1.8");
        assertTrue(IMinter_v4(minter).leveragedMintable(), "fixture: leverage is sold");
        // slither-disable-next-line unused-return only the amounts used and minted are asserted
        (, , , uint256 usedBefore, uint256 mintedBefore, , ) = IMinter_v4(minter).mintLeveragedTokenDryRun(1 ether);
        assertGt(mintedBefore, 0, "fixture: the dry run forecasts a leveraged mint");
        assertEq(usedBefore, 1 ether, "fixture: using the whole offer");

        // The market's own mint of as many again, with no collateral deposited: the count doubles on the token alone.
        vm.startPrank(minter);
        IMintable(peggedToken).mint(user, count);
        vm.stopPrank();

        assertEq(IPeggedToken_v1(peggedToken).mintedBy(minter), 2 * count, "the token counts the mint");
        assertEq(IMinter_v4(minter).collateralTokenBalance(), backing, "the backing is untouched");
        // 180 x 2000 / 400,000
        assertEq(IMinter_v4(minter).collateralRatio(), 0.9 ether, "the ratio halves with the count");
        assertEq(
            IPeggedTokenMarket_v1(minter).peggedTokenPrice(),
            0.9 ether,
            "a pegged token is worth its share of the backing"
        );
        assertFalse(IMinter_v4(minter).leveragedMintable(), "below the min CR no leverage is sold");
        // slither-disable-next-line unused-return only the amounts used and minted are asserted
        (, , , uint256 usedAfter, uint256 mintedAfter, , ) = IMinter_v4(minter).mintLeveragedTokenDryRun(1 ether);
        assertEq(mintedAfter, 0, "the dry run forecasts no leveraged mint");
        assertEq(usedAfter, 0, "and uses nothing");
    }

    /// The fee-paying pegged redeem is the pegged token's alone: every other caller is refused by name, a holder, the
    /// owner and a holder of the zero-fee role alike.
    function test_redeemPeggedToken_acceptsOnlyThePeggedToken() public {
        setUp_collateral(100 ether, 80 ether, user);
        address[3] memory callers = [user, owner(), zeroFee];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.startPrank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IMinter_v4.CallerIsNotPeggedToken.selector, callers[i]));
            IPeggedTokenMarket_v1(minter).redeemPeggedToken(1 ether, callers[i], 0);
            vm.stopPrank();
        }
    }

    /// A part the market pays nothing for is burned for nothing: redeemed through the pegged token, a wei for each of
    /// two equal markets, the Minter's wei is worth a two-thousandth of a wei of collateral. Its count falls by the
    /// part, its backing gives up nothing, and the other market pays for its own part.
    function test_redeemPeggedToken_burnsAPartPaidNothing() public {
        _twoMarkets(1 ether);
        address[] memory markets_ = IPeggedToken_v1(peggedToken).markets();
        assertEq(markets_.length, 2, "fixture: two markets");
        assertEq(markets_[0], minter, "fixture: the Minter first");
        assertEq(markets_[1], otherMarket, "fixture: the other market second");
        uint256 countBefore = IPeggedToken_v1(peggedToken).mintedBy(minter);
        uint256 supplyBefore = IERC20(peggedToken).totalSupply();
        uint256 backingBefore = IMinter_v4(minter).collateralTokenBalance();
        uint256 wrappedBefore = IERC20(wrappedCollateralToken).balanceOf(user);
        address otherCollateral = MockPeggedTokenMarket(otherMarket).WRAPPED_COLLATERAL_TOKEN();

        vm.startPrank(user);
        uint256[] memory paid = IPeggedToken_v1(peggedToken).redeemForCollateral(2, user, new uint256[](2));
        vm.stopPrank();

        assertEq(paid[0], 0, "the Minter pays nothing for its part");
        assertEq(paid[1], 1, "the other market pays for its part");
        assertEq(IPeggedToken_v1(peggedToken).mintedBy(minter), countBefore - 1, "the Minter's part is burned");
        assertEq(IERC20(peggedToken).totalSupply(), supplyBefore - 2, "both parts are burned");
        assertEq(IMinter_v4(minter).collateralTokenBalance(), backingBefore, "the backing gives up nothing");
        assertEq(IERC20(wrappedCollateralToken).balanceOf(user), wrappedBefore, "no collateral is paid");
        assertEq(IERC20(otherCollateral).balanceOf(user), 1, "the other market's collateral is");
    }

    /// The dry run of a part the market pays nothing for reports it as redeemed, since the call burns it: nothing
    /// paid, no fee, no subsidy, and the ratio of the band the market is in.
    function test_redeemPeggedTokenDryRun_reportsAPartPaidNothingAsRedeemed() public {
        setUp_collateral(100 ether, 80 ether, user);
        int256 bandRatio = IMinter_v4(minter).redeemPeggedTokenIncentiveRatio();

        (int256 ratio, uint256 fee, uint256 subsidy, uint256 redeemed, uint256 paid, , ) = IPeggedTokenMarket_v1(minter)
            .redeemPeggedTokenDryRun(1);

        assertEq(paid, 0, "a wei of pegged pays nothing");
        assertEq(redeemed, 1, "and is reported as redeemed: the call burns it");
        assertEq(fee, 0, "no fee");
        assertEq(subsidy, 0, "no subsidy");
        assertEq(ratio, bandRatio, "the ratio of the band the market is in");
    }

    /// While the pegged token's fair value is below 1 the fee-paying pegged mint refuses by name, with the fair
    /// value; at a fair value of 1 the same mint goes through.
    function test_mintPeggedToken_revertsWhileTheFairValueIsBelowOne() public {
        _twoMarkets(0.5 ether);
        uint256 fairValue = IPeggedToken_v1(peggedToken).fairValue();
        assertEq(fairValue, 0.75 ether, "fixture: the average of 1 and 0.5");
        deal(wrappedCollateralToken, user, 1 ether);

        vm.startPrank(user);
        IERC20(wrappedCollateralToken).approve(minter, 1 ether);
        vm.expectRevert(abi.encodeWithSelector(IMinter_v4.FairValueBelowPeg.selector, fairValue));
        IMinter_v4(minter).mintPeggedToken(1 ether, user, 0);
        vm.stopPrank();

        MockPeggedTokenMarket(otherMarket).setPrice(1 ether);
        assertEq(IPeggedToken_v1(peggedToken).fairValue(), 1 ether, "fixture: the fair value back at 1");
        vm.startPrank(user);
        uint256 minted = IMinter_v4(minter).mintPeggedToken(1 ether, user, 0);
        vm.stopPrank();
        assertGt(minted, 0, "the same mint goes through");
    }

    /// While the fair value is below 1 the capped pegged mint takes nothing: (0, 0) to a caller that names no
    /// minimum, and the minimum missed to one that names it.
    function test_mintPeggedTokenCapped_takesNothingWhileTheFairValueIsBelowOne() public {
        _twoMarkets(0.5 ether);
        assertEq(IPeggedToken_v1(peggedToken).fairValue(), 0.75 ether, "fixture: the fair value below 1");
        deal(wrappedCollateralToken, user, 1 ether);
        uint256 countBefore = IPeggedToken_v1(peggedToken).mintedBy(minter);

        vm.startPrank(user);
        IERC20(wrappedCollateralToken).approve(minter, 1 ether);
        (uint256 peggedOut, uint256 used) = IMinter_v4(minter).mintPeggedToken(1 ether, user, 0, 1 ether);
        vm.expectRevert(abi.encodeWithSelector(IMinter_v4.MintInsufficientAmount.selector, peggedToken, 0, 1));
        IMinter_v4(minter).mintPeggedToken(1 ether, user, 1, 1 ether);
        vm.stopPrank();

        assertEq(peggedOut, 0, "nothing minted");
        assertEq(used, 0, "nothing used");
        assertEq(IERC20(wrappedCollateralToken).balanceOf(user), 1 ether, "the offer stays with the caller");
        assertEq(IPeggedToken_v1(peggedToken).mintedBy(minter), countBefore, "the count is unchanged");
    }

    /// While the fair value is below 1 the pegged mint's dry run, capped or not, forecasts what the call does:
    /// nothing used, no fee, nothing minted, and the ratio of the band the market is in.
    function test_mintPeggedTokenDryRun_reportsNothingWhileTheFairValueIsBelowOne() public {
        _twoMarkets(0.5 ether);
        assertEq(IPeggedToken_v1(peggedToken).fairValue(), 0.75 ether, "fixture: the fair value below 1");
        int256 bandRatio = IMinter_v4(minter).mintPeggedTokenIncentiveRatio();

        (int256 ratio, uint256 fee, uint256 used, uint256 minted, uint256 price, uint256 rate) = IMinter_v4(minter)
            .mintPeggedTokenDryRun(1 ether);
        assertEq(minted, 0, "nothing minted");
        assertEq(used, 0, "nothing used");
        assertEq(fee, 0, "no fee");
        assertEq(ratio, bandRatio, "the ratio of the band the market is in");
        assertEq(price, 2000 ether, "the edge of the price band the mint reads");
        assertEq(rate, 1 ether, "the edge of the rate band the mint reads");

        (ratio, fee, used, minted, , ) = IMinter_v4(minter).mintPeggedTokenDryRun(1 ether, 1 ether);
        assertEq(minted, 0, "capped: nothing minted");
        assertEq(used, 0, "capped: nothing used");
        assertEq(fee, 0, "capped: no fee");
        assertEq(ratio, bandRatio, "capped: the ratio of the band the market is in");
    }

    /// The zero-fee pegged mint is not judged by the fair value: at a fair value below 1 it mints at face, 2000
    /// pegged tokens for a collateral token.
    function test_freeMintPeggedToken_isNotJudgedByTheFairValue() public {
        _twoMarkets(0.5 ether);
        assertEq(IPeggedToken_v1(peggedToken).fairValue(), 0.75 ether, "fixture: the fair value below 1");
        deal(wrappedCollateralToken, zeroFee, 1 ether);

        vm.startPrank(zeroFee);
        IERC20(wrappedCollateralToken).approve(minter, 1 ether);
        uint256 minted = IMinter_v4(minter).freeMintPeggedToken(1 ether, zeroFee);
        vm.stopPrank();

        assertEq(minted, 2000 ether, "minted at face");
    }

    /// The zero-fee pegged redeem still refuses a redemption that pays nothing, by the same name as before: a wei of
    /// pegged is worth a two-thousandth of a wei of collateral.
    function test_freeRedeemPeggedToken_stillRefusesToPayNothing() public {
        setUp_collateral(100 ether, 80 ether, zeroFee);

        vm.startPrank(zeroFee);
        IERC20(peggedToken).approve(minter, 1);
        vm.expectRevert(abi.encodeWithSelector(IMinter_v4.ReturnZeroAmount.selector, wrappedCollateralToken));
        IMinter_v4(minter).freeRedeemPeggedToken(1, 0, zeroFee);
        vm.stopPrank();
    }
}
