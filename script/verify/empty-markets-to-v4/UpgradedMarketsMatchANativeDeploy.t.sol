// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {console} from "forge-std/Test.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {ConfigPeg} from "@harbor-script/config/pegs/ConfigPeg.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {MarketSettings} from "@harbor-script/verify/v3-upgrade/MarketSettings.sol";
import {OracleSaltDeployRun} from "@harbor-test/HarborDeployRun.sol";

import {EmptyAnchorsUpgradeSetUp} from "@harbor-script/verify/empty-markets-to-v4/EmptyAnchorsUpgradeSetUp.sol";
import {MarketSettingsV4} from "@harbor-script/verify/empty-markets-to-v4/MarketSettingsV4.sol";

/// @title UpgradedMarketsMatchANativeDeploy
/// @notice Each of the ten markets not live, upgraded to release 1.4 (`EmptyAnchorsUpgradeSetUp`), holds the settings a
///         native 1.4 deploy of the same markets holds: those of its anchor token, its minter with its reserve pool and
///         tokens, both its pools, its manager and its genesis - config, owners, roles, the addresses each names, limits,
///         windows, reward tokens and listings. A market that passes behaves as a native market would.
/// @dev The production deploy deploys each anchor's markets beside the upgraded ones, under a salt of its own, wired to
///      the live oracles and owned and paid as production's. `MarketSettingsV4` (the minter, anchor token and genesis)
///      and `MarketSettings` (the pools and the manager) read both alike, and each address the native deploy placed is
///      read as the upgraded market's at the same deploy key. Every difference is logged before the test fails.
contract UpgradedMarketsMatchANativeDeploy is EmptyAnchorsUpgradeSetUp {
    /// @dev The salt prefix the native deploy runs under, beside the live one.
    string private constant NATIVE_SALT_PREFIX = "native_v4";

    /// @dev The two deployments compared and what compares them: every contract each placed, by deploy key - an address
    ///      in `nativeAddresses` is read as the one at the same index of `upgradedAddresses`.
    struct Comparison {
        HarborDeployer upgraded;
        HarborDeployer native;
        MarketSettings settings;
        MarketSettingsV4 settingsV4;
        address[] nativeAddresses;
        address[] upgradedAddresses;
    }

    /// @dev `peg`'s markets, upgraded, and a native deploy of the same, every setting compared.
    function _assertMatchesANativeDeploy(string memory pegName) internal {
        Comparison memory c;
        Config_MinterMarket[] memory markets = _upgraded(pegName);
        {
            (ConfigPeg peg, Config_MinterMarket[] memory marketsOfThePeg) = pegNamed(pegName);
            OracleSaltDeployRun native = new OracleSaltDeployRun(
                upgrade.owner(),
                upgrade.treasury(),
                NATIVE_SALT_PREFIX,
                "harbor_v1"
            );
            native.ensureFactory();
            native.deploy(peg, marketsOfThePeg, true, marketsOfThePeg);
            c.upgraded = upgrade;
            c.native = native;
        }
        c.settings = new MarketSettings();
        c.settingsV4 = new MarketSettingsV4();

        // Every contract each deployment placed, by deploy key: the peg's anchor token, then each market's seven.
        c.nativeAddresses = new address[](1 + 7 * markets.length);
        c.upgradedAddresses = new address[](c.nativeAddresses.length);
        c.nativeAddresses[0] = c.native.peggedTokenAddress(markets[0]);
        c.upgradedAddresses[0] = c.upgraded.peggedTokenAddress(markets[0]);
        for (uint256 i = 0; i < markets.length; ++i) {
            address[7] memory nativeMarket = _placedByTheDeploy(c.native, markets[i]);
            address[7] memory upgradedMarket = _placedByTheDeploy(c.upgraded, markets[i]);
            for (uint256 k = 0; k < 7; ++k) {
                c.nativeAddresses[1 + 7 * i + k] = nativeMarket[k];
                c.upgradedAddresses[1 + 7 * i + k] = upgradedMarket[k];
            }
        }

        string memory anchorKey = c.upgraded.peggedTokenKey(markets[0]);
        uint256 differences = _differences(
            c,
            anchorKey,
            c.settingsV4.serializeAnchorToken(string.concat("upgraded ", anchorKey), c.upgraded, markets[0]),
            c.settingsV4.serializeAnchorToken(string.concat("native ", anchorKey), c.native, markets[0])
        );
        for (uint256 i = 0; i < markets.length; ++i) {
            differences += _marketDifferences(c, markets[i]);
        }
        assertEq(differences, 0, "the settings logged above differ from a native deploy's");
    }

    /// @dev How many settings of `market`'s contracts differ between the two deployments, each logged.
    function _marketDifferences(Comparison memory c, Config_MinterMarket market) internal returns (uint256 count) {
        string memory key = c.upgraded.minterKey(market);
        count += _differences(
            c,
            key,
            c.settingsV4.serializeMinter(string.concat("upgraded ", key), c.upgraded, market),
            c.settingsV4.serializeMinter(string.concat("native ", key), c.native, market)
        );
        for (uint256 p = 0; p < 2; ++p) {
            HarborDeployer.StabilityPoolType poolType = HarborDeployer.StabilityPoolType(p);
            key = c.upgraded.stabilityPoolKey(market, poolType);
            c.settings.serializePool(string.concat("upgraded ", key), c.upgraded, market, poolType);
            c.settings.serializePool(string.concat("native ", key), c.native, market, poolType);
            count += _differences(
                c,
                key,
                c.settings.serializePoolV3(string.concat("upgraded ", key), c.upgraded, market, poolType),
                c.settings.serializePoolV3(string.concat("native ", key), c.native, market, poolType)
            );
        }
        key = c.upgraded.stabilityPoolManagerKey(market);
        c.settings.serializeManager(string.concat("upgraded ", key), c.upgraded, market);
        c.settings.serializeManager(string.concat("native ", key), c.native, market);
        count += _differences(
            c,
            key,
            c.settings.serializeManagerV2(string.concat("upgraded ", key), c.upgraded, market),
            c.settings.serializeManagerV2(string.concat("native ", key), c.native, market)
        );
        key = c.upgraded.genesisKey(market);
        count += _differences(
            c,
            key,
            c.settingsV4.serializeGenesis(string.concat("upgraded ", key), c.upgraded, market),
            c.settingsV4.serializeGenesis(string.concat("native ", key), c.native, market)
        );
    }

    /// @dev The seven contracts `deployment` places for `market`, in a fixed order: its minter, reserve pool, genesis,
    ///      collateral pool, leveraged pool, manager and leveraged token.
    function _placedByTheDeploy(
        HarborDeployer deployment,
        Config_MinterMarket market
    ) private returns (address[7] memory placed) {
        placed[0] = deployment.minterAddress(market);
        placed[1] = deployment.reservePoolAddress(market);
        placed[2] = deployment.genesisAddress(market);
        placed[3] = deployment.stabilityPoolAddress(market, HarborDeployer.StabilityPoolType.Collateral);
        placed[4] = deployment.stabilityPoolAddress(market, HarborDeployer.StabilityPoolType.Leveraged);
        placed[5] = deployment.stabilityPoolManagerAddress(market);
        placed[6] = deployment.leveragedTokenAddress(market);
    }

    /// @dev How many settings of the contract `label` differ between the upgraded market's record, `upgradedJson`, and
    ///      the native one's, `nativeJson`, each logged: a setting only one record holds, or a value that differs once
    ///      an address the native deploy placed is read as the upgraded market's at the same deploy key.
    function _differences(
        Comparison memory c,
        string memory label,
        string memory upgradedJson,
        string memory nativeJson
    ) private view returns (uint256 count) {
        string[] memory keys = vm.parseJsonKeys(upgradedJson, "$");
        for (uint256 k = 0; k < keys.length; ++k) {
            string memory path = string.concat(".", keys[k]);
            string memory upgradedValue = vm.parseJsonString(upgradedJson, path);
            if (!vm.keyExistsJson(nativeJson, path)) {
                console.log(string.concat(label, " ", keys[k], ": upgraded ", upgradedValue, ", native has none"));
                ++count;
            } else {
                string memory nativeValue = vm.parseJsonString(nativeJson, path);
                for (uint256 a = 0; a < c.nativeAddresses.length; ++a) {
                    if (keccak256(bytes(nativeValue)) == keccak256(bytes(vm.toString(c.nativeAddresses[a])))) {
                        nativeValue = vm.toString(c.upgradedAddresses[a]);
                        break;
                    }
                }
                if (keccak256(bytes(upgradedValue)) != keccak256(bytes(nativeValue))) {
                    console.log(
                        string.concat(label, " ", keys[k], ": upgraded ", upgradedValue, ", native ", nativeValue)
                    );
                    ++count;
                }
            }
        }
        string[] memory nativeKeys = vm.parseJsonKeys(nativeJson, "$");
        for (uint256 k = 0; k < nativeKeys.length; ++k) {
            string memory path = string.concat(".", nativeKeys[k]);
            if (!vm.keyExistsJson(upgradedJson, path)) {
                console.log(
                    string.concat(
                        label,
                        " ",
                        nativeKeys[k],
                        ": native ",
                        vm.parseJsonString(nativeJson, path),
                        ", upgraded has none"
                    )
                );
                ++count;
            }
        }
    }

    // GOLD's markets, emptied then upgraded, hold a native 1.4 deploy's settings.
    function test_gold_holdsANativeDeploysSettings() public {
        _assertMatchesANativeDeploy("GOLD");
    }

    // SILVER's markets, emptied then upgraded, hold a native 1.4 deploy's settings.
    function test_silver_holdsANativeDeploysSettings() public {
        _assertMatchesANativeDeploy("SILVER");
    }

    // MCAP's markets, upgraded, hold a native 1.4 deploy's settings.
    function test_mcap_holdsANativeDeploysSettings() public {
        _assertMatchesANativeDeploy("MCAP");
    }

    // USD's markets, upgraded, hold a native 1.4 deploy's settings.
    function test_usd_holdsANativeDeploysSettings() public {
        _assertMatchesANativeDeploy("USD");
    }
}
