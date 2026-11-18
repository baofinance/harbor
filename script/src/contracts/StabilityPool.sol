// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {LibString} from "@solady/utils/LibString.sol";

import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";

import {StabilityPool_v3} from "@harbor/minter/StabilityPool_v3.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {ConfigTokenNames} from "@harbor-script/config/ConfigTokenNames.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

/// @notice Harbor StabilityPool deployment logic.
/// @dev Each market has TWO stability pools: Collateral (wrapped collateral) and Leveraged (leveraged token).
/// @dev Both pools grant: REBALANCER_ROLE, REWARD_DEPOSITOR_ROLE to StabilityPoolManager.
///
/// @dev `deployStabilityPool` deploys AND configures: it sets the pool's fee and fee receiver, registers its reward
///      tokens and grants the manager's roles, because those are part of standing a pool up rather than a later step a
///      caller must remember. It needs nothing else deployed: the minter, the pegged token and the manager are
///      predicted addresses, and the pool's constructor calls none of them.
abstract contract StabilityPool is HarborDeployer {
    // ========== STABILITY POOL DEPLOYMENT ==========

    /// @notice Deploy StabilityPool impl only, record in state.
    /// @dev Uniform with every other implementation function: `(stateData, key, …)` first, then what this
    ///      constructor needs. Reading non-address values off the config is fine here — the invariant this
    ///      layer keeps is that no ADDRESS resolution happens in it, so a test override never has to
    ///      reproduce address prediction. The addresses arrive already resolved, and are taken by name.
    function deployStabilityPoolImplementation(
        DeploymentTypes.State memory stateData,
        string memory key,
        StabilityPoolType poolType,
        Config_MinterMarket marketConfig,
        MarketAddresses memory addresses
    ) internal virtual returns (address impl) {
        ConfigTokenNames names = ConfigTokenNames(address(marketConfig));
        bool isCollateral = poolType == StabilityPoolType.Collateral;
        string memory tokenName = isCollateral
            ? names.stabilityPoolCollateralName()
            : names.stabilityPoolLeveragedName();
        string memory tokenSymbol = isCollateral
            ? names.stabilityPoolCollateralSymbol()
            : names.stabilityPoolLeveragedSymbol();

        IHarborConfig cfg = IHarborConfig(address(marketConfig));

        impl = address(
            new StabilityPool_v3(
                addresses.minter,
                addresses.pegged,
                cfg.stabilityPoolWithdrawalDelay(),
                cfg.stabilityPoolWithdrawalPeriod(),
                cfg.aboutADollarInPegged(),
                tokenName,
                tokenSymbol
            )
        );
        _reportImplementation(impl);
        _reportToken(tokenName, tokenSymbol);

        _recordImplementation(stateData, key, "@harbor/minter/StabilityPool_v3.sol", "StabilityPool_v3", impl);
    }

    /// @notice Deploy one of a market's two stability pools: impl+proxy, its reward tokens, its roles.
    /// @param poolType Which of the market's two stability pools.
    function deployStabilityPool(
        StabilityPoolType poolType,
        DeploymentTypes.State memory stateData,
        Config_MinterMarket marketConfig
    ) internal returns (address proxy) {
        string memory spKey = stabilityPoolKey(marketConfig, poolType);
        _reportContract(spKey);

        MarketAddresses memory addresses = marketAddresses(marketConfig);

        address impl = deployStabilityPoolImplementation(stateData, spKey, poolType, marketConfig, addresses);

        bytes memory initData = abi.encodeCall(StabilityPool_v3.initialize, (deployerOwner(), owner()));

        proxy = _deployProxyAndRecord(stateData, spKey, impl, initData);

        writeStabilityPoolSettings(poolType, marketConfig, impl, new address[](0), Write.Now);
    }

    /// @notice Write the settings of `marketConfig`'s `poolType` pool, as `mode` says: its fee receiver and
    ///         early-withdrawal fee, each reward token of its type not among `registered`, then the manager's roles,
    ///         read from `implementation`. A deploy writes them now, after the proxy, with nothing registered; an
    ///         upgrade queues them with what the live pool has registered, as a pool refuses a token registered twice.
    function writeStabilityPoolSettings(
        StabilityPoolType poolType,
        Config_MinterMarket marketConfig,
        address implementation,
        address[] memory registered,
        Write mode
    ) internal {
        IHarborConfig cfg = IHarborConfig(address(marketConfig));
        string memory key = stabilityPoolKey(marketConfig, poolType);
        MarketAddresses memory addresses = marketAddresses(marketConfig);

        // The receiver first: with a fee set and no receiver, every withdrawal that pays the fee reverts.
        _write(
            mode,
            key,
            abi.encodeCall(IStabilityPool_v3.updateFeeReceiver, (treasury())),
            "pay its early-withdrawal fees to the treasury"
        );
        _write(
            mode,
            key,
            abi.encodeCall(
                IStabilityPool_v3.updateEarlyWithdrawalFeeRatio,
                (cfg.stabilityPoolEarlyWithdrawalFeeRatio())
            ),
            string.concat(
                "set its early-withdrawal fee to ",
                _scaled(cfg.stabilityPoolEarlyWithdrawalFeeRatio()),
                ", as the market config gives it"
            )
        );

        // A pool's type lives in the reward tokens it distributes, which are the tokens a rebalance may pay it
        // in. Both pools earn harvest rewards in wrapped collateral, and either may be paid collateral by a
        // rebalance where the market sells no leverage; the leveraged pool is additionally paid the leveraged
        // token where it does.
        _writeRewardTokenRegistration(mode, key, addresses.wrappedCollateral, registered);
        if (poolType == StabilityPoolType.Leveraged) {
            _writeRewardTokenRegistration(mode, key, addresses.leveraged, registered);
        }

        // The manager rebalances into the pool and deposits its rewards. It need not be deployed - this is its
        // predicted address - and the roles are read from the pool's implementation.
        _writeRoleGrant(
            mode,
            key,
            addresses.manager,
            "stabilityPoolManager",
            IStabilityPool_v3(implementation).REBALANCER_ROLE() |
                IMultipleRewardDistributor(implementation).REWARD_DEPOSITOR_ROLE(),
            "REBALANCER | REWARD_DEPOSITOR"
        );
    }

    /// @dev Register `token` as a reward token of the pool keyed `key`, as `mode` says, unless `registered` holds it.
    function _writeRewardTokenRegistration(
        Write mode,
        string memory key,
        address token,
        address[] memory registered
    ) private {
        for (uint256 i = 0; i < registered.length; ++i) {
            if (registered[i] == token) {
                return;
            }
        }
        _write(
            mode,
            key,
            abi.encodeCall(IMultipleRewardDistributor.registerRewardToken, (token)),
            string.concat("register the reward token ", LibString.toHexString(token))
        );
    }
}
