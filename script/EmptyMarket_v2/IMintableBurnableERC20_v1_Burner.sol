// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

/// @notice The one-shot burn of a holder's MintableBurnableERC20_v1 tokens without the holder's approval, run as a
///         temporary implementation that restores the token's own in the same call.
interface IMintableBurnableERC20_v1_Burner {
    /// @notice `amount` of `holder`'s tokens were burned without `holder`'s approval.
    event BurnedWithoutTheHoldersApproval(address indexed holder, uint256 amount);

    /// @notice Burn `amount` of `holder`'s tokens without its approval, then upgrade the proxy to `restoreTo`, the
    ///         token's own implementation.
    function burnAndRestore(address holder, uint256 amount, address restoreTo) external;
}
