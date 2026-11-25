// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {GoldEmptyingBuildChecks} from "@harbor-test/harness/EmptyMarketsForSecondGenesisChecks.sol";

import {GoldEmptyingClaims, SilverEmptyingClaims} from "@harbor-script/verify/gold-silver-emptying/EmptyingClaims.sol";

/// @title EmptyMarketsForSecondGenesisGoldAtHeadTest
/// @notice GOLD's markets after their batch, built and executed on a fork of mainnet at the chain's head: what the
///         batch meets when it is built and executed, and every change it makes claimed.
/// @dev Run with `lib/bao-base/run run-campaign-test script/verify/gold-silver-emptying <log> --state <file>...
///      --type <emptier>...` (README.md).
contract EmptyMarketsForSecondGenesisGoldAtHeadTest is GoldEmptyingClaims {
    function _fork() internal override {
        vm.createSelectFork("mainnet");
    }
}

/// @title EmptyMarketsForSecondGenesisSilverAtHeadTest
/// @notice SILVER's markets after their batch, built and executed on a fork of mainnet at the chain's head, and every
///         change it makes claimed.
contract EmptyMarketsForSecondGenesisSilverAtHeadTest is SilverEmptyingClaims {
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
