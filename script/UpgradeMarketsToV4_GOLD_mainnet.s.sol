// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UpgradeAnchorToV4Script} from "@harbor-script/src/UpgradeAnchorToV4Script.sol";

/// @notice Upgrade GOLD's markets, emptied for a second genesis, to release 1.4 (`UpgradeAnchorToV4Script`).
/// @dev Runs once GOLD's emptying (`EmptyMarkets_GOLD_mainnet`) has executed.
contract UpgradeMarketsToV4_GOLD_mainnet is UpgradeAnchorToV4Script {
    function _peg() internal pure override returns (string memory) {
        return "GOLD";
    }
}
