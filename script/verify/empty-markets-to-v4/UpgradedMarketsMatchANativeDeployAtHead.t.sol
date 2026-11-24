// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UpgradedMarketsMatchANativeDeployChecks} from "@harbor-test/harness/UpgradedMarketsMatchANativeDeployChecks.sol";

/// @title UpgradedMarketsMatchANativeDeployAtHeadTest
/// @notice The ten markets not live, upgraded to release 1.4, compared with a native 1.4 deploy on a fork of mainnet at
///         the chain's head: what the batches meet when they are built and executed.
/// @dev Run with `lib/bao-base/run run-campaign-test script/verify/empty-markets-to-v4 <log>`.
contract UpgradedMarketsMatchANativeDeployAtHeadTest is UpgradedMarketsMatchANativeDeployChecks {
    function _fork() internal override {
        vm.createSelectFork("mainnet");
    }
}
