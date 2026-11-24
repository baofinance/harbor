// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {WhereTheBatchRan} from "@harbor-script/verify/WhereTheBatchRan.sol";

import {UpgradedMarketsMatchANativeDeployChecks} from "@harbor-test/harness/UpgradedMarketsMatchANativeDeployChecks.sol";

/// @title UpgradedMarketsMatchANativeDeployExecutedTest
/// @notice Each of the ten markets not live, where its 1.4 upgrade already ran (forked at the upgrade's first
///         transaction, then its transactions, `<PEG>_UPGRADE_TRANSACTIONS`, replayed), holds the settings a native 1.4
///         deploy of the same markets, made beside it, holds.
/// @dev Run with `lib/bao-base/run run-campaign-test script/verify/empty-markets-to-v4-executed <log> --network <net>
///      [--local] --transactions <PEG>_UPGRADE=<hash>[,<hash>...]...` (README.md).
contract UpgradedMarketsMatchANativeDeployExecutedTest is UpgradedMarketsMatchANativeDeployChecks, WhereTheBatchRan {
    function _fork() internal override {
        _selectTheChainTheBatchRanOn();
    }

    function _upgraded(string memory peg) internal override returns (Config_MinterMarket[] memory) {
        _selectBeforeTheBatch(string.concat(peg, "_UPGRADE"));
        _replayTheBatch(string.concat(peg, "_UPGRADE"));
        return _markets(peg);
    }
}
