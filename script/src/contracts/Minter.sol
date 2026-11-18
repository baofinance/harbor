// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {Minter_v4} from "@harbor/minter/Minter_v4.sol";
import {ReservePool_v2} from "@harbor/minter/ReservePool_v2.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";

/// @notice Harbor Minter_v4 deployment logic (including ReservePool and FeeReceiver).
/// @dev File Organization Pattern (see deployment2-design.md Section 3.3.2):
/// @dev - This file: contract-specific deployment for Minter, ReservePool, MinterFeeReceiver
/// @dev - Uses DeploymentOwnership pattern: register deployed contracts, transfer at end
///
/// @dev Minter Ecosystem Dependencies:
/// @dev - Minter needs: wrappedCollateral, peggedToken, leveragedToken, priceOracle, reservePool, feeReceiver
/// @dev - Minter grants: HARVESTER_ROLE to StabilityPoolManager, ZERO_FEE_ROLE to Genesis
/// @dev - ReservePool grants: REQUESTER_ROLE to Minter
///
/// @dev Each deploy function here deploys AND configures its contract — the roles it grants and the
///      values it sets are part of standing that contract up, not a later step a caller must remember.
///      Every grantee is a PREDICTED CREATE3 address, and granting to an address with no code is valid,
///      so neither function needs anything above it to exist yet.
abstract contract Minter is HarborDeployer {
    // ========== MINTER DEPLOYMENT ==========

    /// @dev Receives the resolved key and the market's resolved addresses only — never a config object — so a test
    ///      override can substitute an implementation without reproducing any address resolution. It takes the
    ///      tokens from `addresses` by name, as every implementation of the market does.
    function deployMinterImplementation(
        DeploymentTypes.State memory stateData,
        string memory key,
        MarketAddresses memory addresses
    ) internal virtual returns (address impl) {
        _reportContract(key);

        impl = address(new Minter_v4(addresses.wrappedCollateral, addresses.pegged, addresses.leveraged));
        _reportImplementation(impl);

        _recordImplementation(stateData, key, "@harbor/minter/Minter_v4.sol", "Minter_v4", impl);
    }

    /// @notice Deploy a fully wired Minter: impl+proxy, recorded in state and registered for ownership
    ///         transfer, with every dependency and its incentive config already set.
    /// @dev Takes the market config, not the Minter's constructor arguments. This function is the ONLY
    ///      place that decides how each value reaches the contract — constructor argument, `initialize`
    ///      calldata, or post-deploy setter. Moving a value between those three changes this body and
    ///      nothing else; callers pass the same config either way.
    function deployMinter(
        DeploymentTypes.State memory stateData,
        Config_MinterMarket marketConfig
    ) internal returns (address proxy) {
        string memory key = minterKey(marketConfig);
        MarketAddresses memory addresses = marketAddresses(marketConfig);

        address impl = deployMinterImplementation(stateData, key, addresses);

        bytes memory initData = abi.encodeCall(Minter_v4.initialize, (deployerOwner(), owner()));

        proxy = _deployProxyAndRecord(stateData, key, impl, initData);

        writeMinterSettings(marketConfig, impl, Write.Now);
    }

    /// @notice Write the settings of `marketConfig`'s minter, as `mode` says: its incentive config, reserve pool, fee
    ///         receiver and oracle, then the roles of its manager and its genesis, read from `implementation`. A deploy
    ///         writes them now, after the proxy; an upgrade queues them.
    function writeMinterSettings(Config_MinterMarket marketConfig, address implementation, Write mode) internal {
        IHarborConfig cfg = IHarborConfig(address(marketConfig));
        string memory key = minterKey(marketConfig);
        _write(
            mode,
            key,
            abi.encodeCall(IMinter.updateConfig, (cfg.minterConfig())),
            "load the market config's incentive config"
        );
        _write(
            mode,
            key,
            abi.encodeCall(IMinter.updateReservePool, (reservePoolAddress(marketConfig))),
            "read the reserve pool the deploy predicts"
        );
        _write(mode, key, abi.encodeCall(IMinter.updateFeeReceiver, (treasury())), "pay its fees to the treasury");
        _write(
            mode,
            key,
            abi.encodeCall(IMinter.updatePriceOracle, (marketAddresses(marketConfig).oracle)),
            "read the price from the oracle proxy the deploy predicts"
        );
        // The manager harvests and mints fee-free; genesis only mints fee-free. Neither need be deployed: both are
        // predicted addresses, which is what lets a minter deploy on its own.
        _writeRoleGrant(
            mode,
            key,
            stabilityPoolManagerAddress(marketConfig),
            "stabilityPoolManager",
            IMinter(implementation).HARVESTER_ROLE() | IMinter(implementation).ZERO_FEE_ROLE(),
            "HARVESTER | ZERO_FEE"
        );
        _writeRoleGrant(
            mode,
            key,
            genesisAddress(marketConfig),
            "genesis",
            IMinter(implementation).ZERO_FEE_ROLE(),
            "ZERO_FEE"
        );
    }

    // ========== RESERVE POOL DEPLOYMENT ==========

    /// @notice Deploy ReservePool_v2 impl only, record in state.
    function deployReservePoolImplementation(
        DeploymentTypes.State memory stateData,
        string memory key
    ) internal virtual returns (address impl) {
        impl = address(new ReservePool_v2());
        _reportImplementation(impl);

        _recordImplementation(stateData, key, "@harbor/minter/ReservePool_v2.sol", "ReservePool_v2", impl);
    }

    /// @notice Deploy ReservePool impl+proxy, record both in state, register for ownership transfer.
    function deployReservePool(
        DeploymentTypes.State memory stateData,
        Config_MinterMarket marketConfig
    ) internal returns (address proxy) {
        string memory key = reservePoolKey(marketConfig);
        _reportContract(key);

        address impl = deployReservePoolImplementation(stateData, key);

        bytes memory initData = abi.encodeCall(ReservePool_v2.initialize, (deployerOwner(), owner()));

        proxy = _deployProxyAndRecord(stateData, key, impl, initData);

        writeReservePoolSettings(marketConfig, impl, Write.Now);
    }

    /// @notice Write the settings of `marketConfig`'s reserve pool, as `mode` says: the minter's role, read from
    ///         `implementation`. A deploy writes them now, after the proxy; an upgrade queues them.
    function writeReservePoolSettings(Config_MinterMarket marketConfig, address implementation, Write mode) internal {
        // REQUESTER lets the minter draw on the pool. The minter need not exist yet — this is its
        // predicted address, so a reserve pool can be deployed before, or without, the minter it serves.
        _writeRoleGrant(
            mode,
            reservePoolKey(marketConfig),
            minterAddress(marketConfig),
            "minter",
            ReservePool_v2(implementation).REQUESTER_ROLE(),
            "REQUESTER"
        );
    }
}
