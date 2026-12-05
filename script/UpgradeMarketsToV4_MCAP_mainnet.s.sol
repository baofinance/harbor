// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UpgradeAnchorToV4Script} from "@harbor-script/src/UpgradeAnchorToV4Script.sol";

/// @notice Upgrade MCAP's markets, never opened, to release 1.4 (`UpgradeAnchorToV4Script`).
/// @dev Runs once MCAP's restore (`RestoreMarkets_MCAP_mainnet`) has executed.
contract UpgradeMarketsToV4_MCAP_mainnet is UpgradeAnchorToV4Script {
    function _peg() internal pure override returns (string memory) {
        return "MCAP";
    }
}
