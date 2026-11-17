// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IWrappedPriceOracle} from "@bao/interfaces/IWrappedPriceOracle.sol";
import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IPeggedTokenMarket_v1} from "@harbor/interfaces/IPeggedTokenMarket_v1.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {eurMintersConfig} from "@harbor-script/src/Deploy_EUR_Minter.sol";
import {DeployEURSetUp} from "@harbor-test/deployment/DeployEURSetUp.t.sol";
import {MarketActions} from "@harbor-test/harness/MarketActions.sol";
import {MarketReaderV4Lineage} from "@harbor-test/harness/MarketReader.sol";

/// @notice The anchor token's fair value over two real markets of one peg, as the deploy builds them: what a holder
///         redeems at whatever the order (spec R3), what a rebalance does to it at and above the peg (spec §5.6, §9.15),
///         and the counts summing to the supply through every operation (spec R1).
/// @dev EUR::fxUSD and EUR::stETH each open at a ratio of 1.5, priced at 1: 50 of collateral behind leveraged tokens
///      and 100 behind pegged tokens, EUR::fxUSD's pegged held by holder A and EUR::stETH's by holder B. A test that
///      depegs EUR::fxUSD prices it to a ratio of 0.9, so the fair value is (0.9 x 100 + 1 x 100) / 200 = 0.95.
contract PeggedTokenFairValueTest is DeployEURSetUp {
    address private holderA = makeAddr("holderA");
    address private holderB = makeAddr("holderB");
    address private keeper = makeAddr("keeper");

    /// @dev The most a holder's redemption, valued per token, can sit from the fair value read before it, in units of
    ///      1e18, the amounts here being whole tokens of at least 1e18:
    ///      - each market releases its exact share of the backing floored to a whole wei of wrapped collateral, worth
    ///        at most a wei of pegged at a price and rate of at most 1, so less than 2 wei over both markets, and less
    ///        than 1 once divided by the tokens redeemed;
    ///      - each part is within a wei of its market's exact share (R2), which moves the value by less than a wei of
    ///        pegged, and by less than 1 per token;
    ///      - the fair value and the per-token figure are each floored once.
    ///      Less than 3 in all, and so at most 2. A redemption paid at the healthy market's 1 is 0.05 away.
    uint256 private constant REDEEMED_PER_TOKEN_TOLERANCE = 2;

    /// @dev The most the fair value after a rebalance can sit from the one predicted from the market prices and counts
    ///      before it: the rebalanced market's price is floored before and after, its backing given up floored, so the
    ///      price after is at most a wei above the one before, moving the weighted average by at most a wei; and the
    ///      fair value is floored once.
    uint256 private constant REBALANCE_TOLERANCE = 2;

    /// @dev The most a redemption can lower the fair value, in units of 1e18. The split rounds each part to a whole wei
    ///      (R2): every part but the last is floored, the last takes what remains. Where a floored part is at a market
    ///      priced below the others, that market keeps up to a wei more of the count than its exact share, which moves
    ///      the weighted average down by at most (1e18 - its price) / the supply left - under 1 while a whole token is
    ///      left, which the amounts here leave - and the floor of the fair value makes that a wei.
    uint256 private constant FAIR_VALUE_ROUNDING = 1;

    function setUp() public override {
        super.setUp();
        _open(fxUSD, holderA);
        _open(stETH, holderB);
    }

    // ── Helpers ────────────────────────────────────────────────────────

    /// @dev Open `market` at a ratio of 1.5: 50 of collateral behind leveraged tokens, held by this contract, then 100
    ///      behind pegged tokens, held by `holder`, both at no fee.
    function _open(MarketAddresses memory market, address holder) private {
        uint256 collateralForLeveraged = 50 ether;
        deal(market.wrappedCollateral, address(this), collateralForLeveraged);
        IERC20(market.wrappedCollateral).approve(market.minter, collateralForLeveraged);
        IMinter(market.minter).freeMintLeveragedToken(collateralForLeveraged, address(this));
        _mintPegged(market.minter, holder, 100 ether);
    }

    /// @dev Price `market`'s collateral so the market reports `collateralRatio`.
    function _priceAt(MarketAddresses memory market, uint256 collateralRatio) private {
        new MarketActions(market.minter, new MarketReaderV4Lineage()).setCollateralRatioByPrice(collateralRatio);
    }

    function _deposit(address holder, address pool, uint256 amount) private {
        vm.startPrank(holder);
        IERC20(pegged).approve(pool, amount);
        IStabilityPool_v3(pool).deposit(amount, holder, 0);
        vm.stopPrank();
    }

    function _rebalance(MarketAddresses memory market) private returns (uint256 taken) {
        vm.startPrank(keeper);
        taken = IStabilityPoolManager_v2(market.manager).rebalance(keeper, 0);
        vm.stopPrank();
    }

    /// @dev `wrapped` of `market`'s collateral valued in pegged units at the price and rate its redemption reads, the
    ///      high edges, at 1e36.
    function _valueE36(MarketAddresses memory market, uint256 wrapped) private view returns (uint256) {
        (, uint256 maxPrice, , uint256 maxRate) = IWrappedPriceOracle(market.oracle).latestAnswer();
        return wrapped * maxRate * maxPrice;
    }

    /// @dev Redeems `amount` of `holder`'s pegged tokens through the token and returns what the redemption took from
    ///      the two markets' backing per token, in units of 1e18: the wrapped collateral each minter gave up - what it
    ///      paid and its fee, less what its reserve sent - valued at that market's price.
    function _redeemedPerToken(address holder, uint256 amount) private returns (uint256) {
        uint256 fxUSDHeld = IERC20(fxUSD.wrappedCollateral).balanceOf(fxUSD.minter);
        uint256 stETHHeld = IERC20(stETH.wrappedCollateral).balanceOf(stETH.minter);
        vm.startPrank(holder);
        IPeggedToken_v1(pegged).redeemForCollateral(amount, holder, new uint256[](2));
        vm.stopPrank();
        uint256 valueE36 = _valueE36(fxUSD, fxUSDHeld - IERC20(fxUSD.wrappedCollateral).balanceOf(fxUSD.minter)) +
            _valueE36(stETH, stETHHeld - IERC20(stETH.wrappedCollateral).balanceOf(stETH.minter));
        return valueE36 / (amount * 1 ether);
    }

    function _assertCountsSumToTheSupply(string memory when) private view {
        assertEq(
            IPeggedToken_v1(pegged).mintedBy(fxUSD.minter) + IPeggedToken_v1(pegged).mintedBy(stETH.minter),
            IERC20(pegged).totalSupply(),
            string.concat("the counts sum to the supply ", when)
        );
    }

    // ── R3: every holder redeems at the fair value ─────────────────────

    /// R3: each holder redeems at the fair value, whichever redeems first. What a redemption takes from the markets'
    /// backing, per token, at each market's own price, is the fair value: the same for holder A and holder B in either
    /// order. Neither can redeem first at the healthy market's 1.
    function test_eachHolderRedeemsAtTheFairValue_whateverTheOrder() public {
        _priceAt(fxUSD, 0.9 ether);
        uint256 fairValue = IPeggedToken_v1(pegged).fairValue();
        assertEq(fairValue, 0.95 ether, "fixture: (0.9 x 100 + 1 x 100) / 200");
        uint256 snapshot = vm.snapshotState();

        uint256 aFirst = _redeemedPerToken(holderA, 60 ether);
        uint256 bSecond = _redeemedPerToken(holderB, 40 ether);
        vm.revertToState(snapshot);
        uint256 bFirst = _redeemedPerToken(holderB, 40 ether);
        uint256 aSecond = _redeemedPerToken(holderA, 60 ether);

        assertDiscriminates(aFirst, fairValue, REDEEMED_PER_TOKEN_TOLERANCE, 1 ether, "holder A, first");
        assertDiscriminates(bSecond, fairValue, REDEEMED_PER_TOKEN_TOLERANCE, 1 ether, "holder B, second");
        assertDiscriminates(bFirst, fairValue, REDEEMED_PER_TOKEN_TOLERANCE, 1 ether, "holder B, first");
        assertDiscriminates(aSecond, fairValue, REDEEMED_PER_TOKEN_TOLERANCE, 1 ether, "holder A, second");
    }

    /// R3 over depths of the depeg, amounts and orders: no redemption through the token lowers the fair value, beyond
    /// the wei the split's rounding can move it (`FAIR_VALUE_ROUNDING`).
    function testFuzz_aRedemptionNeverLowersTheFairValue(
        uint256 collateralRatio,
        uint256 first,
        uint256 second,
        uint256 third,
        bool holderAFirst
    ) public {
        _priceAt(fxUSD, bound(collateralRatio, 0.3 ether, 0.99 ether));
        (address one, address two) = holderAFirst ? (holderA, holderB) : (holderB, holderA);
        address[3] memory redeemers = [one, two, one];
        uint256[3] memory amounts = [
            bound(first, 1 ether, 50 ether),
            bound(second, 1 ether, 50 ether),
            bound(third, 1 ether, 40 ether)
        ];

        for (uint256 i = 0; i < redeemers.length; i++) {
            uint256 before = IPeggedToken_v1(pegged).fairValue();
            vm.startPrank(redeemers[i]);
            IPeggedToken_v1(pegged).redeemForCollateral(amounts[i], redeemers[i], new uint256[](2));
            vm.stopPrank();
            assertGe(
                IPeggedToken_v1(pegged).fairValue() + FAIR_VALUE_ROUNDING,
                before,
                "a redemption does not lower the fair value, beyond the split's rounding"
            );
        }
    }

    // ── What a rebalance does to the fair value ────────────────────────

    /// A rebalance at or below the peg takes the depegged market's pool tokens at its own price, below 1, so it raises
    /// the fair value for the anchor's other holders: by exactly taking those tokens at that price.
    function test_theConversionOfTheDepeggedPools_raisesTheFairValue() public {
        _deposit(holderA, fxUSD.collateralPool, 30 ether);
        _deposit(holderA, fxUSD.leveragedPool, 30 ether);
        _priceAt(fxUSD, 0.9 ether);
        uint256 before = IPeggedToken_v1(pegged).fairValue();
        uint256 fxUSDPrice = IPeggedTokenMarket_v1(fxUSD.minter).peggedTokenPrice();
        uint256 stETHPrice = IPeggedTokenMarket_v1(stETH.minter).peggedTokenPrice();
        uint256 fxUSDCount = IPeggedToken_v1(pegged).mintedBy(fxUSD.minter);
        uint256 stETHCount = IPeggedToken_v1(pegged).mintedBy(stETH.minter);
        assertLt(fxUSDPrice, 1 ether, "fixture: EUR::fxUSD is below the peg");

        uint256 taken = _rebalance(fxUSD);

        assertGt(taken, 0, "the rebalance takes pegged tokens");
        assertEq(IPeggedToken_v1(pegged).mintedBy(fxUSD.minter), fxUSDCount - taken, "from EUR::fxUSD's count");
        uint256 predicted = (fxUSDPrice * (fxUSDCount - taken) + stETHPrice * stETHCount) /
            (fxUSDCount + stETHCount - taken);
        uint256 afterRebalance = IPeggedToken_v1(pegged).fairValue();
        assertGt(afterRebalance, before, "the fair value rises");
        assertApproxEqAbs(afterRebalance, predicted, REBALANCE_TOLERANCE, "by taking those tokens at their price");
    }

    /// Spec §9.15's residual, measured: a rebalance of a market that is stressed but above the peg takes its pool
    /// tokens at 1 while the fair value is below 1, and each token it takes lowers the fair value for the rest.
    function test_aRebalanceAboveThePeg_lowersTheFairValueBelowOne() public {
        _deposit(holderB, stETH.collateralPool, 30 ether);
        _deposit(holderB, stETH.leveragedPool, 30 ether);
        _priceAt(fxUSD, 0.9 ether);
        _priceAt(stETH, 1.2 ether);
        uint256 before = IPeggedToken_v1(pegged).fairValue();
        uint256 fxUSDPrice = IPeggedTokenMarket_v1(fxUSD.minter).peggedTokenPrice();
        uint256 fxUSDCount = IPeggedToken_v1(pegged).mintedBy(fxUSD.minter);
        uint256 stETHCount = IPeggedToken_v1(pegged).mintedBy(stETH.minter);
        assertLt(before, 1 ether, "fixture: the fair value is below 1");
        assertLt(
            IMinter(stETH.minter).collateralRatio(),
            IStabilityPoolManager_v2(stETH.manager).rebalanceThreshold(),
            "fixture: EUR::stETH is below its threshold"
        );

        uint256 taken = _rebalance(stETH);

        assertGt(taken, 0, "the rebalance takes pegged tokens");
        assertEq(
            IPeggedTokenMarket_v1(stETH.minter).peggedTokenPrice(),
            1 ether,
            "EUR::stETH stays above the peg, so its tokens are taken at 1"
        );
        uint256 predicted = (fxUSDPrice * fxUSDCount + 1 ether * (stETHCount - taken)) /
            (fxUSDCount + stETHCount - taken);
        uint256 afterRebalance = IPeggedToken_v1(pegged).fairValue();
        assertLt(afterRebalance, before, "the fair value falls");
        assertApproxEqAbs(afterRebalance, predicted, REBALANCE_TOLERANCE, "by taking those tokens at 1");
    }

    // ── R1: the counts sum to the supply ───────────────────────────────

    /// R1 through every operation that mints or burns pegged tokens: a fee-paying mint, a zero-fee mint, a redemption
    /// through the token, a rebalance, a zero-fee redeem and the end of a genesis.
    function test_theCountsSumToTheSupply_afterEveryOperation() public {
        _assertCountsSumToTheSupply("after the markets open");

        deal(stETH.wrappedCollateral, holderB, 10 ether);
        vm.startPrank(holderB);
        IERC20(stETH.wrappedCollateral).approve(stETH.minter, 10 ether);
        uint256 minted = IMinter(stETH.minter).mintPeggedToken(10 ether, holderB, 0);
        vm.stopPrank();
        assertGt(minted, 0, "fixture: the fee-paying mint mints");
        _assertCountsSumToTheSupply("after a fee-paying mint");

        _mintPegged(fxUSD.minter, holderA, 10 ether);
        _assertCountsSumToTheSupply("after a zero-fee mint");

        vm.startPrank(holderA);
        IPeggedToken_v1(pegged).redeemForCollateral(30 ether, holderA, new uint256[](2));
        vm.stopPrank();
        _assertCountsSumToTheSupply("after a redemption through the token");

        _deposit(holderA, fxUSD.collateralPool, 30 ether);
        _deposit(holderA, fxUSD.leveragedPool, 30 ether);
        _priceAt(fxUSD, 0.9 ether);
        assertGt(_rebalance(fxUSD), 0, "fixture: the rebalance takes pegged tokens");
        _assertCountsSumToTheSupply("after a rebalance");

        vm.startPrank(holderB);
        IERC20(pegged).transfer(address(this), 10 ether);
        vm.stopPrank();
        IERC20(pegged).approve(stETH.minter, 10 ether);
        IMinter(stETH.minter).freeRedeemPeggedToken(10 ether, 0, address(this));
        _assertCountsSumToTheSupply("after a zero-fee redeem");

        (, Config_MinterMarket[] memory markets) = eurMintersConfig();
        address genesis = deployRun.genesisAddress(markets[1]);
        deal(stETH.wrappedCollateral, address(this), 10 ether);
        IERC20(stETH.wrappedCollateral).approve(genesis, 10 ether);
        IGenesis(genesis).deposit(10 ether, address(this));
        vm.startPrank(HARBOR_MULTISIG);
        IGenesis(genesis).endGenesis();
        vm.stopPrank();
        assertGt(IERC20(pegged).balanceOf(genesis), 0, "fixture: the genesis minted pegged tokens");
        _assertCountsSumToTheSupply("after a genesis ends");
    }
}
