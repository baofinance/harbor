// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Vm} from "forge-std/Vm.sol";

import {EmptyMarketsForSecondGenesis} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";

import {GoldEmptiedChecks, SilverEmptiedChecks} from "@harbor-test/harness/EmptyMarketsForSecondGenesisChecks.sol";

Vm constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

/// @dev Select `EMPTYING_FORK` (an alias from foundry.toml, `local` or `mainnet`, or a URL) at the block named by
///      `<anchor>_EMPTYING_<when>_BLOCK`.
function selectWhereTheBatchRan(string memory anchor, string memory when) {
    VM.createSelectFork(VM.envString("EMPTYING_FORK"), VM.envUint(string.concat(anchor, "_EMPTYING_", when, "_BLOCK")));
}

/// @title EmptyMarketsForSecondGenesisGoldExecutedTest
/// @notice GOLD's markets after their batch, read where it already ran: the state before it at
///         `GOLD_EMPTYING_BEFORE_BLOCK`, the state after it at `GOLD_EMPTYING_AFTER_BLOCK`.
/// @dev Run with `script/verify/run-campaign-test script/verify/gold-silver-emptying-executed <log> --match-contract
///      Gold` (README.md).
contract EmptyMarketsForSecondGenesisGoldExecutedTest is GoldEmptiedChecks {
    function _fork() internal override {
        selectWhereTheBatchRan(_anchor(), "BEFORE");
    }

    function _afterTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory) internal override {
        selectWhereTheBatchRan(_anchor(), "AFTER");
    }
}

/// @title EmptyMarketsForSecondGenesisSilverExecutedTest
/// @notice SILVER's markets after their batch, read where it already ran: the state before it at
///         `SILVER_EMPTYING_BEFORE_BLOCK`, the state after it at `SILVER_EMPTYING_AFTER_BLOCK`.
contract EmptyMarketsForSecondGenesisSilverExecutedTest is SilverEmptiedChecks {
    function _fork() internal override {
        selectWhereTheBatchRan(_anchor(), "BEFORE");
    }

    function _afterTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory) internal override {
        selectWhereTheBatchRan(_anchor(), "AFTER");
    }
}
