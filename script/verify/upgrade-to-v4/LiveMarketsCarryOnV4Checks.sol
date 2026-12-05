// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {IBaoOwnable} from "@bao/interfaces/IBaoOwnable.sol";
import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {MarketHarvestCheck} from "@harbor-script/verify/upgrade-to-v4/MarketHarvestCheck.sol";
import {MarketSettings} from "@harbor-script/verify/upgrade-to-v4/MarketSettings.sol";
import {
    UpgradedMarketsMatchANativeDeployChecks
} from "@harbor-script/verify/upgrade-to-v4/UpgradedMarketsMatchANativeDeployChecks.sol";

/// @title LiveMarketsCarryOnV4Checks
/// @notice An anchor's markets live on release 1.3, upgraded to release 1.4 (`AnchorsUpgradeSetUp`), carry on: each
///         holder holds what it held; each setting is as before, but each minter's config, which becomes its market
///         config's, and as a native 1.4 deploy's (`UpgradedMarketsMatchANativeDeployChecks`); anchors minted before
///         the batch redeem through the anchor token; a deposit made before it is withdrawn; and each market harvests
///         at its config's terms.
/// @dev Run by test/upgrade/LiveMarketsCarryOnV4.t.sol, one contract per live anchor. What a test does before the batch
///      it does on the release 1.3 contracts the fork holds, before `_upgraded` builds and executes the batch.
abstract contract LiveMarketsCarryOnV4Checks is UpgradedMarketsMatchANativeDeployChecks, MarketHarvestCheck {
    /// @dev A redemption through the anchor token as the test expects it: the markets the token lists, in its order, and
    ///      the collateral each pays in; the anchors redeemed, and the supply before; each market's count before, and
    ///      its part; and the holder's balance of each market's collateral before.
    struct Redemption {
        address[] listed;
        address[] tokens;
        uint256 anchors;
        uint256 supply;
        uint256[] counted;
        uint256[] parts;
        uint256[] held;
    }

    function setUp() public virtual override {
        super.setUp();
        // The harvest check resolves each market's contracts by the deploy's own address functions, here.
        _setSaltPrefix("harbor_v1");
    }

    // Every holder in the anchor's contracts holds after the batch what it held before: the anchor's supply; each
    // market's leveraged supply; the wrapped collateral its minter, reserve pool and genesis hold; the anchors and
    // leveraged its genesis holds for its depositors, and whether its genesis has ended; and each pool's deposits and
    // each reward token it holds.
    function test_holdersKeepWhatTheyHeld() public {
        Config_MinterMarket[] memory markets = _markets();
        string memory before = _holdings("holdings before the batch", markets);
        _upgraded();
        string memory afterwards = _holdings("holdings after the batch", markets);
        assertEq(
            new MarketSettings().differences(
                MarketSettings.Records(_peg(), "after", afterwards, "before", before),
                new address[](0),
                new address[](0)
            ),
            0,
            "the holdings logged above differ from before the batch"
        );
    }

    // Anchors minted before the batch are redeemed through the anchor token after it: each market the token lists
    // burns its part of them, its share of the anchors the token counts, taken in the token's order, and pays the
    // holder its collateral.
    function test_anAnchorHolderRedeemsThroughTheToken() public {
        Config_MinterMarket[] memory markets = _markets();
        address holder = makeAddr("anchor holder");
        MarketAddresses memory a = upgrade.marketAddresses(markets[0]);
        Redemption memory r;
        {
            uint256 collateral = _dollars(markets[0], DOLLARS_RETAIL);
            _fund(a.wrappedCollateral, holder, a.minter, collateral);
            vm.startPrank(holder);
            r.anchors = IMinter(a.minter).mintPeggedToken(collateral, holder, 0);
            vm.stopPrank();
        }

        _upgraded();
        r.listed = IPeggedToken_v1(a.pegged).markets();
        r.supply = IERC20(a.pegged).totalSupply();
        r.tokens = new address[](r.listed.length);
        r.counted = new uint256[](r.listed.length);
        r.parts = new uint256[](r.listed.length);
        r.held = new uint256[](r.listed.length);
        uint256 cumulative;
        for (uint256 i = 0; i < r.listed.length; ++i) {
            r.tokens[i] = IMinter(r.listed[i]).WRAPPED_COLLATERAL_TOKEN();
            r.counted[i] = IPeggedToken_v1(a.pegged).mintedBy(r.listed[i]);
            cumulative += r.counted[i];
            r.parts[i] =
                Math.mulDiv(r.anchors, cumulative, r.supply) -
                Math.mulDiv(r.anchors, cumulative - r.counted[i], r.supply);
            r.held[i] = IERC20(r.tokens[i]).balanceOf(holder);
            assertGt(r.parts[i], 0, "precondition: each market counts enough anchors to burn a part");
        }

        vm.startPrank(holder);
        uint256[] memory paid = IPeggedToken_v1(a.pegged).redeemForCollateral(
            r.anchors,
            holder,
            new uint256[](r.listed.length)
        );
        vm.stopPrank();

        assertEq(IERC20(a.pegged).balanceOf(holder), 0, "the holder's anchors redeemed");
        assertEq(IERC20(a.pegged).totalSupply(), r.supply - r.anchors, "the anchors burned");
        for (uint256 i = 0; i < r.listed.length; ++i) {
            assertEq(
                IPeggedToken_v1(a.pegged).mintedBy(r.listed[i]),
                r.counted[i] - r.parts[i],
                "each market burns its part"
            );
            assertGt(paid[i], 0, "each market pays its collateral");
            uint256 received;
            for (uint256 j = 0; j < r.listed.length; ++j) {
                if (r.tokens[j] == r.tokens[i]) {
                    received += paid[j];
                }
            }
            assertEq(
                IERC20(r.tokens[i]).balanceOf(holder) - r.held[i],
                received,
                "the holder receives what each market pays in its collateral"
            );
        }
    }

    // A deposit made in each pool before the batch, with a withdrawal requested, is withdrawn in full after it inside
    // the window requested: the pool pays its depositor the anchors it credited.
    function test_aPoolDepositorWithdraws() public {
        Config_MinterMarket[] memory markets = _markets();
        address[] memory pools = new address[](2 * markets.length);
        uint256[] memory credited = new uint256[](pools.length);
        address pegged;
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = upgrade.marketAddresses(markets[i]);
            pegged = a.pegged;
            (pools[2 * i], pools[2 * i + 1]) = (a.collateralPool, a.leveragedPool);
            for (uint256 p = 2 * i; p < 2 * i + 2; ++p) {
                address depositor = makeAddr(string.concat("depositor in ", vm.toString(pools[p])));
                uint256 collateral = _dollars(markets[i], DOLLARS_RETAIL);
                _fund(a.wrappedCollateral, depositor, a.minter, collateral);
                vm.startPrank(depositor);
                uint256 anchors = IMinter(a.minter).mintPeggedToken(collateral, depositor, 0);
                IERC20(a.pegged).approve(pools[p], anchors);
                credited[p] = IStabilityPool_v3(pools[p]).deposit(anchors, depositor, 0);
                IStabilityPool_v3(pools[p]).requestWithdrawal();
                vm.stopPrank();
            }
        }

        _upgraded();
        for (uint256 p = 0; p < pools.length; ++p) {
            address depositor = makeAddr(string.concat("depositor in ", vm.toString(pools[p])));
            (uint64 start, ) = IStabilityPool_v3(pools[p]).withdrawalRequest(depositor);
            vm.warp(start);
            vm.startPrank(depositor);
            uint256 paid = IStabilityPool_v3(pools[p]).withdraw(type(uint256).max, depositor, 0);
            vm.stopPrank();
            assertEq(paid, credited[p], "the depositor is paid what the pool credited");
            assertEq(IERC20(pegged).balanceOf(depositor), credited[p], "in anchors");
        }
    }

    // Each market harvests at its config's terms after the batch, its pools holding deposits: below the bounty's
    // ceiling, and at it. What the market holds harvestable at the fork is harvested first, at the same terms.
    function test_harvestsAtItsConfigsTerms() public {
        Config_MinterMarket[] memory markets = _upgraded();
        address keeper = makeAddr("keeper");
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = upgrade.marketAddresses(markets[i]);
            IHarborConfig config = IHarborConfig(address(markets[i]));
            if (IStabilityPoolManager_v2(a.manager).harvestable() > 0) {
                _harvestAtItsConfigsTerms(markets[i], keeper);
            }
            uint256 ceiling = config.harvestBountyCeiling();
            assertGt(ceiling, 0, "precondition: the config states a ceiling");
            // The yield whose bounty at the config's ratio is half the ceiling.
            uint256 yieldBelowTheCeiling = Math.mulDiv(ceiling, 1 ether, config.harvestBountyRatio()) / 2;

            _addYield(a, yieldBelowTheCeiling);
            assertLt(_harvestAtItsConfigsTerms(markets[i], keeper), ceiling, "below the ceiling");

            _addYield(a, 4 * yieldBelowTheCeiling);
            assertEq(_harvestAtItsConfigsTerms(markets[i], keeper), ceiling, "at the ceiling");
        }
    }

    // Each setting of the anchor's contracts is as the batch found it, but each minter's config, which the batch sets
    // to its market config's: the settings `MarketSettings` reads of each market's minter, pools, manager and genesis,
    // and the anchor token's owner.
    function test_keepsItsSettings() public {
        Config_MinterMarket[] memory markets = _markets();
        MarketSettings settings = new MarketSettings();
        string[] memory before = new string[](5 * markets.length);
        for (uint256 i = 0; i < markets.length; ++i) {
            _readSettings(settings, "before", markets[i], before, 5 * i);
            // What the batch sets the minter's config to.
            before[5 * i] = vm.serializeString(
                string.concat("before ", upgrade.minterKey(markets[i])),
                "minter_config",
                vm.toString(abi.encode(IHarborConfig(address(markets[i])).minterConfig()))
            );
        }
        address anchorOwner = IBaoOwnable(upgrade.peggedTokenAddress(_peg())).owner();

        _upgraded();
        string[] memory afterwards = new string[](before.length);
        uint256 differences;
        for (uint256 i = 0; i < markets.length; ++i) {
            string[] memory keys = _readSettings(settings, "after", markets[i], afterwards, 5 * i);
            for (uint256 k = 0; k < keys.length; ++k) {
                differences += settings.differences(
                    MarketSettings.Records(keys[k], "after", afterwards[5 * i + k], "before", before[5 * i + k]),
                    new address[](0),
                    new address[](0)
                );
            }
        }
        assertEq(IBaoOwnable(upgrade.peggedTokenAddress(_peg())).owner(), anchorOwner, "the anchor token's owner");
        assertEq(differences, 0, "the settings logged above differ from before the batch");
    }

    /// @dev What the anchor's contracts hold, serialized into the JSON object `objectKey`, each market's entries named
    ///      by its index in `markets`.
    function _holdings(string memory objectKey, Config_MinterMarket[] memory markets) private returns (string memory) {
        string memory json = vm.serializeString(
            objectKey,
            "anchor_supply",
            vm.toString(IERC20(upgrade.peggedTokenAddress(_peg())).totalSupply())
        );
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = upgrade.marketAddresses(markets[i]);
            string memory market = string.concat("market_", vm.toString(i), "_");
            address reservePool = upgrade.reservePoolAddress(markets[i]);
            address genesis = upgrade.genesisAddress(markets[i]);
            vm.serializeString(
                objectKey,
                string.concat(market, "leveragedSupply"),
                vm.toString(IERC20(a.leveraged).totalSupply())
            );
            _serializeBalance(objectKey, string.concat(market, "minter_wrappedCollateral"), a.wrappedCollateral, a.minter);
            _serializeBalance(
                objectKey,
                string.concat(market, "reservePool_wrappedCollateral"),
                a.wrappedCollateral,
                reservePool
            );
            _serializeBalance(objectKey, string.concat(market, "genesis_wrappedCollateral"), a.wrappedCollateral, genesis);
            _serializeBalance(objectKey, string.concat(market, "genesis_anchors"), a.pegged, genesis);
            _serializeBalance(objectKey, string.concat(market, "genesis_leveraged"), a.leveraged, genesis);
            vm.serializeString(
                objectKey,
                string.concat(market, "genesis_ended"),
                vm.toString(IGenesis(genesis).genesisIsEnded())
            );
            json = _poolHoldings(objectKey, string.concat(market, "collateralPool_"), a.collateralPool);
            json = _poolHoldings(objectKey, string.concat(market, "leveragedPool_"), a.leveragedPool);
        }
        return json;
    }

    /// @dev What the pool at `pool` holds, serialized into the JSON object `objectKey` under `prefix`: its deposits, and
    ///      its balance of each reward token it distributes.
    function _poolHoldings(string memory objectKey, string memory prefix, address pool) private returns (string memory) {
        string memory json = vm.serializeString(
            objectKey,
            string.concat(prefix, "deposits"),
            vm.toString(IStabilityPool_v3(pool).totalAssetSupply())
        );
        address[] memory tokens = IMultipleRewardDistributor(pool).activeRewardTokens();
        for (uint256 t = 0; t < tokens.length; ++t) {
            json = _serializeBalance(objectKey, string.concat(prefix, "holds_", vm.toString(tokens[t])), tokens[t], pool);
        }
        return json;
    }

    /// @dev Serialize into the JSON object `objectKey`, as `key`, `holder`'s balance of `token`.
    function _serializeBalance(
        string memory objectKey,
        string memory key,
        address token,
        address holder
    ) private returns (string memory) {
        return vm.serializeString(objectKey, key, vm.toString(IERC20(token).balanceOf(holder)));
    }

    /// @dev Read `market`'s settings with `settings` into `records` from index `at`: those of its minter, collateral
    ///      pool, leveraged pool, manager and genesis, each in the JSON object named `when` and the contract's key.
    /// @return keys Each contract's key, in that order.
    function _readSettings(
        MarketSettings settings,
        string memory when,
        Config_MinterMarket market,
        string[] memory records,
        uint256 at
    ) private returns (string[] memory keys) {
        HarborDeployer.StabilityPoolType collateral = HarborDeployer.StabilityPoolType.Collateral;
        HarborDeployer.StabilityPoolType leveraged = HarborDeployer.StabilityPoolType.Leveraged;
        keys = new string[](5);
        keys[0] = upgrade.minterKey(market);
        keys[1] = upgrade.stabilityPoolKey(market, collateral);
        keys[2] = upgrade.stabilityPoolKey(market, leveraged);
        keys[3] = upgrade.stabilityPoolManagerKey(market);
        keys[4] = upgrade.genesisKey(market);
        records[at] = settings.serializeMinter(string.concat(when, " ", keys[0]), upgrade, market);
        records[at + 1] = settings.serializePool(string.concat(when, " ", keys[1]), upgrade, market, collateral);
        records[at + 2] = settings.serializePool(string.concat(when, " ", keys[2]), upgrade, market, leveraged);
        records[at + 3] = settings.serializeManager(string.concat(when, " ", keys[3]), upgrade, market);
        records[at + 4] = settings.serializeGenesis(string.concat(when, " ", keys[4]), upgrade, market);
    }
}
