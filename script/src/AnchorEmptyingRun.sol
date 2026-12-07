// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/Test.sol";
import {LibString} from "@solady/utils/LibString.sol";

import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {EmptyMarketsForSecondGenesis, TakenSail} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {FROZEN_MARKETS_CAPTURE} from "@harbor-script/Upgrade_MarketsToV3_mainnet.s.sol";
import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";

/// @notice The emptying as the scripts run it, held by a test: its read and its build, then the batch executed as the
///         multisig executes it.
/// @dev   `Script` marks it, for forge, as code scripts and tests run and nothing deploys, so `forge build --sizes` omits it.
contract AnchorEmptyingRun is Script, EmptyMarketsForSecondGenesis, HarborForkBlocks {
    constructor() {
        _setSaltPrefix("harbor_v1");
    }

    function read(
        string memory anchor,
        Config_MinterMarket[] memory markets,
        address[][] memory genesisDepositors,
        TakenSail[][] memory takenSails
    ) public returns (AnchorEmptyingInput memory) {
        return
            readAnchorEmptying(
                anchor,
                markets,
                genesisDepositors,
                takenSails,
                FROZEN_MARKETS_CAPTURE,
                MANAGERS_BEFORE_THEIR_PAUSE,
                "mainnet"
            );
    }

    /// @dev Deploy the emptiers and queue the batch, as the script does; returns the deployment state the build made,
    ///      which names the implementations it deployed.
    function build(AnchorEmptyingInput memory input) public returns (DeploymentTypes.State memory) {
        return emptyAnchor(input, "mainnet");
    }

    /// @dev Execute the batch queued for `anchor` as the multisig, logging the gas the execution takes. The figure is a
    ///      guide, not the mainnet cost: it is measured inside one test transaction, where storage the read touched is
    ///      already warm.
    function execute(string memory anchor) public {
        uint256 gasBefore = gasleft();
        _executeQueued();
        console.log(string.concat(anchor, " batch execution gas ", LibString.toString(gasBefore - gasleft())));
    }
}
