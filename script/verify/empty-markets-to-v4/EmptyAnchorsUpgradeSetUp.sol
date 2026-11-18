// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {BaoTest} from "@bao-test/BaoTest.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {ConfigMarket_MCAP_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_MCAP_fxUSD_mainnet.sol";
import {ConfigMarket_MCAP_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_MCAP_stETH_mainnet.sol";
import {ConfigMarket_USD_PAXG_mainnet} from "@harbor-script/config/markets/ConfigMarket_USD_PAXG_mainnet.sol";
import {ConfigMarket_USD_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_USD_stETH_mainnet.sol";
import {ConfigMarket_USD_tBTC_mainnet} from "@harbor-script/config/markets/ConfigMarket_USD_tBTC_mainnet.sol";
import {ConfigMarket_USD_wBTC_mainnet} from "@harbor-script/config/markets/ConfigMarket_USD_wBTC_mainnet.sol";
import {goldMarkets, silverMarkets} from "@harbor-script/src/GoldSilverMarkets.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {UpgradeMarketToV4} from "@harbor-script/src/UpgradeMarketToV4.sol";
import {FROZEN_MARKETS_CAPTURE} from "@harbor-script/Upgrade_MarketsToV3_mainnet.s.sol";
import {AnchorEmptyingRun} from "@harbor-script/verify/gold-silver-emptying/EmptyMarketsForSecondGenesis.t.sol";

/// @notice The 1.4 upgrade of an anchor whose markets hold nothing, held by a test: its two steps, the batch then
///         executed as the multisig executes it.
contract EmptyAnchorUpgradeRun is UpgradeMarketToV4 {
    constructor() {
        _setSaltPrefix("harbor_v1");
    }

    function read(
        string memory peg,
        Config_MinterMarket[] memory markets
    ) public returns (EmptyAnchorUpgradeInput memory) {
        return readEmptyAnchorUpgrade(peg, markets, FROZEN_MARKETS_CAPTURE, "mainnet");
    }

    function upgrade(EmptyAnchorUpgradeInput memory input) public {
        upgradeEmptyAnchorToV4(input, "mainnet");
        _executeQueued();
    }
}

/// @title EmptyAnchorsUpgradeSetUp
/// @notice The ten markets not live - GOLD's and SILVER's, emptied first, and MCAP's and USD's, which never opened -
///         upgraded to release 1.4 by the upgrade's own builder, on a fork of mainnet at the chain's head, for the
///         campaign's tests to check. GOLD's emptying runs once its wallet's leveraged token is with the multisig, the
///         state both ways of settling that holding reach.
abstract contract EmptyAnchorsUpgradeSetUp is BaoTest {
    /// @dev What a genesis depositor puts in, and what a retail user trades with, in dollars of wrapped collateral.
    uint256 internal constant DOLLARS_IN_GENESIS = 100_000;
    uint256 internal constant DOLLARS_RETAIL = 1_000;

    /// @dev The wallet that holds GOLD::fxUSD's leveraged token.
    address internal constant SAIL_WALLET = 0xF1e73F7d7656b9b00d970b58aaB3Bb19b5518060;

    AnchorEmptyingRun internal emptying;
    EmptyAnchorUpgradeRun internal upgrade;

    function setUp() public virtual {
        vm.createSelectFork("mainnet");
        emptying = new AnchorEmptyingRun();
        vm.makePersistent(address(emptying));
        upgrade = new EmptyAnchorUpgradeRun();
        vm.makePersistent(address(upgrade));
    }

    /// @dev `peg`'s markets, each a config object made here.
    function _markets(string memory peg) internal returns (Config_MinterMarket[] memory markets) {
        bytes32 name = keccak256(bytes(peg));
        if (name == keccak256("GOLD")) {
            (markets, ) = goldMarkets();
        } else if (name == keccak256("SILVER")) {
            (markets, ) = silverMarkets();
        } else if (name == keccak256("MCAP")) {
            markets = new Config_MinterMarket[](2);
            markets[0] = new ConfigMarket_MCAP_stETH_mainnet();
            markets[1] = new ConfigMarket_MCAP_fxUSD_mainnet();
        } else {
            markets = new Config_MinterMarket[](4);
            markets[0] = new ConfigMarket_USD_stETH_mainnet();
            markets[1] = new ConfigMarket_USD_PAXG_mainnet();
            markets[2] = new ConfigMarket_USD_tBTC_mainnet();
            markets[3] = new ConfigMarket_USD_wBTC_mainnet();
        }
    }

    /// @dev `peg`'s markets, emptied first where they hold anything, then upgraded to 1.4.
    function _upgraded(string memory peg) internal returns (Config_MinterMarket[] memory markets) {
        bytes32 name = keccak256(bytes(peg));
        if (name == keccak256("GOLD") || name == keccak256("SILVER")) {
            address[][] memory depositors;
            (markets, depositors) = name == keccak256("GOLD") ? goldMarkets() : silverMarkets();
            if (name == keccak256("GOLD")) {
                address sail = upgrade.marketAddresses(markets[1]).leveraged;
                uint256 inWallet = IERC20(sail).balanceOf(SAIL_WALLET);
                vm.startPrank(SAIL_WALLET);
                IERC20(sail).transfer(upgrade.owner(), inWallet);
                vm.stopPrank();
            }
            emptying.empty(emptying.read(peg, markets, depositors));
        } else {
            markets = _markets(peg);
        }
        upgrade.upgrade(upgrade.read(peg, markets));
    }

    /// @dev `dollars` of `config`'s wrapped collateral.
    function _dollars(Config_MinterMarket config, uint256 dollars) internal view returns (uint256) {
        return dollars * IHarborConfig(address(config)).aboutADollarInWrappedCollateral();
    }

    /// @dev `account` holding `amount` of `token`, approved to `spender`.
    function _fund(address token, address account, address spender, uint256 amount) internal {
        deal(token, account, amount);
        vm.startPrank(account);
        IERC20(token).approve(spender, type(uint256).max);
        vm.stopPrank();
    }

    /// @dev Open `config`'s market through its genesis: a depositor's deposit, then the owner's end of the genesis.
    function _open(Config_MinterMarket config) internal returns (address depositor) {
        MarketAddresses memory a = upgrade.marketAddresses(config);
        address genesis = upgrade.genesisAddress(config);
        depositor = makeAddr(string.concat("depositor ", vm.toString(address(config))));
        uint256 amount = _dollars(config, DOLLARS_IN_GENESIS);
        _fund(a.wrappedCollateral, depositor, genesis, amount);
        vm.startPrank(depositor);
        IGenesis(genesis).deposit(amount, depositor);
        vm.stopPrank();
        vm.startPrank(upgrade.owner());
        IGenesis(genesis).endGenesis();
        vm.stopPrank();
    }
}
