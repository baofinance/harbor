// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {ConfigMarket_GOLD_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_GOLD_fxUSD_mainnet.sol";
import {ConfigMarket_GOLD_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_GOLD_stETH_mainnet.sol";
import {ConfigMarket_SILVER_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_SILVER_fxUSD_mainnet.sol";
import {ConfigMarket_SILVER_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_SILVER_stETH_mainnet.sol";

/// @dev The one depositor of GOLD's and SILVER's genesis contracts with an allocation not claimed: in the GOLD::fxUSD,
///      GOLD::stETH and SILVER::stETH genesis contracts. Found from every deposit those contracts recorded (the
///      receiver of each `Deposit` event, from the receipts of the transactions moving collateral into them) and each
///      depositor's `claimable`, on 2026-11-18. The SILVER::fxUSD genesis holds only its claims' rounding.
address constant UNCLAIMED_GENESIS_DEPOSITOR = 0xAE7Dbb17bc40D53A6363409c6B1ED88d3cFdc31e;

/// @notice GOLD's two markets, and the depositors who have not claimed from each one's genesis.
function goldMarkets() returns (Config_MinterMarket[] memory markets, address[][] memory genesisDepositors) {
    markets = new Config_MinterMarket[](2);
    markets[0] = new ConfigMarket_GOLD_stETH_mainnet();
    markets[1] = new ConfigMarket_GOLD_fxUSD_mainnet();
    genesisDepositors = new address[][](2);
    genesisDepositors[0] = _unclaimedDepositor();
    genesisDepositors[1] = _unclaimedDepositor();
}

/// @notice SILVER's two markets, and the depositors who have not claimed from each one's genesis.
function silverMarkets() returns (Config_MinterMarket[] memory markets, address[][] memory genesisDepositors) {
    markets = new Config_MinterMarket[](2);
    markets[0] = new ConfigMarket_SILVER_stETH_mainnet();
    markets[1] = new ConfigMarket_SILVER_fxUSD_mainnet();
    genesisDepositors = new address[][](2);
    genesisDepositors[0] = _unclaimedDepositor();
    genesisDepositors[1] = new address[](0);
}

function _unclaimedDepositor() pure returns (address[] memory depositors) {
    depositors = new address[](1);
    depositors[0] = UNCLAIMED_GENESIS_DEPOSITOR;
}
