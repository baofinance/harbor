// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {
    GoldEmptiedChecks,
    GoldEmptyingBuildChecks,
    SilverEmptiedChecks
} from "@harbor-test/harness/EmptyMarketsForSecondGenesisChecks.sol";

/// @title EmptyMarketsForSecondGenesisGoldAtHeadTest
/// @notice GOLD's markets after their batch, built and executed on a fork of mainnet at the chain's head: what the
///         batch meets when it is built and executed.
/// @dev Run with `lib/bao-base/run run-campaign-test script/verify/gold-silver-emptying <log>`.
contract EmptyMarketsForSecondGenesisGoldAtHeadTest is GoldEmptiedChecks {
    function _fork() internal override {
        vm.createSelectFork("mainnet");
    }
}

/// @title EmptyMarketsForSecondGenesisSilverAtHeadTest
/// @notice SILVER's markets after their batch, built and executed on a fork of mainnet at the chain's head.
contract EmptyMarketsForSecondGenesisSilverAtHeadTest is SilverEmptiedChecks {
    function _fork() internal override {
        vm.createSelectFork("mainnet");
    }
}

/// @title EmptyMarketsForSecondGenesisGoldBuildAtHeadTest
/// @notice What GOLD's batch is built from, on a fork of mainnet at the chain's head.
contract EmptyMarketsForSecondGenesisGoldBuildAtHeadTest is GoldEmptyingBuildChecks {
    function _fork() internal override {
        vm.createSelectFork("mainnet");
    }
}
