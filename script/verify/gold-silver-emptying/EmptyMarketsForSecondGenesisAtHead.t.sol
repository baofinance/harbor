// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {EmptyMarketsForSecondGenesisChecks} from "@harbor-test/harness/EmptyMarketsForSecondGenesisChecks.sol";

/// @title EmptyMarketsForSecondGenesisAtHeadTest
/// @notice GOLD's and SILVER's emptying, checked on a fork of mainnet at the chain's head: what the batches meet when
///         they are built and executed.
/// @dev Run with `script/verify/run-campaign-test script/verify/gold-silver-emptying <log>`.
contract EmptyMarketsForSecondGenesisAtHeadTest is EmptyMarketsForSecondGenesisChecks {
    function _fork() internal override {
        vm.createSelectFork("mainnet");
    }
}
