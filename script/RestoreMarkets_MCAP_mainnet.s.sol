// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Script} from "forge-std/Script.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {RestorePausedMarkets} from "@harbor-script/src/RestorePausedMarkets.sol";
import {FROZEN_MARKETS_CAPTURE} from "@harbor-script/Upgrade_MarketsToV3_mainnet.s.sol";
import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";

/// @notice Restore MCAP's two paused markets, never opened, to the implementations they ran before the pause, as one
///         Safe batch, by the two steps of `RestorePausedMarkets` the tests run: read each minter and pool at the
///         capture's block and each manager at the last block before theirs, then save the batch at the chain's head.
///         It deploys nothing.
/// @dev Run with: lib/bao-base/run run-script RestoreMarkets_MCAP_mainnet --salt harbor_v1 --network mainnet
contract RestoreMarkets_MCAP_mainnet is Script, RestorePausedMarkets, HarborForkBlocks {
    function build() internal override {
        // The config objects are script-side inputs, created outside the broadcast so they are not deployed.
        (, Config_MinterMarket[] memory markets) = pegNamed("MCAP");
        restoreMarkets(
            "MCAP",
            readMarketsRestore(markets, FROZEN_MARKETS_CAPTURE, MANAGERS_BEFORE_THEIR_PAUSE, "mainnet")
        );
    }
}
