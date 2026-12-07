// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Script} from "forge-std/Script.sol";
import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {ConfigMarket_MCAP_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_MCAP_fxUSD_mainnet.sol";
import {ConfigMarket_MCAP_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_MCAP_stETH_mainnet.sol";
import {ConfigMarket_USD_PAXG_mainnet} from "@harbor-script/config/markets/ConfigMarket_USD_PAXG_mainnet.sol";
import {ConfigMarket_USD_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_USD_stETH_mainnet.sol";
import {ConfigMarket_USD_tBTC_mainnet} from "@harbor-script/config/markets/ConfigMarket_USD_tBTC_mainnet.sol";
import {ConfigMarket_USD_wBTC_mainnet} from "@harbor-script/config/markets/ConfigMarket_USD_wBTC_mainnet.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {AnchorEmptyingRun} from "@harbor-script/src/AnchorEmptyingRun.sol";
import {RestoreMarketsRun} from "@harbor-script/src/RestoreMarketsRun.sol";
import {TakenSail} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {goldMarkets, silverMarkets} from "@harbor-script/src/GoldSilverMarkets.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {UpgradeMarketToV4} from "@harbor-script/src/UpgradeMarketToV4.sol";

import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";

/// @notice The 1.4 upgrade of an anchor, held by a test: its two steps, the batch then executed as the multisig executes
///         it.
/// @dev   `Script` marks it, for forge, as code scripts and tests run and nothing deploys, so `forge build --sizes` omits it.
contract AnchorUpgradeRun is Script, UpgradeMarketToV4 {
    constructor() {
        _setSaltPrefix("harbor_v1");
    }

    function read(string memory peg, Config_MinterMarket[] memory markets) public returns (AnchorUpgradeInput memory) {
        return readAnchorUpgrade(peg, markets);
    }

    function upgrade(AnchorUpgradeInput memory input) public {
        upgradeAnchorToV4(input, "mainnet");
        _executeQueued();
    }
}

/// @title AnchorsUpgradeSetUp
/// @notice A deployed anchor upgraded to release 1.4 by the upgrade's own builder, on a fork of mainnet, for the tests to
///         check: BTC, ETH or EUR, live on release 1.3; GOLD or SILVER, emptied, and MCAP, restored, back on release
///         1.2; or USD, never opened, on release 1.2.
/// @dev Each check starts at the state the 1.4 batch finds (`_fork`), then reaches the state after it (`_upgraded`). The
///      tests in `test/upgrade/`, one contract per anchor, start at `BEFORE_RELEASE_1_4`. The checks of the
///      upgrade on a node (`UpgradeToV4Checks.sol`) start at an empty anchor's reference block, or on the node just
///      before a live anchor's batch's execution, and select the node just after it.
abstract contract AnchorsUpgradeSetUp is Test, HarborForkBlocks {
    /// @dev What a genesis depositor puts in, and what a retail user trades with, in dollars of wrapped collateral.
    uint256 internal constant DOLLARS_IN_GENESIS = 100_000;
    uint256 internal constant DOLLARS_RETAIL = 1_000;

    AnchorEmptyingRun internal emptying;
    RestoreMarketsRun internal restoring;
    AnchorUpgradeRun internal upgrade;

    function setUp() public virtual {
        // Made before the fork is selected, whose state the emptying or the restore may reach with them.
        emptying = new AnchorEmptyingRun();
        vm.makePersistent(address(emptying));
        restoring = new RestoreMarketsRun();
        vm.makePersistent(address(restoring));
        upgrade = new AnchorUpgradeRun();
        vm.makePersistent(address(upgrade));
        _fork();
    }

    /// @dev Select the state the 1.4 batch finds: mainnet at `BEFORE_RELEASE_1_4`, then GOLD's or SILVER's
    ///      emptying, or MCAP's restore, which mainnet has not run there: each built as its script builds it, then
    ///      executed as the multisig executes it. GOLD's emptying takes its wallet's leveraged token against a refund, as
    ///      its batch does.
    function _fork() internal virtual {
        createSelectFork("mainnet", BEFORE_RELEASE_1_4);
        string memory peg = _peg();
        bytes32 name = keccak256(bytes(peg));
        if (name == keccak256("GOLD") || name == keccak256("SILVER")) {
            (Config_MinterMarket[] memory markets, address[][] memory depositors, TakenSail[][] memory taken) = name ==
                keccak256("GOLD")
                ? goldMarkets()
                : silverMarkets();
            emptying.build(emptying.read(peg, markets, depositors, taken));
            emptying.execute(peg);
        } else if (name == keccak256("MCAP")) {
            restoring.restore(peg, restoring.read(_markets()));
        }
    }

    /// @dev The anchor upgraded.
    function _peg() internal pure virtual returns (string memory);

    /// @dev The anchor's markets, each a config object made here.
    function _markets() internal returns (Config_MinterMarket[] memory markets) {
        bytes32 name = keccak256(bytes(_peg()));
        if (name == keccak256("GOLD")) {
            (markets, , ) = goldMarkets();
        } else if (name == keccak256("SILVER")) {
            (markets, , ) = silverMarkets();
        } else if (name == keccak256("MCAP")) {
            markets = new Config_MinterMarket[](2);
            markets[0] = new ConfigMarket_MCAP_stETH_mainnet();
            markets[1] = new ConfigMarket_MCAP_fxUSD_mainnet();
        } else if (name == keccak256("USD")) {
            markets = new Config_MinterMarket[](4);
            markets[0] = new ConfigMarket_USD_stETH_mainnet();
            markets[1] = new ConfigMarket_USD_PAXG_mainnet();
            markets[2] = new ConfigMarket_USD_tBTC_mainnet();
            markets[3] = new ConfigMarket_USD_wBTC_mainnet();
        } else {
            (, markets) = pegNamed(_peg());
        }
    }

    /// @dev The anchor's markets after their 1.4 upgrade: here, the batch built as the script builds it, then executed as
    ///      the multisig executes it.
    function _upgraded() internal virtual returns (Config_MinterMarket[] memory markets) {
        markets = _markets();
        upgrade.upgrade(upgrade.read(_peg(), markets));
    }

    /// @dev `dollars` of `config`'s wrapped collateral.
    function _dollars(Config_MinterMarket config, uint256 dollars) internal view returns (uint256) {
        return dollars * IHarborConfig(address(config)).aboutADollarInWrappedCollateral();
    }

    /// @dev Give the minter `amount` more wrapped collateral than its record needs, which is what yield is to its
    ///      harvestable. A rate that had grown would do the same, and a fork's clock cannot grow it.
    function _addYield(MarketAddresses memory a, uint256 amount) internal {
        deal(a.wrappedCollateral, a.minter, IERC20(a.wrappedCollateral).balanceOf(a.minter) + amount);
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
