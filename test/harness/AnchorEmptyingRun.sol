// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {console} from "forge-std/Test.sol";
import {LibString} from "@solady/utils/LibString.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {EmptyMarketsForSecondGenesis, TakenSail} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {FROZEN_MARKETS_CAPTURE} from "@harbor-script/Upgrade_MarketsToV3_mainnet.s.sol";

/// @dev The block, listed in test/fork-blocks.toml, the emptying's and the 1.4 upgrade's tests fork at: after the
///      markets' pause and the USD markets' oracles, before GOLD's and SILVER's emptying.
string constant BEFORE_THE_EMPTYING = "usd-oracles-live";

/// @notice The emptying as the scripts run it, held by a test: its two steps, the batch then executed as the multisig
///         executes it.
contract AnchorEmptyingRun is EmptyMarketsForSecondGenesis {
    constructor() {
        _setSaltPrefix("harbor_v1");
    }

    function read(
        string memory anchor,
        Config_MinterMarket[] memory markets,
        address[][] memory genesisDepositors,
        TakenSail[][] memory takenSails
    ) public returns (AnchorEmptyingInput memory) {
        return readAnchorEmptying(anchor, markets, genesisDepositors, takenSails, FROZEN_MARKETS_CAPTURE, "mainnet");
    }

    /// @dev Queue the batch, then execute it as the multisig, logging the gas the execution takes. The figure is a
    ///      guide, not the mainnet cost: it is measured inside one test transaction, where storage the read touched is
    ///      already warm.
    function empty(AnchorEmptyingInput memory input) public {
        emptyAnchor(input, "mainnet");
        uint256 gasBefore = gasleft();
        _executeQueued();
        console.log(string.concat(input.anchor, " batch execution gas ", LibString.toString(gasBefore - gasleft())));
    }
}
