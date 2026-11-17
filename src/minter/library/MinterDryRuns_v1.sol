// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {Token} from "@bao/Token.sol";

import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {Minter_v4} from "@harbor/minter/Minter_v4.sol";
import {Config_v2} from "@harbor/minter/library/Config_v2.sol";
import {MinterAdjustments_v1} from "@harbor/minter/library/MinterAdjustments_v1.sol";
import {MinterValuationLib} from "@harbor/minter/library/MinterValuationLib.sol";

/// @title The Minter's dry runs of a retail mint or redeem
/// @notice What the pegged mint, the leveraged mint and the leveraged redeem would do, were the caller to make the
///         call now with the amount given.
/// @dev An external library, reached by `DELEGATECALL`, so it runs as `Minter_v4`: `address(this)` is the Minter and
///      `msg.sender` the Minter's caller. It reads the Minter's storage through the pointer the Minter passes, and
///      takes the Minter's immutables as an argument, since it cannot read them. Each function is called once in a
///      call to the Minter.
// solhint-disable-next-line contract-name-capwords
library MinterDryRuns_v1 {
    /// @notice The Minter's `mintPeggedTokenDryRun(wrappedCollateralIn, maxFeeRatio)`.
    /// @param $ The Minter's storage.
    /// @param tokens The Minter's tokens.
    /// @param wrappedCollateralIn The wrapped collateral offered, or `type(uint256).max` for the caller's whole
    ///        balance.
    /// @param maxFeeRatio The highest fee ratio the mint may pay.
    function mintPeggedTokenDryRun(
        Minter_v4.MinterStorage storage $,
        MinterValuationLib.Tokens memory tokens,
        uint256 wrappedCollateralIn,
        uint256 maxFeeRatio
    )
        external
        view
        returns (
            int256 incentiveRatio,
            uint256 wrappedFee,
            uint256 wrappedCollateralUsed,
            uint256 peggedMinted,
            uint256 price,
            uint256 rate
        )
    {
        wrappedCollateralIn = Token.allOfQuiet(msg.sender, tokens.wrappedCollateral, wrappedCollateralIn);
        MinterValuationLib.OracleReading memory reading = MinterValuationLib.readOracle($.priceOracle);
        (price, rate) = (reading.minPrice, reading.minRate); // the edges the mint reads
        MinterValuationLib.CollateralRatioData memory data = MinterValuationLib.CollateralRatioData(
            $.underlyingCollateral,
            price,
            rate,
            MinterValuationLib.peggedTokenBalance(tokens.pegged),
            MinterValuationLib.leveragedTokenBalance(tokens.leveraged)
        );
        // At or below the min CR, or while the pegged token's fair value is below 1, the call refuses, so nothing
        // would be minted: the amounts stay zero, and the incentive ratio below falls back to the band's, as it does
        // wherever nothing is used.
        // slither-disable-next-line unused-return only whether the call refuses is needed
        (bool mintable, ) = MinterValuationLib.peggedMintable(
            data.underlyingCollateral,
            reading,
            data.peggedTokenBalance
        );
        // this market's own price, for the fair value, from the reading above, so the oracle is read once
        if (
            mintable &&
            IPeggedToken_v1(tokens.pegged).fairValueWithCallerPrice(
                MinterValuationLib.peggedTokenPrice(
                    data.peggedTokenBalance,
                    data.underlyingCollateral,
                    MinterValuationLib.midPrice(reading)
                )
            ) >=
                1 ether
        ) {
            // slither-disable-next-line unused-return a dry run does not touch the backing record
            (wrappedFee, peggedMinted, wrappedCollateralUsed, ) = MinterAdjustments_v1.mintPeggedAdjustments(
                $.incentiveConfig[Config_v2.MINT_PEGGED],
                wrappedCollateralIn,
                data,
                maxFeeRatio,
                MinterValuationLib.MINIMUM_COLLATERAL_RATIO
            );
        }
        if (peggedMinted > 0) {
            incentiveRatio = int256(Math.mulDiv(wrappedFee, 1 ether, wrappedCollateralUsed));
        } else {
            // The call takes nothing from a mint that buys no whole pegged token - the plain mint reverts, the
            // capped one reports nothing consumed - and its dry run says the same: nothing used, no fee, and the
            // ratio of the band the market is in.
            (wrappedFee, wrappedCollateralUsed) = (0, 0);
            incentiveRatio = MinterValuationLib.lookupIncentiveRatio(
                $.incentiveConfig,
                Config_v2.MINT_PEGGED,
                data.underlyingCollateral,
                reading,
                data.peggedTokenBalance
            );
        }
    }

    /// @notice The Minter's `mintLeveragedTokenDryRun(wrappedCollateralIn)`.
    /// @param $ The Minter's storage.
    /// @param tokens The Minter's tokens.
    /// @param wrappedCollateralIn The wrapped collateral offered, or `type(uint256).max` for the caller's whole
    ///        balance.
    function mintLeveragedTokenDryRun(
        Minter_v4.MinterStorage storage $,
        MinterValuationLib.Tokens memory tokens,
        uint256 wrappedCollateralIn
    )
        external
        view
        returns (
            int256 incentiveRatio,
            uint256 wrappedFee,
            uint256 wrappedSubsidy,
            uint256 wrappedCollateralUsed,
            uint256 leveragedMinted,
            uint256 price,
            uint256 rate
        )
    {
        wrappedCollateralIn = Token.allOfQuiet(msg.sender, tokens.wrappedCollateral, wrappedCollateralIn);
        MinterValuationLib.OracleReading memory reading = MinterValuationLib.readOracle($.priceOracle);
        (price, rate) = (reading.maxPrice, reading.minRate); // the edges the mint reads
        MinterValuationLib.CollateralRatioData memory data = MinterValuationLib.CollateralRatioData(
            $.underlyingCollateral,
            price,
            rate,
            MinterValuationLib.peggedTokenBalance(tokens.pegged),
            MinterValuationLib.leveragedTokenBalance(tokens.leveraged)
        );

        // Below the min CR the call reverts, so nothing would be minted: the amounts stay zero, and the incentive
        // ratio below falls back to the band's, as it does wherever nothing is used.
        // slither-disable-next-line unused-return only whether the call reverts is needed
        (bool mintable, ) = MinterValuationLib.leveragedMintable(
            data.underlyingCollateral,
            reading,
            data.peggedTokenBalance
        );
        if (mintable) {
            uint256 reserveBalance = IERC20(tokens.wrappedCollateral).balanceOf($.reservePool);
            // slither-disable-next-line unused-return a dry run does not touch the backing record
            (wrappedFee, wrappedSubsidy, leveragedMinted, wrappedCollateralUsed, ) = MinterAdjustments_v1
                .mintLeveragedAdjustments(
                    $.incentiveConfig[Config_v2.MINT_LEVERAGED],
                    wrappedCollateralIn,
                    data,
                    reserveBalance
                );
        }
        // slither-disable-next-line incorrect-equality
        if (wrappedCollateralUsed == 0) {
            incentiveRatio = MinterValuationLib.lookupIncentiveRatio(
                $.incentiveConfig,
                Config_v2.MINT_LEVERAGED,
                data.underlyingCollateral,
                reading,
                data.peggedTokenBalance
            );
        } else {
            uint256 incentive;
            int256 sign;
            if (wrappedFee > wrappedSubsidy) {
                incentive = wrappedFee - wrappedSubsidy;
                sign = 1;
            } else {
                incentive = wrappedSubsidy - wrappedFee;
                sign = -1;
            }
            incentiveRatio = sign * int256(Math.mulDiv(incentive, 1 ether, wrappedCollateralUsed));
        }
    }

    /// @notice The Minter's `redeemLeveragedTokenDryRun(leveragedIn)`.
    /// @param $ The Minter's storage.
    /// @param tokens The Minter's tokens.
    /// @param leveragedIn The leveraged tokens offered, or `type(uint256).max` for the caller's whole balance.
    function redeemLeveragedTokenDryRun(
        Minter_v4.MinterStorage storage $,
        MinterValuationLib.Tokens memory tokens,
        uint256 leveragedIn
    )
        external
        view
        returns (
            int256 incentiveRatio,
            uint256 wrappedFee,
            uint256 leveragedRedeemed,
            uint256 wrappedCollateralReturned,
            uint256 price,
            uint256 rate
        )
    {
        leveragedIn = Token.allOfQuiet(msg.sender, tokens.leveraged, leveragedIn);
        uint256 leveragedTokenBalance_ = MinterValuationLib.leveragedTokenBalance(tokens.leveraged);
        leveragedIn = MinterValuationLib.redeemableQuiet(leveragedIn, leveragedTokenBalance_);
        MinterValuationLib.OracleReading memory reading = MinterValuationLib.readOracle($.priceOracle);
        (price, rate) = (reading.minPrice, reading.maxRate); // the edges the redeem reads
        MinterValuationLib.CollateralRatioData memory data = MinterValuationLib.CollateralRatioData(
            $.underlyingCollateral,
            price,
            rate,
            MinterValuationLib.peggedTokenBalance(tokens.pegged),
            leveragedTokenBalance_
        );

        // slither-disable-next-line unused-return a dry run does not touch the backing record
        (wrappedFee, leveragedRedeemed, wrappedCollateralReturned, ) = MinterAdjustments_v1.redeemLeveragedAdjustments(
            $.incentiveConfig[Config_v2.REDEEM_LEVERAGED],
            leveragedIn,
            data
        );
        // slither-disable-next-line incorrect-equality
        incentiveRatio = wrappedCollateralReturned == 0
            ? MinterValuationLib.lookupIncentiveRatio(
                $.incentiveConfig,
                Config_v2.REDEEM_LEVERAGED,
                data.underlyingCollateral,
                reading,
                data.peggedTokenBalance
            )
            : int256(Math.mulDiv(wrappedFee, 1 ether, wrappedCollateralReturned + wrappedFee));
    }
}
