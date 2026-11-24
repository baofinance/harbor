// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {CommonBase} from "forge-std/Base.sol";

import {DeploymentCheckLib} from "@bao-test/snap/DeploymentCheckLib.sol";

/// @title WhereTheBatchRan
/// @notice The chain a batch already ran on, and its transactions there, for a campaign that checks the batch where it
///         ran (`script/verify/*-executed/`): such a check forks before the batch and replays it, where a check at the
///         chain's head executes it.
/// @dev `lib/bao-base/run run-campaign-test` gives both: `--network <net> [--local]` as `EXECUTED_ON`, a foundry.toml
///      alias, `local` or `mainnet`; each `--transactions <NAME>=<hash>[,<hash>...]` as `<NAME>_TRANSACTIONS`, the
///      batch's transactions in the order they ran. On mainnet a batch is the Safe's one transaction; on a local node,
///      the transactions run-batch mined into one block, which it prints. Each is read through a virtual function.
abstract contract WhereTheBatchRan is CommonBase {
    /// @notice No transaction is given for the batch named `name`.
    error NoTransactionsFor(string name);

    /// @dev The chain the batch ran on.
    function _executedOn() internal view virtual returns (string memory) {
        return vm.envString("EXECUTED_ON");
    }

    /// @dev The transactions of the batch named `name` (`GOLD_EMPTYING`, `USD_UPGRADE`), in the order they ran.
    function _batchTransactions(string memory name) internal view virtual returns (bytes32[] memory transactions) {
        transactions = DeploymentCheckLib.transactions(
            vm.envString(string.concat(name, DeploymentCheckLib.TRANSACTIONS))
        );
        if (transactions.length == 0) {
            revert NoTransactionsFor(name);
        }
    }

    /// @dev Select the chain the batch ran on, at its head.
    function _selectTheChainTheBatchRanOn() internal {
        vm.createSelectFork(_executedOn());
    }

    /// @dev Select the chain the batch named `name` ran on, as it was before the batch: at its first transaction.
    function _selectBeforeTheBatch(string memory name) internal {
        vm.createSelectFork(_executedOn(), _batchTransactions(name)[0]);
    }

    /// @dev The batch named `name` replayed, in order, on the fork selected before it: the state after it.
    function _replayTheBatch(string memory name) internal {
        DeploymentCheckLib.replay(_batchTransactions(name));
    }
}
