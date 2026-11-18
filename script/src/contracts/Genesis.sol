// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {Genesis_v2} from "@harbor/minter/Genesis_v2.sol";

/// @notice Harbor Genesis_v2 deployment logic.
/// @dev File Organization Pattern (see deployment2-design.md Section 3.3.2):
/// @dev - This file: contract-specific deployment for Genesis
/// @dev - Uses DeploymentOwnership pattern: register deployed contracts, transfer at end
///
/// @dev Genesis Ecosystem:
/// @dev - Genesis is a special contract for initial token minting during launch
/// @dev - Genesis needs: ZERO_FEE_ROLE on Minter (obtained via Minter deployment)
abstract contract Genesis is HarborDeployer {
    // ========== GENESIS DEPLOYMENT ==========

    /// @notice Deploy Genesis_v2 impl only, record in state.
    /// @dev Receives the market's resolved addresses only, and takes its minter and tokens from them by name, as the
    ///      minter's implementation does: built from predicted addresses, it reads nothing from the market.
    function deployGenesisImplementation(
        DeploymentTypes.State memory stateData,
        string memory key,
        MarketAddresses memory addresses
    ) internal virtual returns (address impl) {
        impl = address(
            new Genesis_v2(addresses.minter, addresses.wrappedCollateral, addresses.pegged, addresses.leveraged)
        );
        _reportImplementation(impl);

        _recordImplementation(stateData, key, "@harbor/minter/Genesis_v2.sol", "Genesis_v2", impl);
    }

    /// @notice Deploy Genesis impl+proxy, record both in state, register for ownership transfer.
    function deployGenesis(
        DeploymentTypes.State memory stateData,
        Config_MinterMarket marketConfig
    ) internal returns (address proxy) {
        string memory key = genesisKey(marketConfig);
        _reportContract(key);

        address impl = deployGenesisImplementation(stateData, key, marketAddresses(marketConfig));

        bytes memory initData = abi.encodeCall(Genesis_v2.initialize, (deployerOwner(), owner()));

        proxy = _deployProxyAndRecord(stateData, key, impl, initData);
    }
}
