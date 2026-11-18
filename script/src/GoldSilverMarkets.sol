// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {ConfigMarket_GOLD_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_GOLD_fxUSD_mainnet.sol";
import {ConfigMarket_GOLD_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_GOLD_stETH_mainnet.sol";
import {ConfigMarket_SILVER_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_SILVER_fxUSD_mainnet.sol";
import {ConfigMarket_SILVER_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_SILVER_stETH_mainnet.sol";
import {TakenSail} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";

/// @dev The one depositor of GOLD's and SILVER's genesis contracts with an allocation not claimed: in the GOLD::fxUSD,
///      GOLD::stETH and SILVER::stETH genesis contracts. Found from every deposit those contracts recorded (the
///      receiver of each `Deposit` event, from the receipts of the transactions moving collateral into them) and each
///      depositor's `claimable`, on 2026-11-18. The SILVER::fxUSD genesis holds only its claims' rounding.
address constant UNCLAIMED_GENESIS_DEPOSITOR = 0xAE7Dbb17bc40D53A6363409c6B1ED88d3cFdc31e;

/// @dev The one holding of GOLD's or SILVER's leveraged tokens outside their markets' contracts: GOLD::fxUSD's, all
///      this wallet claimed from the GOLD::fxUSD genesis on 2026-03-06. The emptying takes it without the holder's
///      approval, and the multisig refunds the collateral the genesis put behind it: the holding, 84,515,474,161, times
///      the genesis's leveraged half - its 872,854,385,674,876,874,078 wei of fxSAVE less the half that minted the
///      anchors - over the 90,325,368,488,827,673 leveraged it minted, floored. Decided by the user, 2026-11-18.
address constant SAIL_WALLET = 0xF1e73F7d7656b9b00d970b58aaB3Bb19b5518060;
uint256 constant SAIL_WALLET_REFUND = 408_355_390_700_371;

/// @notice GOLD's two markets, the depositors who have not claimed from each one's genesis, and the holdings of each
///         one's leveraged token taken against a refund.
function goldMarkets()
    returns (Config_MinterMarket[] memory markets, address[][] memory genesisDepositors, TakenSail[][] memory taken)
{
    markets = new Config_MinterMarket[](2);
    markets[0] = new ConfigMarket_GOLD_stETH_mainnet();
    markets[1] = new ConfigMarket_GOLD_fxUSD_mainnet();
    genesisDepositors = new address[][](2);
    genesisDepositors[0] = _unclaimedDepositor();
    genesisDepositors[1] = _unclaimedDepositor();
    taken = new TakenSail[][](2);
    taken[0] = new TakenSail[](0);
    taken[1] = new TakenSail[](1);
    taken[1][0] = TakenSail({holder: SAIL_WALLET, refund: SAIL_WALLET_REFUND});
}

/// @notice SILVER's two markets, the depositors who have not claimed from each one's genesis, and the holdings of each
///         one's leveraged token taken against a refund: none.
function silverMarkets()
    returns (Config_MinterMarket[] memory markets, address[][] memory genesisDepositors, TakenSail[][] memory taken)
{
    markets = new Config_MinterMarket[](2);
    markets[0] = new ConfigMarket_SILVER_stETH_mainnet();
    markets[1] = new ConfigMarket_SILVER_fxUSD_mainnet();
    genesisDepositors = new address[][](2);
    genesisDepositors[0] = _unclaimedDepositor();
    genesisDepositors[1] = new address[](0);
    taken = new TakenSail[][](2);
    taken[0] = new TakenSail[](0);
    taken[1] = new TakenSail[](0);
}

function _unclaimedDepositor() pure returns (address[] memory depositors) {
    depositors = new address[](1);
    depositors[0] = UNCLAIMED_GENESIS_DEPOSITOR;
}
