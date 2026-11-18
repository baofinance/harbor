// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {EmptyMarketsForSecondGenesisChecks} from "@harbor-test/harness/EmptyMarketsForSecondGenesisChecks.sol";

/// @title EmptyMarketsForSecondGenesisTest
/// @notice GOLD's and SILVER's emptying, checked on a fork of mainnet at `BEFORE_THE_EMPTYING`.
contract EmptyMarketsForSecondGenesisTest is EmptyMarketsForSecondGenesisChecks {}
