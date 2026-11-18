// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {EmptyAnchorsUpgradeSetUp} from "@harbor-script/verify/empty-markets-to-v4/EmptyAnchorsUpgradeSetUp.sol";
import {MarketHarvestCheck} from "@harbor-script/verify/empty-markets-to-v4/MarketHarvestCheck.sol";

/// @title EmptyMarketsOpenOnV4Test
/// @notice The ten markets not live, upgraded to release 1.4 (`EmptyAnchorsUpgradeSetUp`): each refuses retail before
///         its genesis ends, opens through its genesis, then mints and redeems each of its tokens and harvests at its
///         config's terms.
/// @dev Run with `script/verify/run-campaign-test script/verify/empty-markets-to-v4 <log>`, with archival access to
///      mainnet at the capture's block.
contract EmptyMarketsOpenOnV4Test is EmptyAnchorsUpgradeSetUp, MarketHarvestCheck {
    address internal keeper;

    function setUp() public override {
        super.setUp();
        // The harvest check resolves each market's contracts by the deploy's own address functions, here.
        _setSaltPrefix("harbor_v1");
        keeper = makeAddr("keeper");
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

    /// @dev Each opened market harvests by its config's terms in each of the three cases it can meet: no pool holding a
    ///      deposit, so the treasury takes what the pools would; pools holding deposits, which receive what the
    ///      config's bounty and cut leave; and a harvest large enough that the bounty stops at the config's ceiling,
    ///      denominated in the market's own collateral.
    function _assertHarvestsAtItsConfigsTerms(Config_MinterMarket[] memory markets) internal {
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = upgrade.marketAddresses(markets[i]);
            IHarborConfig config = IHarborConfig(address(markets[i]));
            address depositor = _open(markets[i]);
            vm.startPrank(depositor);
            IGenesis(upgrade.genesisAddress(markets[i])).claim(depositor);
            vm.stopPrank();
            uint256 ceiling = config.harvestBountyCeiling();
            assertGt(ceiling, 0, "precondition: the config states a ceiling");
            // The yield whose bounty at the config's ratio is half the ceiling.
            uint256 yieldBelowTheCeiling = Math.mulDiv(ceiling, 1 ether, config.harvestBountyRatio()) / 2;

            // No pool holds a deposit
            _addYield(a, yieldBelowTheCeiling);
            assertLt(_harvestAtItsConfigsTerms(markets[i], keeper), ceiling, "below the ceiling, no pool deposit");

            // Both pools hold deposits, equal ones, so each is owed half, and streams what the bounty and the cut leave.
            uint256 inEachPool = DOLLARS_RETAIL * config.aboutADollarInPegged();
            vm.startPrank(depositor);
            IERC20(a.pegged).approve(a.collateralPool, inEachPool);
            IStabilityPool_v3(a.collateralPool).deposit(inEachPool, depositor, 0);
            IERC20(a.pegged).approve(a.leveragedPool, inEachPool);
            IStabilityPool_v3(a.leveragedPool).deposit(inEachPool, depositor, 0);
            vm.stopPrank();
            _addYield(a, yieldBelowTheCeiling);
            uint256 toEachPool = Math.mulDiv(
                IStabilityPoolManager_v2(a.manager).harvestable() / 2,
                1 ether - config.harvestBountyRatio() - config.harvestCutRatio(),
                1 ether
            );
            uint256 collateralPoolBefore = IERC20(a.wrappedCollateral).balanceOf(a.collateralPool);
            uint256 leveragedPoolBefore = IERC20(a.wrappedCollateral).balanceOf(a.leveragedPool);
            assertLt(_harvestAtItsConfigsTerms(markets[i], keeper), ceiling, "below the ceiling, pools hold deposits");
            assertEq(
                IERC20(a.wrappedCollateral).balanceOf(a.collateralPool) - collateralPoolBefore,
                toEachPool,
                "one pool's stream"
            );
            assertEq(
                IERC20(a.wrappedCollateral).balanceOf(a.leveragedPool) - leveragedPoolBefore,
                toEachPool,
                "the other's"
            );

            // Enough that the bounty stops at the ceiling
            _addYield(a, 4 * yieldBelowTheCeiling);
            assertEq(_harvestAtItsConfigsTerms(markets[i], keeper), ceiling, "at the ceiling");
        }
    }

    /// @dev Give the minter `amount` more wrapped collateral than its record needs, which is what yield is to its
    ///      harvestable. A rate that had grown would do the same, and a fork's clock cannot grow it.
    function _addYield(MarketAddresses memory a, uint256 amount) internal {
        deal(a.wrappedCollateral, a.minter, IERC20(a.wrappedCollateral).balanceOf(a.minter) + amount);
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

    // GOLD's markets, opened, harvest at their configs' terms.
    function test_gold_harvestsAtItsConfigsTerms() public {
        _assertHarvestsAtItsConfigsTerms(_upgraded("GOLD"));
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

    // SILVER's markets, opened, harvest at their configs' terms.
    function test_silver_harvestsAtItsConfigsTerms() public {
        _assertHarvestsAtItsConfigsTerms(_upgraded("SILVER"));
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

    // MCAP's markets, opened, harvest at their configs' terms.
    function test_mcap_harvestsAtItsConfigsTerms() public {
        _assertHarvestsAtItsConfigsTerms(_upgraded("MCAP"));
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

    // USD's markets, opened, harvest at their configs' terms.
    function test_usd_harvestsAtItsConfigsTerms() public {
        _assertHarvestsAtItsConfigsTerms(_upgraded("USD"));
    }
}
