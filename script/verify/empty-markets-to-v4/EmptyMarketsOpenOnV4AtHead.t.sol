// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {EmptyMarketsOpenOnV4Checks} from "@harbor-test/harness/EmptyMarketsOpenOnV4Checks.sol";

/// @title EmptyMarketsOpenOnV4AtHeadTest
/// @notice The ten markets not live, upgraded to release 1.4, checked open and working on a fork of mainnet at the
///         chain's head: what the batches meet when they are built and executed.
/// @dev Run with `lib/bao-base/run run-campaign-test script/verify/empty-markets-to-v4 <log>`.
contract EmptyMarketsOpenOnV4AtHeadTest is EmptyMarketsOpenOnV4Checks {
    function _fork() internal override {
        vm.createSelectFork("mainnet");
    }
}
