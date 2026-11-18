// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {EmptyMarketsOpenOnV4Checks} from "@harbor-test/harness/EmptyMarketsOpenOnV4Checks.sol";

/// @title EmptyMarketsOpenOnV4Test
/// @notice The ten markets not live, upgraded to release 1.4, checked open and working on a fork of mainnet at
///         `BEFORE_THE_EMPTYING`.
contract EmptyMarketsOpenOnV4Test is EmptyMarketsOpenOnV4Checks {}
