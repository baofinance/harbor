// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

/// @notice The one-shot emptying of a paused StabilityPool_v2 for a second genesis: it sends its asset tokens to a
///         receiver and its reward tokens to the owner, leaves the records a pool has before its first deposit, and is
///         paused again.
interface IStabilityPool_v2_Emptier {
    /// @notice The listed `holder`'s record is at loss product `product`, the supply's at `supplyProduct`.
    error HolderRecordAtAnotherLossProduct(address holder, uint128 product, uint128 supplyProduct);

    /// @notice The listed holders' records hold `listed` of a supply of `supply`.
    error ListedHoldersHoldOtherThanTheSupply(uint256 supply, uint256 listed);

    /// @notice The pool was emptied: its supply of `supply` was deleted with its holders' records, and `assets` of its
    ///         asset token were sent to `assetReceiver`.
    event PoolEmptied(uint256 supply, address indexed assetReceiver, uint256 assets);

    /// @notice Delete each of `holders`' records and withdrawal requests, refusing unless each record is at the
    ///         supply's loss product and together they hold the whole supply; set the supply to the record a pool has
    ///         before its first deposit, in its history too, and the loss error to zero; send all the pool holds of its
    ///         asset token, read from `stabilityPoolV2`, the StabilityPool_v2 implementation the pool ran, to
    ///         `assetReceiver`; delete each active reward token's stream record and send all the pool holds of that
    ///         token to the owner; then upgrade the proxy to `pauser`.
    function emptyAndPause(
        address stabilityPoolV2,
        address[] calldata holders,
        address assetReceiver,
        address pauser
    ) external;
}
