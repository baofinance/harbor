// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Script} from "forge-std/Script.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {RestorePausedMarkets} from "@harbor-script/src/RestorePausedMarkets.sol";
import {FROZEN_MARKETS_CAPTURE} from "@harbor-script/Upgrade_MarketsToV3_mainnet.s.sol";
import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";

/// @notice The restore of paused markets as the script runs it, held by a test: its read and its batch, executed as the
///         multisig executes it.
/// @dev   `Script` marks it, for forge, as code scripts and tests run and nothing deploys, so `forge build --sizes` omits it.
contract RestoreMarketsRun is Script, RestorePausedMarkets, HarborForkBlocks {
    constructor() {
        _setSaltPrefix("harbor_v1");
    }

    function read(Config_MinterMarket[] memory markets) public returns (ContractRestore[] memory) {
        return readMarketsRestore(markets, FROZEN_MARKETS_CAPTURE, MANAGERS_BEFORE_THEIR_PAUSE, "mainnet");
    }

    /// @dev Queue `anchor`'s batch of `restores`, as the script does, and execute it as the multisig.
    function restore(string memory anchor, ContractRestore[] memory restores) public {
        restoreMarkets(anchor, restores);
        _executeQueued();
    }
}
