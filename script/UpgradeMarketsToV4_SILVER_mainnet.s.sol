// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UpgradeAnchorToV4Script} from "@harbor-script/src/UpgradeAnchorToV4Script.sol";

/// @notice Upgrade SILVER's markets, emptied for a second genesis, to release 1.4 (`UpgradeAnchorToV4Script`).
/// @dev Runs once SILVER's emptying (`EmptyMarkets_SILVER_mainnet`) has executed.
contract UpgradeMarketsToV4_SILVER_mainnet is UpgradeAnchorToV4Script {
    function _peg() internal pure override returns (string memory) {
        return "SILVER";
    }
}
