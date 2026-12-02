// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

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
import {AnchorEmptyingRun} from "@harbor-script/src/AnchorEmptyingRun.sol";
import {RestoreMarketsRun} from "@harbor-script/src/RestoreMarketsRun.sol";
import {TakenSail} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {goldMarkets, silverMarkets} from "@harbor-script/src/GoldSilverMarkets.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {UpgradeMarketToV4} from "@harbor-script/src/UpgradeMarketToV4.sol";

import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";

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
        return readEmptyAnchorUpgrade(peg, markets);
    }

    function upgrade(EmptyAnchorUpgradeInput memory input) public {
        upgradeEmptyAnchorToV4(input, "mainnet");
        _executeQueued();
    }
}

/// @title EmptyAnchorsUpgradeSetUp
/// @notice An anchor whose markets are not live - GOLD or SILVER, emptied first, MCAP, restored first, or USD - on
///         release 1.2, upgraded to release 1.4 by the upgrade's own builder, on a fork of mainnet, for the tests to
///         check. GOLD's emptying takes its wallet's leveraged token against a refund, as its batch does.
/// @dev Forked at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS` by the tests in `test/upgrade/`, one contract per anchor. The checks of the
///      upgrade on a node (script/verify/upgrade-to-v4/) reach the state after its batch by selecting the block it ran
///      in (`_upgraded`).
abstract contract EmptyAnchorsUpgradeSetUp is Test, HarborForkBlocks {
    /// @dev What a genesis depositor puts in, and what a retail user trades with, in dollars of wrapped collateral.
    uint256 internal constant DOLLARS_IN_GENESIS = 100_000;
    uint256 internal constant DOLLARS_RETAIL = 1_000;

    AnchorEmptyingRun internal emptying;
    RestoreMarketsRun internal restoring;
    EmptyAnchorUpgradeRun internal upgrade;

    function setUp() public virtual {
        _fork();
        emptying = new AnchorEmptyingRun();
        vm.makePersistent(address(emptying));
        restoring = new RestoreMarketsRun();
        vm.makePersistent(address(restoring));
        upgrade = new EmptyAnchorUpgradeRun();
        vm.makePersistent(address(upgrade));
    }

    /// @dev Select the fork of mainnet the markets are upgraded on.
    function _fork() internal virtual {
        createSelectFork("mainnet", GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS);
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
        } else {
            markets = new Config_MinterMarket[](4);
            markets[0] = new ConfigMarket_USD_stETH_mainnet();
            markets[1] = new ConfigMarket_USD_PAXG_mainnet();
            markets[2] = new ConfigMarket_USD_tBTC_mainnet();
            markets[3] = new ConfigMarket_USD_wBTC_mainnet();
        }
    }

    /// @dev The anchor's markets after their 1.4 upgrade: here, emptied first where they hold anything and restored first
    ///      where they are paused, back on release 1.2, then upgraded by the batches as the scripts build them, executed
    ///      as the multisig executes them.
    function _upgraded() internal virtual returns (Config_MinterMarket[] memory markets) {
        string memory peg = _peg();
        bytes32 name = keccak256(bytes(peg));
        if (name == keccak256("GOLD") || name == keccak256("SILVER")) {
            address[][] memory depositors;
            TakenSail[][] memory taken;
            (markets, depositors, taken) = name == keccak256("GOLD") ? goldMarkets() : silverMarkets();
            emptying.build(emptying.read(peg, markets, depositors, taken));
            emptying.execute(peg);
        } else if (name == keccak256("MCAP")) {
            markets = _markets();
            restoring.restore(peg, restoring.read(markets));
        } else {
            markets = _markets();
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
