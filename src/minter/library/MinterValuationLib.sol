// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IWrappedPriceOracle} from "@bao/interfaces/IWrappedPriceOracle.sol";

import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {ConfigIncentiveLib} from "@harbor/minter/library/ConfigIncentiveLib.sol";
import {Config_v2} from "@harbor/minter/library/Config_v2.sol";

/// @title MinterValuationLib
/// @author rootminus0x1
/// @notice The valuation arithmetic shared between the Minter and the libraries it delegates to.
/// @dev Internal, so its code is compiled into every consumer rather than deployed once. That is the point: the
///      Minter and `MinterAdjustments_v1` must agree to the wei on what the collateral ratio is, which band a
///      ratio falls in, and what a pegged token is worth, and the Minter and `RebalanceSizing_v1` on the legs a
///      zero-fee redemption takes. One definition compiled into each is what guarantees it.
///      Being internal it saves the Minter nothing in size, and it is not meant to - see `MinterAdjustments_v1`
///      for the code that actually leaves.
///
///      Nothing here reaches the caller's storage or immutables by itself: the caller resolves them and passes them
///      in, as values or as the storage that holds them. A view here reads only a contract it is given the address
///      of, and `address(this)` is the Minter's, in the Minter and in a library it reaches by `DELEGATECALL`. That
///      is what lets the same code serve a contract and a `DELEGATECALL` library.
library MinterValuationLib {
    /// @notice The smallest pegged price the protocol can report: one wei of the 1e18-scaled price.
    /// @dev The operations price the pegged at 1e36 while `peggedTokenPrice()` reports it at 1e18, so a price
    /// below this floors to zero in every external report while the operations still divide by it happily. Two
    /// things follow, and both are why minting stops here rather than at zero. A mint below it is priced against
    /// a figure nothing outside the contract can see, so no consumer can tell that it happened at all. And the
    /// tokens minted per unit of collateral value are `1e36 / price`, which grows without bound as the price
    /// falls - at the floor it is already 1e18, and below it there is no limit at all.
    ///
    /// This is a floor on REPORTABILITY, not on solvency: a depegged pegged well above it is still minted at its
    /// depressed price, which is the intended behaviour. Only a mint in the range the protocol has no way to
    /// describe reverts.
    uint256 internal constant MIN_REPORTABLE_PEGGED_PRICE_E36 = 1 ether;

    /// @notice The most leverage a market sells, 1e18-scaled: the Minter's `MAX_LEVERAGE_RATIO()`.
    /// @dev `K = 100` puts the floor at `K/(K-1)` = 1.0101. The cap refuses on every route, so no token is ever
    /// sold carrying more than `K`.
    uint256 internal constant MAX_LEVERAGE_RATIO = 100 ether;

    /// @notice The min CR: the Minter's `MINIMUM_COLLATERAL_RATIO()`.
    /// @dev `K/(K-1)` rounded UP to its 1e18 scale - the one place the two figures are related, so they cannot
    /// disagree. Up, because this is the floor that enforces the cap: a market at or above it holds a residual of
    /// at least `n/(K-1)` for a pegged supply `n`, so no leveraged token is sold carrying more than `K`. Rounded
    /// down, a market standing in the last unit below the exact `K/(K-1)` would be sold a little more.
    uint256 internal constant MINIMUM_COLLATERAL_RATIO =
        (MAX_LEVERAGE_RATIO * 1 ether + (MAX_LEVERAGE_RATIO - 1 ether) - 1) / (MAX_LEVERAGE_RATIO - 1 ether);

    /// @notice The Minter's three tokens: its immutables, which a library it reaches by `DELEGATECALL` cannot read.
    /// @dev Passed by memory reference, so it costs one stack slot.
    struct Tokens {
        address wrappedCollateral;
        address pegged;
        address leveraged;
    }

    /// @notice One reading of the oracle: the band the collateral price lies in, in pegged tokens per collateral
    /// token, and the band the wrapped-to-underlying rate lies in.
    struct OracleReading {
        uint256 minPrice;
        uint256 maxPrice;
        uint256 minRate;
        uint256 maxRate;
    }

    /// @notice The state a valuation is computed against, gathered once by the caller.
    /// @dev Passed by memory reference, so it costs one stack slot however many fields it carries — which is what
    /// lets the leveraged balance travel with the rest of the state rather than as a further argument.
    struct CollateralRatioData {
        uint256 underlyingCollateral;
        uint256 price;
        uint256 rate;
        uint256 peggedTokenBalance;
        uint256 leveragedTokenBalance;
    }

    /// @notice The collateral a wrapped amount stands for, at a given rate.
    /// @dev Floored. This is the conversion the HOLDING is valued by, so anything crediting the record of backing
    /// must reach it through here as well: the record is only ever a claim about the holding, and deriving the two
    /// by separate arithmetic is what lets the claim drift above what is actually held.
    /// @param wrappedAmount The wrapped collateral to value.
    /// @param rate The wrapped-to-collateral rate.
    function wrappedAsCollateral(uint256 wrappedAmount, uint256 rate) internal pure returns (uint256) {
        return Math.mulDiv(wrappedAmount, rate, 1 ether);
    }

    /// @notice The wrapped collateral the calling Minter holds, converted to collateral tokens at the min rate.
    /// @dev The one statement of what the holding stands up, read by the halt on an unrecognised impairment, by the
    /// recognition of one and by `impairment()`, so the three cannot disagree about whether the record is covered.
    /// It reads the balance of `address(this)`: the Minter's, in the Minter and in a library it reaches by
    /// `DELEGATECALL`.
    /// @param wrappedCollateralToken The Minter's wrapped collateral token.
    /// @param minRate The min wrapped-to-collateral rate.
    function heldAsCollateral(address wrappedCollateralToken, uint256 minRate) internal view returns (uint256) {
        return wrappedAsCollateral(IERC20(wrappedCollateralToken).balanceOf(address(this)), minRate);
    }

    /// @notice The same conversion rounded up, for collateral on its way out.
    /// @dev A debit that rounds down leaves the record still claiming the difference - the same shortfall the
    /// floored credit avoids on the way in, arrived at from the other direction.
    /// @param wrappedAmount The wrapped collateral to value.
    /// @param rate The wrapped-to-collateral rate.
    function wrappedAsCollateralCeil(uint256 wrappedAmount, uint256 rate) internal pure returns (uint256) {
        return Math.mulDiv(wrappedAmount, rate, 1 ether, Math.Rounding.Ceil);
    }

    /// @notice The wrapped collateral a collateral amount converts to at a given rate, rounded down.
    /// @dev None at a rate of zero. A wrapped token is worth no collateral there, so no amount of it stands for a
    /// collateral amount, and what would be paid, taken or charged in wrapped collateral is nothing.
    /// @param collateral The collateral amount, at 1e18 times the scale of `rate`: at 1e36 for the rate as the oracle
    /// gives it, at 1e54 for that rate times 1e18.
    /// @param rate The wrapped-to-collateral rate, or that rate times 1e18.
    function collateralAsWrapped(uint256 collateral, uint256 rate) internal pure returns (uint256) {
        return rate == 0 ? 0 : collateral / rate;
    }

    /// @notice The same conversion rounded up.
    /// @dev None at a rate of zero, as for `collateralAsWrapped`. No amount of wrapped collateral covers a collateral
    /// amount above zero there, so a caller that needs one covered has to treat a rate of zero itself.
    /// @param collateral The collateral amount, at 1e18 times the scale of `rate`.
    /// @param rate The wrapped-to-collateral rate, or that rate times 1e18.
    function collateralAsWrappedCeil(uint256 collateral, uint256 rate) internal pure returns (uint256) {
        return rate == 0 ? 0 : Math.ceilDiv(collateral, rate);
    }

    /// @notice The leveraged tokens that `collateralAdded` buys: the one definition every leveraged mint uses,
    /// fee-paying or free.
    /// @dev Into a market that already has leveraged tokens, the added value's share of the residual, counted in
    /// leveraged tokens - none where the residual is gone. The first leveraged mint - no leveraged tokens yet - buys
    /// the residual its deposit leaves: the backing after it, at the price, less the whole pegged claim, uncapped. So
    /// below the peg the deposit first makes the pegged holders whole and one too small to do so buys nothing, and a
    /// credit of nothing buys nothing, whatever the backing already holds.
    ///
    /// Floored, so a mint never takes more of the residual than it brings. `collateralAdded` is what the record is
    /// credited with - through `wrappedAsCollateral` - not the unrounded figure it was converted from: minting against
    /// more than was credited buys a share of a residual that never arrived.
    /// @param collateralAdded The collateral credited to the record for this mint.
    /// @param backing The collateral backing before the mint.
    /// @param price The collateral price the mint is valued at.
    /// @param peggedTokenBalance_ The pegged supply.
    /// @param leveragedTokenBalance_ The leveraged supply before the mint.
    function leveragedForCollateral(
        uint256 collateralAdded,
        uint256 backing,
        uint256 price,
        uint256 peggedTokenBalance_,
        uint256 leveragedTokenBalance_
    ) internal pure returns (uint256 leveragedMinted) {
        if (leveragedTokenBalance_ > 0) {
            (uint256 collateralValueE36, uint256 peggedValueE36) = tokenValuesE36(peggedTokenBalance_, backing, price);
            if (collateralValueE36 > peggedValueE36) {
                // `collateralAdded x price x supply / residual`, floored, without forming a product of three: the value
                // added divided by the residual, its whole part and its remainder, each scaled by the supply. Exact,
                // and only a result too large for a word can overflow.
                uint256 residualE36 = collateralValueE36 - peggedValueE36;
                uint256 wholeResiduals = Math.mulDiv(collateralAdded, price, residualE36);
                uint256 remainderE36 = mulmod(collateralAdded, price, residualE36);
                leveragedMinted =
                    wholeResiduals * leveragedTokenBalance_ +
                    Math.mulDiv(remainderE36, leveragedTokenBalance_, residualE36);
            }
        } else if (collateralAdded > 0) {
            uint256 postDepositValueE36 = (backing + collateralAdded) * price;
            uint256 peggedClaimE36 = peggedTokenBalance_ * 1 ether;
            if (postDepositValueE36 > peggedClaimE36) {
                leveragedMinted = (postDepositValueE36 - peggedClaimE36) / 1 ether;
            }
        }
    }

    /// @notice Calculates the raw collateral ratio without any flooring.
    /// @dev This returns the actual mathematical ratio (collateralValue / peggedValue) which may be < 1 in depegged scenarios.
    /// Semantics:
    /// - Hot path (pegged > 0): single branch then mulDiv; zero collateral, or a zero price, naturally yields 0.
    /// - If pegged == 0:
    ///     - If collateral == 0 => 1e18 (define 0/0 as 1.0)
    ///     - Else => +infinity encoded as 1e36
    /// A zero price is legitimate - the oracle gives one only when it is - and needs no case of its own: the backing
    /// is then worth nothing, and so is the ratio.
    /// @param collateralTokenBalance_ The amount of collateral tokens
    /// @param collateralPrice The price of collateral in terms of the pegged token
    /// @param peggedTokenBalance_ The amount of pegged tokens
    /// @return collateralRatio_ The raw collateral ratio with 18 decimals
    function collateralRatio(
        uint256 collateralTokenBalance_,
        uint256 collateralPrice,
        uint256 peggedTokenBalance_
    ) internal pure returns (uint256 collateralRatio_) {
        // Hot path: pegged > 0 → just compute the ratio (covers collateral==0 as 0).
        // slither-disable-next-line incorrect-equality
        if (peggedTokenBalance_ != 0) {
            return Math.mulDiv(collateralTokenBalance_, collateralPrice, peggedTokenBalance_);
        }

        // Cold path: pegged == 0 → handle edge semantics without doing mulDiv.
        // slither-disable-next-line incorrect-equality
        if (collateralTokenBalance_ == 0) {
            return 1 ether; // define 0/0 as 1.0
        }
        return 1 ether * 1 ether; // encode +infinity as 1e36
    }

    /// @notice Returns the collateral ratio band given `collateralTokenBalance_`, `collateralPrice`, and
    /// `peggedTokenBalance_`.
    /// @param config_ Contains the collateral ratio boundaries to be searched.
    /// for redeeming leveraged tokens.
    /// @param collateralTokenBalance_ The amount of collateral managed. Used to calculate the modified collateral ratio.
    /// @param collateralPrice The price of the collateral. Used to calculate the modified collateral ratio.
    /// @param peggedTokenBalance_ The amount of pegged tokens managed. Used to calculate the modified collateral ratio.
    /// @param atLower {bool} Indicates the starting point for the search, i.e. if it true the search will go toward
    /// increasing collateral ratio.

    function findBand(
        ConfigIncentiveLib.ActionIncentive memory config_,
        uint256 collateralTokenBalance_,
        uint256 collateralPrice,
        uint256 peggedTokenBalance_,
        bool atLower
    )
        internal
        pure
        returns (
            uint band // solhint-disable-line explicit-types
        )
    {
        uint256 collateralRatio_ = collateralRatio(collateralTokenBalance_, collateralPrice, peggedTokenBalance_);
        for (band = 0; band < ConfigIncentiveLib._collateralRatioBandCount(config_) - 1; band++) {
            uint256 bandUpperBound = ConfigIncentiveLib._collateralRatioUpperBounds(config_, band);
            if (atLower) {
                if (collateralRatio_ < bandUpperBound) {
                    break;
                }
            } else {
                if (collateralRatio_ <= bandUpperBound) {
                    break;
                }
            }
        }
    }

    // the price of a pegged token taking into account de-peg rate
    /// @notice The pegged tokens `collateral` buys, floored: its value at `collateralPrice` while the backing covers
    /// the pegged supply, otherwise the share of that supply it matches - each pegged token being a claim on
    /// backing / supply.
    /// @dev A mint reverts before it gets here whenever the pegged price is too small to report, so the backing is
    /// never zero below the peg.
    function peggedForCollateral(
        uint256 collateral,
        uint256 peggedTokenBalance_,
        uint256 collateralTokenBalance_,
        uint256 collateralPrice
    ) internal pure returns (uint256) {
        if (collateralTokenBalance_ * collateralPrice >= peggedTokenBalance_ * 1 ether) {
            return Math.mulDiv(collateral, collateralPrice, 1 ether);
        }
        return Math.mulDiv(collateral, peggedTokenBalance_, collateralTokenBalance_);
    }

    /// @notice The collateral `pegged` redeems for before any fee or subsidy, floored, at 1e18 times `pegged`'s scale:
    /// a pegged unit's worth each while the backing covers the pegged supply, otherwise each pegged token's share of
    /// the backing.
    /// @dev The share needs no price - below the peg the pegged holders own the backing, whatever it is worth - so a
    /// zero price, which covers nothing, still has an answer. Covering the supply needs a price above zero, so the
    /// first case never divides by zero.
    function collateralForPegged(
        uint256 pegged,
        uint256 peggedTokenBalance_,
        uint256 collateralTokenBalance_,
        uint256 collateralPrice
    ) internal pure returns (uint256) {
        if (collateralTokenBalance_ * collateralPrice >= peggedTokenBalance_ * 1 ether) {
            return Math.mulDiv(pegged, 1e36, collateralPrice);
        }
        return Math.mulDiv(pegged, collateralTokenBalance_ * 1 ether, peggedTokenBalance_);
    }

    /// @notice The collateral `leveraged` leveraged tokens redeem for before any fee, at 1e18 times the collateral's
    /// scale: the offer's share of the residual - the backing's value at `collateralPrice` less the pegged claim -
    /// over the leveraged supply, floored. Nothing at the peg or below it, where the residual is gone. The one
    /// definition every leveraged redemption prices by, fee-paying or free, and what sizes a redemption before it is
    /// made.
    /// @dev The supply must not be zero where the residual is worth something: the minter turns an empty supply away
    /// before asking. The price is not zero there either, as the residual is worth something.
    /// @param leveraged The leveraged tokens offered.
    /// @param peggedTokenBalance_ The pegged supply.
    /// @param collateralTokenBalance_ The collateral backing.
    /// @param collateralPrice The collateral price the redemption is valued at.
    /// @param leveragedTokenBalance_ The leveraged supply before the redemption.
    function collateralForLeveraged(
        uint256 leveraged,
        uint256 peggedTokenBalance_,
        uint256 collateralTokenBalance_,
        uint256 collateralPrice,
        uint256 leveragedTokenBalance_
    ) internal pure returns (uint256 collateralE36) {
        (uint256 collateralValueE36, uint256 peggedValueE36) = tokenValuesE36(
            peggedTokenBalance_,
            collateralTokenBalance_,
            collateralPrice
        );
        if (collateralValueE36 > peggedValueE36) {
            collateralE36 = Math.mulDiv(
                leveraged * 1 ether,
                collateralValueE36 - peggedValueE36,
                collateralPrice * leveragedTokenBalance_
            );
        }
    }

    /// @notice The leveraged token's price in pegged units at 1e36: the residual - the backing's value at
    /// `collateralPrice` less the pegged claim - over the leveraged supply, floored; one pegged unit where there is no
    /// supply. The one definition the minter reports and a sizing before an operation reads.
    function leveragedTokenPriceE36(
        uint256 peggedTokenBalance_,
        uint256 collateralTokenBalance_,
        uint256 collateralPrice,
        uint256 leveragedTokenBalance_
    ) internal pure returns (uint256 navE36) {
        if (leveragedTokenBalance_ == 0) {
            navE36 = 1e36;
        } else {
            (uint256 collateralValueE36, uint256 peggedValueE36) = tokenValuesE36(
                peggedTokenBalance_,
                collateralTokenBalance_,
                collateralPrice
            );
            // by definition the leveraged token value is the difference between the collateral value and pegged value
            navE36 = Math.mulDiv(collateralValueE36 - peggedValueE36, 1e18, leveragedTokenBalance_);
        }
    }

    /// @notice A market's pegged token price, in units of 1e18: what each of its `peggedTokenBalance_` pegged tokens is
    ///         worth against `collateralTokenBalance_` of collateral at `collateralPrice` - one unit at most, its share
    ///         of the collateral below that. 1e18 with nothing minted, whatever the price.
    function peggedTokenPrice(
        uint256 peggedTokenBalance_,
        uint256 collateralTokenBalance_,
        uint256 collateralPrice
    ) internal pure returns (uint256 nav) {
        if (peggedTokenBalance_ == 0) {
            nav = 1 ether;
        } else {
            (, nav) = tokenValuesE36(peggedTokenBalance_, collateralTokenBalance_, collateralPrice);
            nav = nav / peggedTokenBalance_;
        }
    }

    function peggedTokenPriceE36(
        uint256 peggedTokenBalance_,
        uint256 collateralTokenBalance_,
        uint256 collateralPrice
    ) internal pure returns (uint256 navE36) {
        if (peggedTokenBalance_ > 0) {
            (, navE36) = tokenValuesE36(peggedTokenBalance_, collateralTokenBalance_, collateralPrice);
            navE36 = Math.mulDiv(navE36, 1 ether, peggedTokenBalance_);
        } else {
            navE36 = 1 ether * 1 ether;
        }
    }

    function tokenValuesE36(
        uint256 peggedTokenBalance_,
        uint256 collateralTokenBalance_,
        uint256 collateralPrice
    ) internal pure returns (uint256 collateralValueE36, uint256 peggedValueE36) {
        collateralValueE36 = collateralTokenBalance_ * collateralPrice;
        peggedValueE36 = peggedTokenBalance_ * 1 ether;
        // the value of the pegged cannot be greater than the value of the collateral
        if (peggedValueE36 > collateralValueE36) {
            peggedValueE36 = collateralValueE36;
        }
    }

    function leverageRatio(
        uint256 peggedTokenBalance_,
        uint256 underlyingCollateral_,
        uint256 price
    ) internal pure returns (uint256 ratio) {
        (uint256 collateralValueE36, uint256 peggedValueE36) = tokenValuesE36(
            peggedTokenBalance_,
            underlyingCollateral_,
            price
        );
        if (peggedValueE36 >= collateralValueE36) {
            // The residual is gone: the leveraged token is a claim on nothing, which has no sensitivity to
            // report. The maximum encodes that - a claim of nothing - rather than a number a caller could
            // mistake for a leverage.
            ratio = type(uint256).max;
        } else {
            // The true sensitivity of the residual to the collateral price, uncapped: a holder's leverage
            // rises as the collateral falls, and that is what the token is. What is bounded is the leverage
            // SOLD, by the minter reverting any leveraged mint below the min CR.
            ratio = Math.mulDiv(collateralValueE36, 1 ether, collateralValueE36 - peggedValueE36);
        }
    }

    /// @notice The legs of a zero-fee pegged redemption cut to `redeemable`, the most pegged the minter can redeem,
    /// where together they ask for more: both in proportion and the total exactly `redeemable` - the collateral leg
    /// rounded down, so the least collateral leaves the backing, and the conversion leg the rest, so a redemption of
    /// one leg stays one leg. Legs within `redeemable` are returned as they are.
    /// @dev The one rule for the redemption, its dry run and the sizing of a rebalance, so the legs a rebalance is sized
    ///      with are the legs the redemption takes.
    /// @param collateralLeg The pegged asked to be redeemed for collateral.
    /// @param leveragedLeg The pegged asked to be converted into leveraged tokens.
    /// @param redeemable The most pegged the two legs may total.
    function freeRedeemLegs(
        uint256 collateralLeg,
        uint256 leveragedLeg,
        uint256 redeemable
    ) internal pure returns (uint256 forCollateral, uint256 forLeveraged) {
        (forCollateral, forLeveraged) = (collateralLeg, leveragedLeg);
        uint256 peggedAskedFor = collateralLeg + leveragedLeg;
        if (peggedAskedFor > redeemable) {
            forCollateral = Math.mulDiv(collateralLeg, redeemable, peggedAskedFor);
            forLeveraged = redeemable - forCollateral;
        }
    }

    /// @notice The amount a redemption takes: the amount offered, capped at the amount the Minter manages.
    /// @param amountIn The amount offered.
    /// @param tokenBalance_ The amount of the token the Minter manages.
    function redeemableQuiet(uint256 amountIn, uint256 tokenBalance_) internal pure returns (uint256 amountOut) {
        amountOut = Math.min(amountIn, tokenBalance_);
    }

    // the market's counts
    // -------------------

    /// @notice The pegged tokens the calling Minter has minted, less those burned through it: the pegged token's
    /// count of them.
    /// @param peggedToken The Minter's pegged token.
    function peggedTokenBalance(address peggedToken) internal view returns (uint256 peggedTokenBalance_) {
        peggedTokenBalance_ = IPeggedToken_v1(peggedToken).mintedBy(address(this));
    }

    /// @notice The leveraged tokens the Minter manages: the whole supply, since only the Minter mints them.
    /// @param leveragedToken The Minter's leveraged token.
    function leveragedTokenBalance(address leveragedToken) internal view returns (uint256) {
        return IERC20(leveragedToken).totalSupply();
    }

    // reading the oracle
    // ------------------

    /// @notice Reads the oracle - once per entry point, so every edge an operation uses comes from the same moment.
    /// @dev Which edge each operation reads is decided at its call site, by one rule: whoever chooses to trade pays
    /// the width of the bands, so every mint and redeem reads the edges that pay its caller less -
    ///
    /// | operation        | price | rate converting wrapped |
    /// |------------------|-------|-------------------------|
    /// | mint pegged      | min   | min                     |
    /// | redeem pegged    | max   | max                     |
    /// | mint leveraged   | max   | min                     |
    /// | redeem leveraged | min   | max                     |
    ///
    /// - on the fee-paying and the free routes alike, and every dry run reads what its call reads. The one exception
    /// is the rebalance: the stability pool redeems there as the market's backstop, not by choice, so the Minter's
    /// `_freeRedeemAmounts` pays it at the middle of both bands. The market's own measures - the collateral ratio,
    /// the token prices, the incentive bands, the leverage cap and the rebalance sizing - read the middle of the
    /// price band, and the backing is the record, compared against the holding at the min rate (the Minter's
    /// `_requireRecordIsCovered`).
    ///
    /// The readings are taken as the oracle gives them. It reverts when it cannot answer, and a zero it returns is
    /// data, passed on like any other value.
    /// @param priceOracle The Minter's price oracle.
    function readOracle(address priceOracle) internal view returns (OracleReading memory reading) {
        (reading.minPrice, reading.maxPrice, reading.minRate, reading.maxRate) = IWrappedPriceOracle(priceOracle)
            .latestAnswer();
    }

    /// @notice The middle of the collateral price band: the average of its two edges, rounded half up.
    function midPrice(OracleReading memory reading) internal pure returns (uint256 price) {
        price = (reading.minPrice + reading.maxPrice + 1) / 2;
    }

    // the rules the market is judged by
    // ---------------------------------

    /// @notice Whether leverage may be sold against a market state, and the collateral ratio it was judged at.
    /// @dev THE RULE, in one place. A leveraged token is a claim on the residual, whose sensitivity to the
    /// collateral price is `CR/(CR-1)`, so a cap `K` on the leverage sold is a minimum `K/(K-1)` on the ratio at
    /// which any is sold: the min CR. Judged against the backing the caller passes - never storage the caller may
    /// have part-updated - which is the snapshot it priced its amounts from: every leveraged mint is judged before
    /// the trade, on the market its price is taken from - the retail mint, the conversion, and the zero-fee mint
    /// where leveraged tokens exist. Always at the middle of the price band, whatever edge the caller's amounts are
    /// priced at: the ratio is computed exactly as `collateralRatio()` computes it, so a retail caller that
    /// `leveragedMintable()` let through is not turned away here. The dry runs judge by it too, so no forecast shows
    /// a mint its call reverts.
    ///
    /// One mint is judged on the market it leaves instead - the caller passing the snapshot with its deposit
    /// credited: the zero-fee mint of a market's first leveraged tokens, where no holder exists to be diluted and
    /// there is no price to get wrong. A market with no pegged and no collateral reads a ratio of exactly one, below
    /// the min CR, so a retail mint cannot open it; a genesis does, by that mint. Through the retail mint or the
    /// conversion a market's first leveraged tokens are judged before the trade like any others.
    function leveragedMintable(
        uint256 backing,
        OracleReading memory reading,
        uint256 peggedTokenBalance_
    ) internal pure returns (bool mintable, uint256 collateralRatio_) {
        collateralRatio_ = collateralRatio(backing, midPrice(reading), peggedTokenBalance_);
        mintable = collateralRatio_ >= MINIMUM_COLLATERAL_RATIO;
    }

    /// @notice Whether a retail pegged mint may start from a market state, and the collateral ratio it was judged at.
    /// @dev A pegged mint lowers the collateral ratio, so from at or below the min CR it could only leave the market
    /// below it: it needs the market above. Judged at the middle price, as `collateralRatio()` computes it; the walk
    /// then cuts the mint where the ratio reaches the min CR. The incentive config may forbid minting higher up; it
    /// cannot allow it lower.
    function peggedMintable(
        uint256 backing,
        OracleReading memory reading,
        uint256 peggedTokenBalance_
    ) internal pure returns (bool mintable, uint256 collateralRatio_) {
        collateralRatio_ = collateralRatio(backing, midPrice(reading), peggedTokenBalance_);
        mintable = collateralRatio_ > MINIMUM_COLLATERAL_RATIO;
    }

    /// @notice The incentive ratio of the band the market sits in now, judged at the middle of the price band as
    /// every measure of the market is.
    /// @dev On a bound, an action that raises the ratio - redeeming pegged, minting leveraged - is priced in the band
    /// above, where its walk starts, and one that lowers it in the band below: each reports the band it trades in. A
    /// dry run that uses nothing reports this same figure, from its own reading.
    /// @param incentiveConfig The Minter's incentive config, one entry per action.
    /// @param action The action, a `Config_v2` action index.
    /// @param backing The recorded backing.
    /// @param reading The caller's reading of the oracle.
    /// @param peggedTokenBalance_ The pegged tokens the Minter has minted.
    function lookupIncentiveRatio(
        ConfigIncentiveLib.ActionIncentive[4] storage incentiveConfig,
        uint action, // solhint-disable-line explicit-types
        uint256 backing,
        OracleReading memory reading,
        uint256 peggedTokenBalance_
    ) internal view returns (int256 incentiveRatio) {
        ConfigIncentiveLib.ActionIncentive memory config_ = incentiveConfig[action];
        // solhint-disable-next-line explicit-types
        uint band = findBand(
            config_,
            backing,
            midPrice(reading),
            peggedTokenBalance_,
            action == Config_v2.REDEEM_PEGGED || action == Config_v2.MINT_LEVERAGED
        );
        incentiveRatio = ConfigIncentiveLib._incentiveRatio(config_, band);
    }
}
