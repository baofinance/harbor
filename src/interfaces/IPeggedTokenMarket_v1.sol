// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

/// @title A market as its pegged token calls it
/// @notice The functions a pegged token calls on each of its markets: to redeem a market's part of a redemption, to
///         preview that part, and to read the market's pegged token price for the fair value.
/// @dev Every Minter declares them with these signatures, so a pegged token reaches every version of the Minter
///      through this interface. `IMinter_v4` extends it.
// solhint-disable-next-line contract-name-capwords
interface IPeggedTokenMarket_v1 {
    /// @notice Redeem `peggedIn` of the caller's pegged tokens for wrapped collateral, paid to `receiver`, at the high
    ///         edge of the market's price and rate bands, through its fee or subsidy schedule.
    /// @dev The caller is the pegged token: `Minter_v4` accepts no other. The market redeems at most what it has
    ///      minted. A redemption worth less than a wei of the market's wrapped collateral burns its pegged tokens for
    ///      nothing, rather than reverting: the pegged token refuses a redemption no market pays anything for.
    /// @param peggedIn The pegged tokens to redeem.
    /// @param receiver Who receives the wrapped collateral.
    /// @param minWrappedCollateralOut The least wrapped collateral the caller accepts.
    /// @return wrappedCollateralOut The wrapped collateral paid to `receiver`.
    function redeemPeggedToken(
        uint256 peggedIn,
        address receiver,
        uint256 minWrappedCollateralOut
    ) external returns (uint256 wrappedCollateralOut);

    /// @notice What `redeemPeggedToken(peggedIn, …)` would do in the current state.
    /// @return incentiveRatio The effective incentive ratio: positive a fee, negative a subsidy. Where nothing would be
    ///         paid, the ratio of the band the market is in.
    /// @return wrappedFee The fee, in wrapped collateral.
    /// @return wrappedSubsidy The subsidy the reserve pool would pay, in wrapped collateral, reduced to what it holds.
    /// @return peggedRedeemed The pegged tokens that would be redeemed: at most what the market has minted, and burned
    ///         even where nothing would be paid for them.
    /// @return wrappedCollateralReturned The wrapped collateral that would be paid, the subsidy included.
    /// @return price The price used: the high edge of the price band.
    /// @return rate The rate used: the high edge of the rate band.
    function redeemPeggedTokenDryRun(
        uint256 peggedIn
    )
        external
        view
        returns (
            int256 incentiveRatio,
            uint256 wrappedFee,
            uint256 wrappedSubsidy,
            uint256 peggedRedeemed,
            uint256 wrappedCollateralReturned,
            uint256 price,
            uint256 rate
        );

    /// @notice The market's pegged token price, in units of 1e18, at the middle of its bands: exactly
    ///         min(1e18, collateralRatio()), and 1e18 with nothing minted.
    /// @dev Zero is a real answer: it needs the collateral ratio to underflow 18 decimal places, the collateral worth
    ///      essentially nothing against what the market has minted. A market whose oracle cannot price reverts.
    function peggedTokenPrice() external view returns (uint256 nav);
}
