// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Script} from "forge-std/Script.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {UpgradeMarketToV4} from "@harbor-script/src/UpgradeMarketToV4.sol";

/// @notice The script that upgrades one anchor's markets on mainnet to release 1.4, as one Safe batch, by the two steps
///         of `UpgradeMarketToV4` the tests run: read the anchor at the chain's head, refusing one the upgrade does not
///         take, then deploy the 1.4 implementations and save the batch. Each anchor's script names its peg.
/// @dev Run an anchor's script with:
///        lib/bao-base/run run-script UpgradeMarketsToV4_<PEG>_mainnet --salt harbor_v1 --network mainnet
abstract contract UpgradeAnchorToV4Script is Script, UpgradeMarketToV4 {
    /// @dev The anchor whose markets the script upgrades.
    function _peg() internal pure virtual returns (string memory);

    function build() internal override {
        // The config objects are script-side inputs, created outside the broadcast so they are not deployed.
        (, Config_MinterMarket[] memory markets) = pegNamed(_peg());
        AnchorUpgradeInput memory input = readAnchorUpgrade(_peg(), markets);

        vm.startBroadcast();
        upgradeAnchorToV4(input, "mainnet");
        vm.stopBroadcast();
    }
}
