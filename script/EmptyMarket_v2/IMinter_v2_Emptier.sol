// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

/// @notice The one-shot emptying of a paused Minter_v2 for a second genesis: it burns every token it holds, pays each
///         holder in wrapped collateral and the rest to the owner, sets its records to zero, and is paused again.
interface IMinter_v2_Emptier {
    /// @notice A payment in the minter's wrapped collateral.
    struct Payment {
        address receiver;
        uint256 amount;
    }

    /// @notice `supply` of `token` is outstanding after the minter burned all it held of it.
    error SupplyRemains(address token, uint256 supply);

    /// @notice The minter was emptied: it recorded `peggedTokenBalance` pegged tokens minted and `underlyingCollateral`
    ///         of backing, both now zero, and paid `excess` of its wrapped collateral to the owner after the payments.
    event MinterEmptied(uint256 peggedTokenBalance, uint256 underlyingCollateral, uint256 excess);

    /// @notice Burn all the minter holds of its pegged and leveraged tokens, refusing unless each supply is then zero;
    ///         pay each of `payments` in wrapped collateral and the rest to the owner; set the recorded pegged count and
    ///         backing to zero; then upgrade the proxy to `pauser`. The three tokens are read from `minterV2`, the
    ///         Minter_v2 implementation the minter ran.
    function emptyAndPause(address minterV2, Payment[] calldata payments, address pauser) external;
}
