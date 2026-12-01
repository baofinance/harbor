// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Test} from "forge-std/Test.sol";
import {BaoForkTest} from "@bao-test/BaoForkTest.sol";
import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";
import {LibString} from "@solady/utils/LibString.sol";
import {IWrappedPriceOracle} from "@bao/interfaces/IWrappedPriceOracle.sol";
import {MinterValuationLib} from "@harbor/minter/library/MinterValuationLib.sol";
import {HarborTestDeployRun} from "@harbor-test/HarborTestDeployRun.sol";
import {ConfigMarket_USD_wBTC_mainnet} from "@harbor-script/config/markets/ConfigMarket_USD_wBTC_mainnet.sol";
import {MinterMarketConfigLib, Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {ConfigMarket_ETH_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_ETH_fxUSD_mainnet.sol";
import {ConfigMarket_BTC_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_BTC_fxUSD_mainnet.sol";
import {ConfigMarket_BTC_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_BTC_stETH_mainnet.sol";
import {ConfigMarket_GOLD_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_GOLD_fxUSD_mainnet.sol";
import {ConfigMarket_GOLD_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_GOLD_stETH_mainnet.sol";
import {ConfigMarket_EUR_fxUSD_mainnet} from "@harbor-script/config/markets/ConfigMarket_EUR_fxUSD_mainnet.sol";
import {ConfigMarket_EUR_stETH_mainnet} from "@harbor-script/config/markets/ConfigMarket_EUR_stETH_mainnet.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {ConfigPeg} from "@harbor-script/config/pegs/ConfigPeg.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {ConfigPriceVolatilityBase} from "@harbor-script/config/volatility/ConfigPriceVolatilityBase.sol";
import {ConfigPriceVolatility_105} from "@harbor-script/config/volatility/ConfigPriceVolatility_105.sol";
import {ConfigPriceVolatility_105_stable} from "@harbor-script/config/volatility/ConfigPriceVolatility_105_stable.sol";
import {ConfigPriceVolatility_115} from "@harbor-script/config/volatility/ConfigPriceVolatility_115.sol";
import {ConfigPriceVolatility_115_stable} from "@harbor-script/config/volatility/ConfigPriceVolatility_115_stable.sol";
import {ConfigPriceVolatility_125} from "@harbor-script/config/volatility/ConfigPriceVolatility_125.sol";
import {ConfigPriceVolatility_125_stable} from "@harbor-script/config/volatility/ConfigPriceVolatility_125_stable.sol";
import {ConfigPriceVolatility_130} from "@harbor-script/config/volatility/ConfigPriceVolatility_130.sol";
import {ConfigPriceVolatility_130_stable} from "@harbor-script/config/volatility/ConfigPriceVolatility_130_stable.sol";
import {ConfigPriceVolatility_105_may_26} from "@harbor-script/config/volatility/ConfigPriceVolatility_105_may_26.sol";
import {ConfigPriceVolatility_125_may_26} from "@harbor-script/config/volatility/ConfigPriceVolatility_125_may_26.sol";
import {ConfigPriceVolatility_130_may_26} from "@harbor-script/config/volatility/ConfigPriceVolatility_130_may_26.sol";
import {ConfigPriceVolatility_105_may_26_noSubsidyBelowPeg} from "@harbor-script/config/volatility/ConfigPriceVolatility_105_may_26_noSubsidyBelowPeg.sol";
import {ConfigPriceVolatility_125_may_26_noSubsidyBelowPeg} from "@harbor-script/config/volatility/ConfigPriceVolatility_125_may_26_noSubsidyBelowPeg.sol";
import {ConfigPriceVolatility_130_may_26_noSubsidyBelowPeg} from "@harbor-script/config/volatility/ConfigPriceVolatility_130_may_26_noSubsidyBelowPeg.sol";
import {allMintersConfig, marketsNamed, marketsToUpgrade, pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {ethMintersConfig} from "@harbor-script/src/Deploy_ETH_Minter.sol";
import {usdMintersConfig} from "@harbor-script/src/Deploy_USD_Minter.sol";

contract ConfigTest is Test {
    using MinterMarketConfigLib for Config_MinterMarket;

    /// @dev The salts of `markets`, in order, so a list compares as one literal.
    function _salts(Config_MinterMarket[] memory markets) private view returns (string memory joined) {
        for (uint256 i = 0; i < markets.length; i++) {
            joined = string.concat(joined, i == 0 ? "" : " ", markets[i].salt());
        }
    }

    function marketsNamedFromOutside(string memory peg, string memory collateral) external {
        marketsNamed(peg, collateral);
    }

    function marketsToUpgradeFromOutside() external {
        marketsToUpgrade();
    }

    function parseCollateralFilterFromOutside(
        Config_MinterMarket[] memory markets,
        string memory collateralFilter
    ) external view {
        MinterMarketConfigLib.parseCollateralFilter(markets, collateralFilter);
    }

    /// A peg's name gives the peg and its markets, in the peg's order.
    function test_pegNamed_givesThePegAndItsMarkets() public {
        (ConfigPeg peg, Config_MinterMarket[] memory markets) = pegNamed("GOLD");
        assertEq(peg.key(), "GOLD", "the peg");
        assertEq(_salts(markets), "GOLD::fxUSD GOLD::stETH", "its markets");
    }

    /// A peg and one of its collaterals name that one market, wherever it sits in the peg's list.
    function test_marketsNamed_aPegAndACollateral_giveThatMarket() public {
        assertEq(_salts(marketsNamed("USD", "PAXG")), "USD::PAXG", "the first of four");
        assertEq(_salts(marketsNamed("USD", "stETH")), "USD::stETH", "the last of four");
        assertEq(_salts(marketsNamed("ETH", "fxUSD")), "ETH::fxUSD", "a peg's only market");
    }

    /// `*` names every market of the peg, in the peg's order, whether it has one, two or four.
    function test_marketsNamed_aPegAndStar_giveEveryMarketOfThePeg() public {
        assertEq(_salts(marketsNamed("ETH", "*")), "ETH::fxUSD", "one market");
        assertEq(_salts(marketsNamed("BTC", "*")), "BTC::fxUSD BTC::stETH", "two markets");
        assertEq(_salts(marketsNamed("USD", "*")), "USD::PAXG USD::tBTC USD::wBTC USD::stETH", "four markets");
    }

    /// An unknown peg is refused naming it, and so is an unknown collateral. A collateral of another peg is unknown, and
    /// so is a whole market's name in place of a collateral.
    function test_marketsNamed_anUnknownName_reverts() public {
        vm.expectRevert(bytes("Peg not found: XAU"));
        this.marketsNamedFromOutside("XAU", "*");
        vm.expectRevert(bytes("Market not found for collateral: stETH"));
        this.marketsNamedFromOutside("ETH", "stETH");
        vm.expectRevert(bytes("Market not found for collateral: USD::stETH"));
        this.marketsNamedFromOutside("USD", "USD::stETH");
    }

    /// An empty collateral is refused naming the peg, where the deploy's filter gives no markets: no name is an error.
    function test_marketsNamed_noCollateral_reverts() public {
        vm.expectRevert(bytes("No collateral named for peg: USD"));
        this.marketsNamedFromOutside("USD", "");
    }

    /// With nothing named in the environment the run is refused, naming what is missing.
    function test_marketsToUpgrade_withNoName_reverts() public {
        vm.expectRevert(bytes('vm.envString: environment variable "UPGRADE_PEG" not found'));
        this.marketsToUpgradeFromOutside();
    }

    /// The deploy scripts' filter: `*` takes every market, an empty filter none - a deploy of only the pegged token - and
    /// a collateral that one market. A collateral no market has reverts naming it, over no markets, one or several.
    function test_parseCollateralFilter_selectsAsTheDeployScriptsRelyOn() public {
        Config_MinterMarket[] memory none = new Config_MinterMarket[](0);
        (, Config_MinterMarket[] memory one) = ethMintersConfig();
        (, Config_MinterMarket[] memory several) = usdMintersConfig();

        assertEq(MinterMarketConfigLib.parseCollateralFilter(none, "*").length, 0, "every market of no markets");
        assertEq(_salts(MinterMarketConfigLib.parseCollateralFilter(one, "*")), "ETH::fxUSD", "every market of one");
        assertEq(
            _salts(MinterMarketConfigLib.parseCollateralFilter(several, "*")),
            "USD::PAXG USD::tBTC USD::wBTC USD::stETH",
            "every market of several"
        );
        assertEq(MinterMarketConfigLib.parseCollateralFilter(several, "").length, 0, "an empty filter takes none");
        assertEq(_salts(MinterMarketConfigLib.parseCollateralFilter(one, "fxUSD")), "ETH::fxUSD", "the only market");
        assertEq(_salts(MinterMarketConfigLib.parseCollateralFilter(several, "wBTC")), "USD::wBTC", "one of several");

        vm.expectRevert(bytes("Market not found for collateral: WETH"));
        this.parseCollateralFilterFromOutside(none, "WETH");
        vm.expectRevert(bytes("Market not found for collateral: WETH"));
        this.parseCollateralFilterFromOutside(one, "WETH");
        vm.expectRevert(bytes("Market not found for collateral: WETH"));
        this.parseCollateralFilterFromOutside(several, "WETH");
    }

    function test_market_ETH_fxUSD() public {
        Config_MinterMarket config = new ConfigMarket_ETH_fxUSD_mainnet();
        assertEq(config.salt(), "ETH::fxUSD");
        // Can also access concrete type methods
        ConfigMarket_ETH_fxUSD_mainnet concrete = ConfigMarket_ETH_fxUSD_mainnet(address(config));
        assertEq(concrete.peg(), "ETH");
        assertEq(concrete.collateral(), "fxUSD");
    }

    function test_market_BTC_fxUSD() public {
        Config_MinterMarket config = new ConfigMarket_BTC_fxUSD_mainnet();
        assertEq(config.salt(), "BTC::fxUSD");
    }

    function test_market_BTC_stETH() public {
        Config_MinterMarket config = new ConfigMarket_BTC_stETH_mainnet();
        assertEq(config.salt(), "BTC::stETH");
    }

    function test_market_GOLD_fxUSD() public {
        Config_MinterMarket config = new ConfigMarket_GOLD_fxUSD_mainnet();
        assertEq(config.salt(), "GOLD::fxUSD");
    }

    function test_market_GOLD_stETH() public {
        Config_MinterMarket config = new ConfigMarket_GOLD_stETH_mainnet();
        assertEq(config.salt(), "GOLD::stETH");
    }

    function test_market_EUR_fxUSD() public {
        Config_MinterMarket config = new ConfigMarket_EUR_fxUSD_mainnet();
        assertEq(config.salt(), "EUR::fxUSD");
    }

    function test_market_EUR_stETH() public {
        Config_MinterMarket config = new ConfigMarket_EUR_stETH_mainnet();
        assertEq(config.salt(), "EUR::stETH");
    }

    /// Every production market's bounty ceilings are a hundred and two hundred dollars' worth of its wrapped
    /// collateral, by the collateral's "about a dollar" unit - the number the config states in place of a price.
    function test_everyMarketsBountyCeilingsAreAHundredAndTwoHundredDollars() public {
        Config_MinterMarket[] memory markets = allMintersConfig();
        assertGt(markets.length, 1, "fixture: more than one market");
        for (uint256 i = 0; i < markets.length; i++) {
            IHarborConfig cfg = IHarborConfig(address(markets[i]));
            string memory market = markets[i].salt();
            uint256 dollarOfCollateral = cfg.aboutADollarInWrappedCollateral();
            assertGt(dollarOfCollateral, 0, string.concat(market, ": the collateral states its dollar unit"));
            assertEq(
                cfg.harvestBountyCeiling(),
                100 * dollarOfCollateral,
                string.concat(market, ": a harvest's ceiling is a hundred dollars' worth")
            );
            assertEq(
                cfg.rebalanceBountyCeiling(),
                200 * dollarOfCollateral,
                string.concat(market, ": a rebalance's ceiling is two hundred dollars' worth")
            );
        }
    }

    /// Every target volatility class pays nothing for redeeming the anchor below the peg: through the anchor token no
    /// holder chooses the market, so a subsidy there changes nobody's choice and goes to whoever redeems first. The
    /// classes that record what is deployed, `_may_26`, hold what the chain holds.
    function test_everyTargetVolatilityClass_paysNothingForRedeemingTheAnchorBelowThePeg() public {
        ConfigPriceVolatilityBase[8] memory classes = [
            ConfigPriceVolatilityBase(new ConfigPriceVolatility_105()),
            new ConfigPriceVolatility_105_stable(),
            new ConfigPriceVolatility_115(),
            new ConfigPriceVolatility_115_stable(),
            new ConfigPriceVolatility_125(),
            new ConfigPriceVolatility_125_stable(),
            new ConfigPriceVolatility_130(),
            new ConfigPriceVolatility_130_stable()
        ];
        for (uint256 i = 0; i < classes.length; i++) {
            string memory class = string.concat("class ", LibString.toString(i));
            IMinter.IncentiveConfig memory redeemAnchor = classes[i].minterConfig().redeemPeggedIncentiveConfig;
            assertEq(
                redeemAnchor.collateralRatioBandUpperBounds[0],
                1 ether,
                string.concat(class, ": the first band ends at the peg")
            );
            assertEq(redeemAnchor.incentiveRatios[0], 0, string.concat(class, ": and pays nothing"));
        }
    }

    /// Each schedule a deployed market runs once its anchor's v4 batch has set it is that market's deployed schedule,
    /// the record, with redeeming pegged free below the peg, and nothing else changed: the same threshold and every
    /// other band as the record.
    function test_eachScheduleAfterTheV4Batch_isItsRecordFreeBelowThePeg() public {
        ConfigPriceVolatilityBase[3] memory records = [
            ConfigPriceVolatilityBase(new ConfigPriceVolatility_105_may_26()),
            new ConfigPriceVolatility_125_may_26(),
            new ConfigPriceVolatility_130_may_26()
        ];
        ConfigPriceVolatilityBase[3] memory afterTheBatch = [
            ConfigPriceVolatilityBase(new ConfigPriceVolatility_105_may_26_noSubsidyBelowPeg()),
            new ConfigPriceVolatility_125_may_26_noSubsidyBelowPeg(),
            new ConfigPriceVolatility_130_may_26_noSubsidyBelowPeg()
        ];
        for (uint256 i = 0; i < records.length; i++) {
            string memory class = string.concat("record ", LibString.toString(i));
            IMinter.Config memory expected = records[i].minterConfig();
            assertLt(
                expected.redeemPeggedIncentiveConfig.incentiveRatios[0],
                0,
                string.concat(class, ": fixture: the record subsidizes below the peg")
            );
            expected.redeemPeggedIncentiveConfig.incentiveRatios[0] = 0;
            assertEq(
                abi.encode(afterTheBatch[i].minterConfig()),
                abi.encode(expected),
                string.concat(class, ": the record, free below the peg")
            );
            assertEq(
                afterTheBatch[i].rebalanceThreshold(),
                records[i].rebalanceThreshold(),
                string.concat(class, ": the record's threshold")
            );
        }
    }

    /// @notice Example of how deployment scripts should instantiate and use configs.
    /// @dev This replaces ConfigBootstrap - the .s.sol script controls the loop.
    function test_deploymentScriptPattern() public {
        // The deployment script directly instantiates the configs it wants to deploy
        Config_MinterMarket[] memory marketsToDeply = new Config_MinterMarket[](3);
        marketsToDeply[0] = new ConfigMarket_ETH_fxUSD_mainnet();
        marketsToDeply[1] = new ConfigMarket_BTC_fxUSD_mainnet();
        marketsToDeply[2] = new ConfigMarket_BTC_stETH_mainnet();

        // Then loops over them to deploy
        for (uint256 i = 0; i < marketsToDeply.length; i++) {
            Config_MinterMarket config = marketsToDeply[i];
            string memory marketSalt = config.salt();
            // In real deployment: deployMarket(config, marketSalt);
            assertTrue(bytes(marketSalt).length > 0);
        }
    }
}

/// @notice A market's config states about a dollar of its wrapped collateral and about a dollar of its pegged token, and
///         at the market's live oracle the first buys about the second. The minter computes pegged tokens from a price
///         with no decimals handling, so an oracle whose scale is wrong for its collateral fails here by many orders of
///         magnitude.
/// @dev Forked at the latest block listed: the default predates the USD markets' oracles.
contract ConfigAtTheLiveOracleTest is BaoForkTest, HarborForkBlocks {
    using MinterMarketConfigLib for Config_MinterMarket;

    /// @dev How far a dollar of collateral may buy from a dollar of pegged. Each is stated by hand, roughly, so a
    ///      factor of ten is well within what a config may be out by, and far short of the smallest scale error, 1e8.
    uint256 private constant _WITHIN_A_FACTOR_OF = 10;

    /// Every production market but one passes. USD::wBTC is the exception, which the next test holds to its reason.
    function test_aboutADollarOfCollateralIsAboutADollarOfPegged_atTheLiveOracle() public {
        createSelectFork("mainnet", LATEST);
        HarborTestDeployRun addresses = _liveAddresses();
        Config_MinterMarket[] memory markets = allMintersConfig();
        assertGt(markets.length, 1, "fixture: more than one market");
        for (uint256 i = 0; i < markets.length; i++) {
            string memory market = markets[i].salt();
            if (!LibString.eq(market, "USD::wBTC")) {
                uint256 bought = _peggedBoughtByADollarOfCollateral(addresses, markets[i]);
                uint256 dollarOfPegged = IHarborConfig(address(markets[i])).aboutADollarInPegged();
                assertLt(bought, dollarOfPegged * _WITHIN_A_FACTOR_OF, string.concat(market, ": buys too much"));
                assertGt(bought * _WITHIN_A_FACTOR_OF, dollarOfPegged, string.concat(market, ": buys too little"));
            }
        }
    }

    /// USD::wBTC's oracle answers at a scale wrong for its 8-decimal collateral, so its dollar buys far too much. The fix
    /// belongs to its aggregator: a pin past that fix fails this test, and the exception above then goes.
    function test_theUSDwBTCOracle_failsThePriceScaleCheck() public {
        createSelectFork("mainnet", LATEST);
        HarborTestDeployRun addresses = _liveAddresses();
        Config_MinterMarket market = new ConfigMarket_USD_wBTC_mainnet();
        assertGt(
            _peggedBoughtByADollarOfCollateral(addresses, market),
            IHarborConfig(address(market)).aboutADollarInPegged() * _WITHIN_A_FACTOR_OF,
            "the live oracle's scale is wrong for 8 decimals"
        );
    }

    /// @dev Used only to resolve where production's contracts are: this run deploys nothing.
    function _liveAddresses() private returns (HarborTestDeployRun) {
        return new HarborTestDeployRun(address(0), address(0), "harbor_v1", "mainnet", HarborTestDeployRun.Cut.Whole);
    }

    /// @dev The pegged tokens a dollar of `market`'s wrapped collateral buys from an empty market at its live oracle's low
    ///      price and rate, by the minter's own arithmetic.
    function _peggedBoughtByADollarOfCollateral(
        HarborTestDeployRun addresses,
        Config_MinterMarket market
    ) private returns (uint256) {
        (uint256 minPrice, , uint256 minRate, ) = IWrappedPriceOracle(addresses.wrappedPriceOracleAddress(market))
            .latestAnswer();
        return
            MinterValuationLib.peggedForCollateral(
                MinterValuationLib.wrappedAsCollateral(
                    IHarborConfig(address(market)).aboutADollarInWrappedCollateral(),
                    minRate
                ),
                0,
                0,
                minPrice
            );
    }
}
