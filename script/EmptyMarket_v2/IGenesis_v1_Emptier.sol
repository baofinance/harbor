// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

/// @notice The one-shot emptying of an ended Genesis_v1 for a second genesis: it sends its tokens on, leaves the records
///         a genesis has before its first deposit, and is paused.
interface IGenesis_v1_Emptier {
    /// @notice The genesis was emptied: it sent on `pegged` of its pegged token and `leveraged` of its leveraged token,
    ///         and deleted the shares of `depositors` depositors with its totals and its ended flag.
    event GenesisEmptied(uint256 pegged, uint256 leveraged, uint256 depositors);

    /// @notice Send all the genesis holds of its pegged token to `peggedReceiver`, of its leveraged token to
    ///         `leveragedReceiver`, and of its wrapped collateral to the owner; delete each of `depositors`' shares,
    ///         the totals recorded at its end and its ended flag; then upgrade the proxy to `pauser`. The three tokens
    ///         are read from `genesisV1`, the Genesis_v1 implementation the genesis ran.
    function emptyAndPause(
        address genesisV1,
        address[] calldata depositors,
        address peggedReceiver,
        address leveragedReceiver,
        address pauser
    ) external;
}
