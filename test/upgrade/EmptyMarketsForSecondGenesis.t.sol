// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {
    GoldEmptiedChecks,
    GoldEmptyingBuildChecks,
    SilverEmptiedChecks
} from "@harbor-test/harness/EmptyMarketsForSecondGenesisChecks.sol";

/// @title EmptyMarketsForSecondGenesisGoldTest
/// @notice GOLD's markets after their batch, executed on a fork of mainnet at `BEFORE_THE_EMPTYING`.
contract EmptyMarketsForSecondGenesisGoldTest is GoldEmptiedChecks {}

/// @title EmptyMarketsForSecondGenesisSilverTest
/// @notice SILVER's markets after their batch, executed on a fork of mainnet at `BEFORE_THE_EMPTYING`.
contract EmptyMarketsForSecondGenesisSilverTest is SilverEmptiedChecks {}

/// @title EmptyMarketsForSecondGenesisGoldBuildTest
/// @notice What GOLD's batch is built from, on a fork of mainnet at `BEFORE_THE_EMPTYING`.
contract EmptyMarketsForSecondGenesisGoldBuildTest is GoldEmptyingBuildChecks {}
