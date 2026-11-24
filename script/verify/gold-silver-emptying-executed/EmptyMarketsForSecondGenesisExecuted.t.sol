// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {EmptyMarketsForSecondGenesis} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {WhereTheBatchRan} from "@harbor-script/verify/WhereTheBatchRan.sol";

import {GoldEmptiedChecks, SilverEmptiedChecks} from "@harbor-test/harness/EmptyMarketsForSecondGenesisChecks.sol";

/// @title EmptyMarketsForSecondGenesisGoldExecutedTest
/// @notice GOLD's markets after their batch, where it already ran: forked at the batch's first transaction, the state
///         before it, then the batch's transactions (`GOLD_EMPTYING_TRANSACTIONS`) replayed.
/// @dev Run with `lib/bao-base/run run-campaign-test script/verify/gold-silver-emptying-executed <log> --network <net>
///      [--local] --transactions GOLD_EMPTYING=<hash>[,<hash>...] --match-contract Gold` (README.md).
contract EmptyMarketsForSecondGenesisGoldExecutedTest is GoldEmptiedChecks, WhereTheBatchRan {
    function _fork() internal override {
        _selectBeforeTheBatch(string.concat(_anchor(), "_EMPTYING"));
    }

    function _afterTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory) internal override {
        _replayTheBatch(string.concat(_anchor(), "_EMPTYING"));
    }
}

/// @title EmptyMarketsForSecondGenesisSilverExecutedTest
/// @notice SILVER's markets after their batch, where it already ran: forked at the batch's first transaction, then the
///         batch's transactions (`SILVER_EMPTYING_TRANSACTIONS`) replayed.
contract EmptyMarketsForSecondGenesisSilverExecutedTest is SilverEmptiedChecks, WhereTheBatchRan {
    function _fork() internal override {
        _selectBeforeTheBatch(string.concat(_anchor(), "_EMPTYING"));
    }

    function _afterTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory) internal override {
        _replayTheBatch(string.concat(_anchor(), "_EMPTYING"));
    }
}
