// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";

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

/// @title EmptyMarketsOpenOnV4Test
/// @notice The ten markets not live - GOLD's and SILVER's, emptied first, and MCAP's and USD's, which never opened -
///         upgraded to release 1.4 by the upgrade's own builder, on a fork of mainnet at the chain's head: each refuses
///         retail before its genesis ends, opens through its genesis, then mints and redeems each of its tokens.
/// @dev Run with `script/verify/run-campaign-test script/verify/empty-markets-to-v4 <log>`, with archival access to
///      mainnet at the capture's block. GOLD's emptying runs once its wallet's leveraged token is with the multisig,
///      the state both ways of settling that holding reach.
contract EmptyMarketsOpenOnV4Test is Test {
    /// @dev What a genesis depositor puts in, and what a retail user trades with, in dollars of wrapped collateral.
    uint256 internal constant DOLLARS_IN_GENESIS = 100_000;
    uint256 internal constant DOLLARS_RETAIL = 1_000;

    /// @dev The wallet that holds GOLD::fxUSD's leveraged token.
    address internal constant SAIL_WALLET = 0xF1e73F7d7656b9b00d970b58aaB3Bb19b5518060;

    AnchorEmptyingRun internal emptying;
    EmptyAnchorUpgradeRun internal upgrade;

    function setUp() public {
        vm.createSelectFork("mainnet");
        emptying = new AnchorEmptyingRun();
        vm.makePersistent(address(emptying));
        upgrade = new EmptyAnchorUpgradeRun();
        vm.makePersistent(address(upgrade));
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Helpers
    // ═══════════════════════════════════════════════════════════════════════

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

    // ═══════════════════════════════════════════════════════════════════════
    // The checks, for each anchor
    // ═══════════════════════════════════════════════════════════════════════

    /// @dev Each upgraded market refuses a retail mint of either token: empty, it reads a collateral ratio of one,
    ///      under the minimum.
    function _assertClosedToRetail(Config_MinterMarket[] memory markets) internal {
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = upgrade.marketAddresses(markets[i]);
            address stranger = makeAddr(string.concat("stranger ", vm.toString(i)));
            uint256 amount = _dollars(markets[i], DOLLARS_RETAIL);
            _fund(a.wrappedCollateral, stranger, a.minter, 2 * amount);
            bytes memory belowMinimum = abi.encodeWithSelector(
                IMinter_v3.BelowMinimumCollateralRatio.selector,
                1 ether,
                IMinter_v3(a.minter).MINIMUM_COLLATERAL_RATIO()
            );

            vm.startPrank(stranger);
            vm.expectRevert(belowMinimum);
            IMinter(a.minter).mintPeggedToken(amount, stranger, 0);
            vm.expectRevert(belowMinimum);
            IMinter(a.minter).mintLeveragedToken(amount, stranger, 0);
            vm.stopPrank();
        }
    }

    /// @dev Each upgraded market opens through its genesis: the genesis ends, its depositor claims both tokens, and the
    ///      anchor token counts what the market minted.
    function _assertOpensThroughItsGenesis(Config_MinterMarket[] memory markets) internal {
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = upgrade.marketAddresses(markets[i]);
            address genesis = upgrade.genesisAddress(markets[i]);
            address depositor = _open(markets[i]);

            assertTrue(IGenesis(genesis).genesisIsEnded(), "the genesis has ended");
            assertGt(IPeggedToken_v1(a.pegged).mintedBy(a.minter), 0, "the anchor token counts the market's mint");
            vm.startPrank(depositor);
            IGenesis(genesis).claim(depositor);
            vm.stopPrank();
            assertGt(IERC20(a.pegged).balanceOf(depositor), 0, "the depositor's anchors");
            assertGt(IERC20(a.leveraged).balanceOf(depositor), 0, "the depositor's leveraged");
        }
    }

    /// @dev Each opened market mints both tokens to a retail user, and redeems both: the leveraged token through the
    ///      minter, the anchor through its token.
    function _assertMintsAndRedeems(Config_MinterMarket[] memory markets) internal {
        for (uint256 i = 0; i < markets.length; ++i) {
            _open(markets[i]);
        }
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = upgrade.marketAddresses(markets[i]);
            address user = makeAddr(string.concat("user ", vm.toString(i)));
            uint256 amount = _dollars(markets[i], DOLLARS_RETAIL);
            _fund(a.wrappedCollateral, user, a.minter, 2 * amount);

            vm.startPrank(user);
            uint256 pegged = IMinter(a.minter).mintPeggedToken(amount, user, 0);
            uint256 leveraged = IMinter(a.minter).mintLeveragedToken(amount, user, 0);
            // The minter burns the leveraged it redeems from the redeemer's allowance.
            IERC20(a.leveraged).approve(a.minter, leveraged);
            uint256 fromLeveraged = IMinter(a.minter).redeemLeveragedToken(leveraged, user, 0);
            uint256[] memory minimums = new uint256[](IPeggedToken_v1(a.pegged).markets().length);
            uint256[] memory fromPegged = IPeggedToken_v1(a.pegged).redeemForCollateral(pegged, user, minimums);
            vm.stopPrank();

            assertGt(pegged, 0, "anchors minted");
            assertGt(leveraged, 0, "leveraged minted");
            assertGt(fromLeveraged, 0, "the leveraged redeemed");
            uint256 paid;
            for (uint256 m = 0; m < fromPegged.length; ++m) {
                paid += fromPegged[m];
            }
            assertGt(paid, 0, "the anchors redeemed");
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Tests
    // ═══════════════════════════════════════════════════════════════════════

    // GOLD's markets, emptied then upgraded, refuse retail before their genesis ends.
    function test_gold_refusesRetailBeforeTheGenesis() public {
        _assertClosedToRetail(_upgraded("GOLD"));
    }

    // GOLD's markets, emptied then upgraded, open through their genesis.
    function test_gold_opensThroughItsGenesis() public {
        _assertOpensThroughItsGenesis(_upgraded("GOLD"));
    }

    // GOLD's markets, opened, mint and redeem both tokens.
    function test_gold_mintsAndRedeems() public {
        _assertMintsAndRedeems(_upgraded("GOLD"));
    }

    // SILVER's markets, emptied then upgraded, refuse retail before their genesis ends.
    function test_silver_refusesRetailBeforeTheGenesis() public {
        _assertClosedToRetail(_upgraded("SILVER"));
    }

    // SILVER's markets, emptied then upgraded, open through their genesis.
    function test_silver_opensThroughItsGenesis() public {
        _assertOpensThroughItsGenesis(_upgraded("SILVER"));
    }

    // SILVER's markets, opened, mint and redeem both tokens.
    function test_silver_mintsAndRedeems() public {
        _assertMintsAndRedeems(_upgraded("SILVER"));
    }

    // MCAP's markets, upgraded, refuse retail before their genesis ends.
    function test_mcap_refusesRetailBeforeTheGenesis() public {
        _assertClosedToRetail(_upgraded("MCAP"));
    }

    // MCAP's markets, upgraded, open through their genesis.
    function test_mcap_opensThroughItsGenesis() public {
        _assertOpensThroughItsGenesis(_upgraded("MCAP"));
    }

    // MCAP's markets, opened, mint and redeem both tokens.
    function test_mcap_mintsAndRedeems() public {
        _assertMintsAndRedeems(_upgraded("MCAP"));
    }

    // USD's markets, upgraded, refuse retail before their genesis ends.
    function test_usd_refusesRetailBeforeTheGenesis() public {
        _assertClosedToRetail(_upgraded("USD"));
    }

    // USD's markets, upgraded, open through their genesis.
    function test_usd_opensThroughItsGenesis() public {
        _assertOpensThroughItsGenesis(_upgraded("USD"));
    }

    // USD's markets, opened, mint and redeem both tokens.
    function test_usd_mintsAndRedeems() public {
        _assertMintsAndRedeems(_upgraded("USD"));
    }
}
