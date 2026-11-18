// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {StabilityPoolManager_v3} from "@harbor/minter/StabilityPoolManager_v3.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";

/// @notice Harbor StabilityPoolManager deployment logic (including SPMFeeReceiver).
/// @dev SPM coordinates the two stability pools per market.
/// @dev SPM grants: HARVESTER_ROLE on Minter (obtained via Minter deployment).
/// @dev SPM needs: REBALANCER_ROLE, REWARD_DEPOSITOR_ROLE on both stability pools.
abstract contract StabilityPoolManager is HarborDeployer {
    // ========== STABILITY POOL MANAGER DEPLOYMENT ==========

    /// @notice Deploy StabilityPoolManager_v3 impl only, record in state.
    /// @dev Receives the resolved key and the market's resolved addresses only, and takes each by name.
    function deployStabilityPoolManagerImplementation(
        DeploymentTypes.State memory stateData,
        string memory key,
        MarketAddresses memory addresses
    ) internal virtual returns (address impl) {
        impl = address(
            new StabilityPoolManager_v3(
                addresses.minter,
                addresses.wrappedCollateral,
                addresses.pegged,
                addresses.leveraged,
                addresses.collateralPool,
                addresses.leveragedPool
            )
        );
        _reportImplementation(impl);

        _recordImplementation(
            stateData,
            key,
            "@harbor/minter/StabilityPoolManager_v3.sol",
            "StabilityPoolManager_v3",
            impl
        );
    }

    /// @notice Deploy a fully configured StabilityPoolManager: impl+proxy, recorded in state, with its
    ///         operating parameters already set.
    /// @dev Takes the market config, not the contract's constructor arguments — this function is the only
    ///      place that splits those values across constructor, `initialize` calldata and setters.
    ///      The terms stay setters on the contract deliberately: they are tuned on live markets by
    ///      multisig batch (`writeStabilityPoolManagerTerms`, which
    ///      `script/UpdateHarvestAndRebalanceConfig_AllMarkets.s.sol` queues for every market). Each action's bounty
    ///      ratio, bounty ceiling and cut ratio are set by one call, which is the only way to set any of them - see
    ///      `updateHarvestConfig` and `updateRebalanceConfig`.
    function deployStabilityPoolManager(
        DeploymentTypes.State memory stateData,
        Config_MinterMarket marketConfig
    ) internal returns (address proxy) {
        string memory key = stabilityPoolManagerKey(marketConfig);
        _reportContract(key);

        address impl = deployStabilityPoolManagerImplementation(stateData, key, marketAddresses(marketConfig));

        bytes memory initData = abi.encodeCall(StabilityPoolManager_v3.initialize, (deployerOwner(), owner()));

        proxy = _deployProxyAndRecord(stateData, key, impl, initData);

        writeStabilityPoolManagerSettings(marketConfig, Write.Now);
    }

    /// @notice Write the settings of `marketConfig`'s manager, as `mode` says: its rebalance threshold, its rebalance
    ///         and harvest terms, and its fee receiver. A deploy writes them now, after the proxy; an upgrade queues
    ///         them.
    function writeStabilityPoolManagerSettings(Config_MinterMarket marketConfig, Write mode) internal {
        IHarborConfig cfg = IHarborConfig(address(marketConfig));
        string memory key = stabilityPoolManagerKey(marketConfig);
        _write(
            mode,
            key,
            abi.encodeCall(IStabilityPoolManager_v2.updateRebalanceThreshold, (cfg.rebalanceThreshold())),
            string.concat(
                "set the rebalance threshold to ",
                _scaled(cfg.rebalanceThreshold()),
                ", as the market config gives it"
            )
        );
        writeStabilityPoolManagerTerms(marketConfig, mode);
        _write(
            mode,
            key,
            abi.encodeCall(IStabilityPoolManager_v2.updateFeeReceiver, (treasury())),
            "pay its fees to the treasury"
        );
    }

    /// @notice Write the harvest and rebalance terms of `marketConfig`'s manager, as `mode` says: each action's bounty
    ///         ratio, bounty ceiling and cut ratio, in the one call per action that sets them. Queued, they retune a
    ///         live manager, which must run StabilityPoolManager_v2 or StabilityPoolManager_v3 when the calls execute.
    function writeStabilityPoolManagerTerms(Config_MinterMarket marketConfig, Write mode) internal {
        IHarborConfig cfg = IHarborConfig(address(marketConfig));
        string memory key = stabilityPoolManagerKey(marketConfig);
        _write(
            mode,
            key,
            abi.encodeCall(
                IStabilityPoolManager_v2.updateRebalanceConfig,
                (cfg.rebalanceBountyRatio(), cfg.rebalanceBountyCeiling(), cfg.rebalanceCutRatio())
            ),
            string.concat(
                "set the rebalance's bounty ratio to ",
                _scaled(cfg.rebalanceBountyRatio()),
                ", its bounty ceiling to ",
                _scaled(cfg.rebalanceBountyCeiling()),
                " wrapped collateral and its cut ratio to ",
                _scaled(cfg.rebalanceCutRatio()),
                ", as the market config gives them"
            )
        );
        _write(
            mode,
            key,
            abi.encodeCall(
                IStabilityPoolManager_v2.updateHarvestConfig,
                (cfg.harvestBountyRatio(), cfg.harvestBountyCeiling(), cfg.harvestCutRatio())
            ),
            string.concat(
                "set the harvest's bounty ratio to ",
                _scaled(cfg.harvestBountyRatio()),
                ", its bounty ceiling to ",
                _scaled(cfg.harvestBountyCeiling()),
                " wrapped collateral and its cut ratio to ",
                _scaled(cfg.harvestCutRatio()),
                ", as the market config gives them"
            )
        );
    }
}
