// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";

import {HarborFixedOwnable} from "@bao/HarborFixedOwnable.sol";

import {IStabilityPool} from "@harbor/interfaces/IStabilityPool.sol";
import {DecrementalFloatingPoint} from "@harbor/math/DecrementalFloatingPoint.sol";
import {StabilityPool_v2} from "@harbor/minter/StabilityPool_v2.sol";
import {LinearMultipleRewardDistributor} from "@harbor/reward/distributor/LinearMultipleRewardDistributor_v2.sol";

import {IStabilityPool_v2_Emptier} from "@harbor-script/EmptyMarket_v2/IStabilityPool_v2_Emptier.sol";

/// @title StabilityPool_v2_Emptier
/// @notice One-shot throwaway implementation that empties a paused StabilityPool_v2 for a second genesis, run atomically
///         as a TEMPORARY proxy implementation between the pauser and the pool's own StabilityPool_v2.
///         `emptyAndRestore`, in one transaction:
///           1. deletes each listed holder's record and withdrawal request, refusing a record at another loss product
///              than the supply's, and holders who do not hold the whole supply between them: so every balance it
///              deletes is the record's amount, and no unlisted holder is left with a deposit the pool no longer backs;
///           2. sets the supply to the record a pool has before its first deposit, in its history too, and the loss
///              error to zero;
///           3. sends all the pool holds of its asset token to the asset receiver;
///           4. deletes each active reward token's stream record, and sends all the pool holds of that token to the
///              owner;
///           5. upgrades the proxy back to the StabilityPool_v2 implementation the pool ran.
///         The pool it leaves has no supply and every reward stream record zero: the state in which the v2 to v3 upgrade
///         takes a pool directly, with no migration.
/// @dev Owner-gated and single-shot by construction: it upgrades away from itself in the same transaction, so
///      `emptyAndRestore` can never run twice. Storage safety: it reaches each namespace it touches (the pool's and the
///      linear distributor's) through StabilityPool_v2's own struct types at the namespaces' ERC-7201 slots, which
///      storage-successor verifies against their canonical hashes; the bao-upgrades-from below makes storage-successor
///      compare those structs against StabilityPool_v2's same namespaces. OZ sees only @custom:oz-upgrades and validates
///      it in isolation.
/// @custom:oz-upgrades
/// @custom:bao-upgrades-from src/minter/StabilityPool_v2.sol:StabilityPool_v2
// solhint-disable-next-line contract-name-capwords
contract StabilityPool_v2_Emptier is Initializable, UUPSUpgradeable, HarborFixedOwnable, IStabilityPool_v2_Emptier {
    using EnumerableSet for EnumerableSet.AddressSet;
    using SafeERC20 for IERC20;

    /// @dev The pool's ERC-7201 slot, reached through the canonical `StabilityPoolStorage` type below, so only the slot
    ///      is copied and the layout cannot drift.
    bytes32 private constant _STABILITYPOOL_STORAGE =
        0xcb62d703974340239a82baeadff6ad7af3673eb85d9779bde2587fc9e0e3e400;

    /// @dev The linear distributor's ERC-7201 slot, reached through the canonical
    ///      `LinearMultipleRewardDistributorStorage` type below (same guarantee as above).
    bytes32 private constant _LINEARMULTIPLEREWARDDISTRIBUTOR_STORAGE =
        0xe9dd8489e2940f6fb582767a094c112cfce2739b7a5f3357b085cab0a6a7d300;

    /// @param owner_ The account authorised to run the emptying - the same account that owns the proxy (the Harbor
    ///        multisig in production).
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor(address owner_) HarborFixedOwnable(address(0), owner_, 0) {
        _disableInitializers();
    }

    /// @inheritdoc IStabilityPool_v2_Emptier
    function emptyAndRestore(
        address stabilityPoolV2,
        address[] calldata holders,
        address assetReceiver
    ) external onlyOwner {
        StabilityPool_v2.StabilityPoolStorage storage $pool = _stabilityPoolStorage();
        StabilityPool_v2.TokenBalance memory supply = $pool.totalAssetSupply;
        uint256 listed;
        for (uint256 h = 0; h < holders.length; ++h) {
            StabilityPool_v2.TokenBalance memory record = $pool.assetBalances[holders[h]];
            if (record.product != supply.product) {
                revert HolderRecordAtAnotherLossProduct(holders[h], record.product, supply.product);
            }
            listed += record.amount;
            delete $pool.assetBalances[holders[h]];
            delete $pool.withdrawalRequests[holders[h]];
        }
        if (listed != supply.amount) {
            revert ListedHoldersHoldOtherThanTheSupply(supply.amount, listed);
        }

        // The record `StabilityPool_v2.initialize` writes, recorded as its `_recordTotalSupply` records a supply: over
        // the history's last record where that is of the same second, after it otherwise.
        StabilityPool_v2.TokenBalance memory empty = StabilityPool_v2.TokenBalance({
            product: DecrementalFloatingPoint.init(),
            amount: 0,
            updatedAt: uint40(block.timestamp)
        });
        uint256 historyLength = $pool.totalAssetSupplyHistoryLength;
        // slither-disable-next-line incorrect-equality
        if ($pool.totalAssetSupplyHistory[historyLength - 1].updatedAt == empty.updatedAt) {
            $pool.totalAssetSupplyHistory[historyLength - 1] = empty;
        } else {
            $pool.totalAssetSupplyHistory[historyLength] = empty;
            $pool.totalAssetSupplyHistoryLength = historyLength + 1;
        }
        $pool.totalAssetSupply = empty;
        $pool.lastAssetLossError = 0;

        IERC20 asset = IERC20(IStabilityPool(stabilityPoolV2).ASSET_TOKEN());
        uint256 assets = asset.balanceOf(address(this));
        asset.safeTransfer(assetReceiver, assets);

        LinearMultipleRewardDistributor.LinearMultipleRewardDistributorStorage storage $reward = _rewardStorage();
        address[] memory rewardTokens = $reward.activeRewardTokens.values();
        for (uint256 t = 0; t < rewardTokens.length; ++t) {
            delete $reward.rewardData[rewardTokens[t]];
            IERC20(rewardTokens[t]).safeTransfer(owner(), IERC20(rewardTokens[t]).balanceOf(address(this)));
        }

        emit PoolEmptied(supply.amount, assetReceiver, assets);

        upgradeToAndCall(stabilityPoolV2, "");
    }

    /// @inheritdoc UUPSUpgradeable
    function _authorizeUpgrade(address) internal override onlyOwner {} // solhint-disable-line no-empty-blocks

    /// @dev The pool's namespaced storage, referenced through its canonical struct type at its fixed slot.
    function _stabilityPoolStorage() private pure returns (StabilityPool_v2.StabilityPoolStorage storage $) {
        // solhint-disable-next-line no-inline-assembly
        assembly {
            $.slot := _STABILITYPOOL_STORAGE
        }
    }

    /// @dev The distributor's namespaced storage, referenced through its canonical struct type at its fixed slot.
    function _rewardStorage()
        private
        pure
        returns (LinearMultipleRewardDistributor.LinearMultipleRewardDistributorStorage storage $)
    {
        // solhint-disable-next-line no-inline-assembly
        assembly {
            $.slot := _LINEARMULTIPLEREWARDDISTRIBUTOR_STORAGE
        }
    }
}
