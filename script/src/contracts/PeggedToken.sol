// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";
import {PeggedToken_v1} from "@harbor/minter/PeggedToken_v1.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {ConfigPeg} from "@harbor-script/config/pegs/ConfigPeg.sol";
import {Config_MinterMarket, MinterMarketConfigLib} from "@harbor-script/config/ConfigBase.sol";
import {LibString} from "@solady/utils/LibString.sol";

/// @notice Harbor pegged token deployment logic.
/// @dev Pegged tokens are one per peg (ETH, BTC, GOLD, EUR), shared by all markets with that peg.
/// @dev If a pegged token already exists, logs the manual addMarket transactions required.
abstract contract PeggedToken is HarborDeployer {
    using LibString for string;

    // ========== PEGGED TOKEN DEPLOYMENT ==========

    /// @notice Deploy PeggedToken_v1 impl only, record in state.
    function deployPeggedTokenImplementation(
        DeploymentTypes.State memory stateData,
        string memory key
    ) internal virtual returns (address impl) {
        impl = address(new PeggedToken_v1());
        _reportImplementation(impl);

        _recordImplementation(stateData, key, "@harbor/minter/PeggedToken_v1.sol", "PeggedToken_v1", impl);
    }

    /// @notice Deploy a pegged token and add every market using this peg to its list, by its predicted minter address.
    /// @dev If the pegged token already exists at the predicted address, logs manual TX requirements.
    function deployPeggedTokenWithMarkets(
        DeploymentTypes.State memory stateData,
        ConfigPeg pegConfig,
        Config_MinterMarket[] memory marketConfigs
    ) internal returns (address peggedToken) {
        string memory pegKey = pegConfig.key();
        string memory tokenKey = peggedTokenKey(pegKey);

        _reportContract(tokenKey);

        // Check if pegged token already exists at predicted address
        peggedToken = peggedTokenAddress(pegKey);
        bool alreadyDeployed = peggedToken.code.length > 0;

        if (alreadyDeployed) {
            _reportDetail("Already deployed at:", peggedToken);
        } else {
            _reportToken(pegConfig.name(), pegConfig.symbol());

            address impl = deployPeggedTokenImplementation(stateData, tokenKey);

            bytes memory initData = abi.encodeCall(
                PeggedToken_v1.initialize,
                (deployerOwner(), owner(), pegConfig.name(), pegConfig.symbol())
            );

            peggedToken = _deployProxyAndRecord(stateData, tokenKey, impl, initData);
        }

        // Add each market to the token's list
        for (uint256 i = 0; i < marketConfigs.length; i++) {
            Config_MinterMarket market = marketConfigs[i];
            string memory configPeg = MinterMarketConfigLib.peg(market);
            require(
                configPeg.eq(pegKey),
                string.concat("Market config peg '", configPeg, "' does not match pegged token '", pegKey, "'")
            );

            if (alreadyDeployed) {
                _reportManualMarketAdd(
                    tokenKey,
                    peggedToken,
                    minterAddress(market),
                    MinterMarketConfigLib.salt(market)
                );
            } else {
                writePeggedTokenMarket(market, Write.Now);
            }
        }
    }

    /// @notice List `marketConfig`'s market on its peg's token, by its predicted minter address, as `mode` says. A
    ///         deploy lists each market now, after the token's proxy; an upgrade queues the listing.
    function writePeggedTokenMarket(Config_MinterMarket marketConfig, Write mode) internal {
        _write(
            mode,
            peggedTokenKey(MinterMarketConfigLib.peg(marketConfig)),
            abi.encodeCall(IPeggedToken_v1.addMarket, (minterAddress(marketConfig))),
            string.concat("list the market ", MinterMarketConfigLib.salt(marketConfig))
        );
    }
}
