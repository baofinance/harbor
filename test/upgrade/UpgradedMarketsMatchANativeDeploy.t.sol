// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UpgradedMarketsMatchANativeDeployChecks} from "@harbor-test/harness/UpgradedMarketsMatchANativeDeployChecks.sol";

/// @title UpgradedMarketsMatchANativeDeployTest
/// @notice The ten markets not live, upgraded to release 1.4, compared with a native 1.4 deploy on a fork of mainnet at
///         `BEFORE_THE_EMPTYING`.
contract UpgradedMarketsMatchANativeDeployTest is UpgradedMarketsMatchANativeDeployChecks {}
