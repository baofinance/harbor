// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Script} from "forge-std/Script.sol";

import {Config_MinterMarket, MinterMarketConfigLib} from "@harbor-script/config/ConfigBase.sol";
import {marketsToUpgrade} from "@harbor-script/src/AllMintersConfig.sol";
import {CompensateRebalanceDilution} from "@harbor-script/src/CompensateRebalanceDilution.sol";

/// @dev The holder capture the live markets are upgraded from, made by `script/holders/capture-holders` to block
///      26,248,723 (its manifest's `to-block`), the last before the pause that froze every minter and pool.
string constant FROZEN_MARKETS_CAPTURE = "script/UpgradeStabilityPool_v2_v3/holders-26248723/";

/// @dev The compensation files the incident's report wrote for the two markets the rebalance dilution exploits of
///      2026-10-16 hit, and where the upgrade writes the payout it queued from them.
string constant BTC_STETH_COMPENSATION = "doc/incidents/2026-10-16-rebalance-dilution/BTC-stETH-compensation.json";
string constant EUR_STETH_COMPENSATION = "doc/incidents/2026-10-16-rebalance-dilution/EUR-stETH-compensation.json";
string constant PAYOUT_REPORT = "doc/incidents/2026-10-16-rebalance-dilution/phase1.md";

/// @notice Upgrade the markets `script/upgrade` names to Minter_v3, StabilityPool_v3 and StabilityPoolManager_v2, one Safe
///         batch per market, by the two steps of `UpgradeMarketToV3` the tests run: read each market where it must be read
///         - a market a pause froze at the last block before the pause, in `FROZEN_MARKETS_CAPTURE`, any other at the
///         chain's head - then deploy the new implementations and save the batches at the chain's head. The two exploited
///         markets' batches carry their compensation (`CompensateRebalanceDilution`), read from the incident's files.
/// @dev Rehearse on anvil, executing each batch as the multisig would, then run on mainnet:
///        script/upgrade --network mainnet --salt harbor_v1 --peg <peg> --collateral <name or *> --local
///        script/upgrade --network mainnet --salt harbor_v1 --peg <peg> --collateral <name or *> --account <name>
///      The rehearsal's runner and its checks are kept, no longer run, under `deprecated/script/verify/v3-upgrade/`.
contract Upgrade_MarketsToV3_mainnet is Script, CompensateRebalanceDilution {
    function build() internal override {
        // The config objects are script-side inputs, created outside the broadcast so they are not deployed.
        Config_MinterMarket[] memory markets = marketsToUpgrade();
        string memory named = MinterMarketConfigLib.salt(markets[0]);
        for (uint256 i = 1; i < markets.length; ++i) {
            named = string.concat(named, ", ", MinterMarketConfigLib.salt(markets[i]));
        }
        _reportSection(string.concat("Upgrading ", named));

        string[] memory files = new string[](2);
        files[0] = BTC_STETH_COMPENSATION;
        files[1] = EUR_STETH_COMPENSATION;
        (
            MarketUpgradeInput[] memory inputs,
            MarketCompensation[] memory compensated,
            Payout memory payout
        ) = readUpgradeInputsAndCompensation(markets, FROZEN_MARKETS_CAPTURE, "mainnet", files);

        vm.startBroadcast();
        upgradeMarketsToV3(inputs, "mainnet");
        vm.stopBroadcast();

        if (compensated.length > 0) {
            writePayoutReport(PAYOUT_REPORT, compensated, payout);
        }
    }
}
