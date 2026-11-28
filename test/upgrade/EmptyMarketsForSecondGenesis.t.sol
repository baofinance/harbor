// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {
    GoldEmptyingBuildChecks,
    GoldPaymentChecks,
    SilverPaymentChecks
} from "@harbor-test/harness/EmptyMarketsForSecondGenesisChecks.sol";

/// @title EmptyMarketsForSecondGenesisGoldTest
/// @notice GOLD's markets after their batch, executed on a fork of mainnet at
///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, and what it pays.
contract EmptyMarketsForSecondGenesisGoldTest is GoldPaymentChecks {}

/// @title EmptyMarketsForSecondGenesisSilverTest
/// @notice SILVER's markets after their batch, executed on a fork of mainnet at
///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, and what it pays.
contract EmptyMarketsForSecondGenesisSilverTest is SilverPaymentChecks {}

/// @title EmptyMarketsForSecondGenesisGoldBuildTest
/// @notice What GOLD's batch is built from, on a fork of mainnet at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`.
contract EmptyMarketsForSecondGenesisGoldBuildTest is GoldEmptyingBuildChecks {}
