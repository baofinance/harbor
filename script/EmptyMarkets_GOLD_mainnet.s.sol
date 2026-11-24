// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Script} from "forge-std/Script.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {EmptyMarketsForSecondGenesis, TakenSail} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {goldMarkets} from "@harbor-script/src/GoldSilverMarkets.sol";
import {FROZEN_MARKETS_CAPTURE} from "@harbor-script/Upgrade_MarketsToV3_mainnet.s.sol";

/// @notice Empty GOLD's two paused markets for a second genesis, as one Safe batch, by the two steps of
///         `EmptyMarketsForSecondGenesis` the tests run: read them at the capture's block, the last before the pause,
///         then deploy the emptiers and save the batch at the chain's head. The batch takes the GOLD::fxUSD leveraged
///         token held in a wallet against the multisig's refund (`goldMarkets`).
/// @dev Run with: lib/bao-base/run run-script EmptyMarkets_GOLD_mainnet --salt harbor_v1 --network mainnet
contract EmptyMarkets_GOLD_mainnet is Script, EmptyMarketsForSecondGenesis {
    function build() internal override {
        // The config objects are script-side inputs, created outside the broadcast so they are not deployed.
        (
            Config_MinterMarket[] memory markets,
            address[][] memory genesisDepositors,
            TakenSail[][] memory takenSails
        ) = goldMarkets();
        AnchorEmptyingInput memory input = readAnchorEmptying(
            "GOLD",
            markets,
            genesisDepositors,
            takenSails,
            FROZEN_MARKETS_CAPTURE,
            "mainnet"
        );

        vm.startBroadcast();
        emptyAnchor(input, "mainnet");
        vm.stopBroadcast();
    }
}
