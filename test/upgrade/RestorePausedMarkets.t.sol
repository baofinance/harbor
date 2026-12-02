// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {MarketsRestoredChecks} from "@harbor-script/verify/mcap-restore/RestoreMarketsChecks.sol";

/// @title MarketsRestoredMcapTest
/// @notice MCAP's paused markets restored to the implementations they ran before the pause, on a fork of mainnet at
///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`.
contract MarketsRestoredMcapTest is MarketsRestoredChecks {
    function _anchor() internal pure override returns (string memory) {
        return "MCAP";
    }
}
