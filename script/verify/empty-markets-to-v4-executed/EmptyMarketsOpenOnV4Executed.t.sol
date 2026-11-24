// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {WhereTheBatchRan} from "@harbor-script/verify/WhereTheBatchRan.sol";

import {EmptyMarketsOpenOnV4Checks} from "@harbor-test/harness/EmptyMarketsOpenOnV4Checks.sol";

/// @title EmptyMarketsOpenOnV4ExecutedTest
/// @notice The ten markets not live, checked open and working where their 1.4 upgrade already ran: each anchor's
///         markets forked at its upgrade's first transaction, then its transactions (`<PEG>_UPGRADE_TRANSACTIONS`)
///         replayed.
/// @dev Run with `lib/bao-base/run run-campaign-test script/verify/empty-markets-to-v4-executed <log> --network <net>
///      [--local] --transactions <PEG>_UPGRADE=<hash>[,<hash>...]...` (README.md).
contract EmptyMarketsOpenOnV4ExecutedTest is EmptyMarketsOpenOnV4Checks, WhereTheBatchRan {
    function _fork() internal override {
        _selectTheChainTheBatchRanOn();
    }

    function _upgraded(string memory peg) internal override returns (Config_MinterMarket[] memory) {
        _selectBeforeTheBatch(string.concat(peg, "_UPGRADE"));
        _replayTheBatch(string.concat(peg, "_UPGRADE"));
        return _markets(peg);
    }
}
