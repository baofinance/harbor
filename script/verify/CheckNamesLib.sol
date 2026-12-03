// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {WellKnownAddress} from "@bao-script/deployment/FactoryDeployer.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {ConfigChain_mainnet} from "@harbor-script/config/chains/ConfigChain_mainnet.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";

/// @title CheckNamesLib
/// @notice The names a check of an anchor's markets on mainnet proposes for the addresses it reads that no state file
///         names, for the reviewer's approved file.
library CheckNamesLib {
    /// @dev `deployer`'s well-known addresses (the multisig, BaoFactory), mainnet's (the collateral tokens) as the
    ///      first of `markets`' configs gives them, and each market's price oracle by its key in
    ///      harbor-price-aggregators' deployment.
    function named(
        HarborDeployer deployer,
        Config_MinterMarket[] memory markets
    ) internal returns (WellKnownAddress[] memory names) {
        WellKnownAddress[] memory own = deployer.getWellKnownAddresses();
        WellKnownAddress[] memory chain = ConfigChain_mainnet(address(markets[0])).getWellKnownAddresses();
        names = new WellKnownAddress[](own.length + chain.length + markets.length);
        uint256 count;
        for (uint256 i = 0; i < own.length; ++i) {
            names[count++] = own[i];
        }
        for (uint256 i = 0; i < chain.length; ++i) {
            names[count++] = chain[i];
        }
        for (uint256 i = 0; i < markets.length; ++i) {
            names[count++] = WellKnownAddress({
                addr: deployer.wrappedPriceOracleAddress(markets[i]),
                label: deployer.wrappedPriceOracleKey(markets[i])
            });
        }
    }
}
