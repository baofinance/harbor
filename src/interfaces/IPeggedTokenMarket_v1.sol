// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

/// @title A market as its pegged token calls it
/// @notice The functions a pegged token calls on each of its markets: to redeem a market's part of a redemption, to
///         preview that part, and to read the market's pegged token price for the fair value.
/// @dev The Minter declares them with these signatures, so a pegged token reaches every version of the Minter through
///      this interface.
// solhint-disable-next-line contract-name-capwords
interface IPeggedTokenMarket_v1 {
    /// @notice Redeem `peggedIn` pegged tokens of the caller for wrapped collateral, paid to `receiver`.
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

    /// @notice The market's pegged token price, in units of 1e18, at the middle of its bands.
    function peggedTokenPrice() external view returns (uint256 nav);
}
