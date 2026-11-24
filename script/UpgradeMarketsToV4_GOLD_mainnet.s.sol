// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Script} from "forge-std/Script.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {UpgradeMarketToV4} from "@harbor-script/src/UpgradeMarketToV4.sol";
import {FROZEN_MARKETS_CAPTURE} from "@harbor-script/Upgrade_MarketsToV3_mainnet.s.sol";

/// @notice Upgrade GOLD's two markets, emptied for a second genesis, to release 1.4, as one Safe batch, by the two steps
///         of `UpgradeMarketToV4` the tests run: read them at the chain's head, refusing a market that holds anything,
///         then deploy the 1.4 implementations and save the batch.
/// @dev Runs once GOLD's emptying (`EmptyMarkets_GOLD_mainnet`) has executed.
///      Run with: lib/bao-base/run run-script UpgradeMarketsToV4_GOLD_mainnet --salt harbor_v1 --network mainnet
contract UpgradeMarketsToV4_GOLD_mainnet is Script, UpgradeMarketToV4 {
    function build() internal override {
        // The config objects are script-side inputs, created outside the broadcast so they are not deployed.
        (, Config_MinterMarket[] memory markets) = pegNamed("GOLD");
        EmptyAnchorUpgradeInput memory input = readEmptyAnchorUpgrade(
            "GOLD",
            markets,
            FROZEN_MARKETS_CAPTURE,
            "mainnet"
        );

        vm.startBroadcast();
        upgradeEmptyAnchorToV4(input, "mainnet");
        vm.stopBroadcast();
    }
}
