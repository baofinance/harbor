// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {ConfigChain_mainnet} from "@harbor-script/config/chains/ConfigChain_mainnet.sol";
import {ConfigPeg_EUR} from "@harbor-script/config/pegs/ConfigPeg_EUR.sol";
import {ConfigCollateral_stETH_mainnet} from "@harbor-script/config/collaterals/ConfigCollateral_stETH_mainnet.sol";
import {ConfigPriceVolatility_130_may_26_noSubsidyBelowPeg} from "@harbor-script/config/volatility/ConfigPriceVolatility_130_may_26_noSubsidyBelowPeg.sol";
import {ConfigStabilityPool} from "@harbor-script/config/stabilitypool/ConfigStabilityPool.sol";
import {ConfigStabilityPoolManager} from "@harbor-script/config/stabilitypool/ConfigStabilityPoolManager.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {ConfigTokenNames} from "@harbor-script/config/ConfigTokenNames.sol";

/// @notice Market configuration for EUR::stETH.
contract ConfigMarket_EUR_stETH_mainnet is
    Config_MinterMarket,
    ConfigChain_mainnet,
    ConfigPeg_EUR,
    ConfigCollateral_stETH_mainnet,
    ConfigPriceVolatility_130_may_26_noSubsidyBelowPeg,
    ConfigStabilityPool,
    ConfigStabilityPoolManager,
    ConfigTokenNames
{}
