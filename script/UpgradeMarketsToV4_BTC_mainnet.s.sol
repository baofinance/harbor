// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UpgradeAnchorToV4Script} from "@harbor-script/src/UpgradeAnchorToV4Script.sol";

/// @notice Upgrade BTC's markets, live on release 1.3, to release 1.4 (`UpgradeAnchorToV4Script`).
contract UpgradeMarketsToV4_BTC_mainnet is UpgradeAnchorToV4Script {
    function _peg() internal pure override returns (string memory) {
        return "BTC";
    }
}
