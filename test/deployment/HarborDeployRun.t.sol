// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Vm} from "forge-std/Vm.sol";

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

import {IBaoFactory} from "@bao-factory/IBaoFactory.sol";
import {BaoTest} from "@bao-test/BaoTest.sol";
import {BaoForkTest} from "@bao-test/BaoForkTest.sol";
import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";
import {IBaoOwnable} from "@bao/interfaces/IBaoOwnable.sol";
import {IWrappedPriceOracle} from "@bao/interfaces/IWrappedPriceOracle.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";
import {HarborDeployRun} from "@harbor-script/src/HarborDeployRun.sol";
import {HarborTestDeployRun} from "@harbor-test/HarborTestDeployRun.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {MockWrappedPriceOracle} from "@harbor-test/mocks/MockWrappedPriceOracle.sol";
import {Deploy_ETH_Minter} from "@harbor-script/src/Deploy_ETH_Minter.sol";
import {ConfigPeg} from "@harbor-script/config/pegs/ConfigPeg.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {ConfigTokenNames} from "@harbor-script/config/ConfigTokenNames.sol";

/// @notice A deploy run carries its identity — actors, salt namespace, network — from construction, so several
///         independent runs can exist at once.
/// @dev This is what a test needing two deployments composes: two instances rather than one contract asked to
///      do two things. Every address asserted here resolves before anything is deployed, which is the property
///      the whole arrangement relies on — but it still needs the BaoFactory, since predicting an address is a
///      call into it rather than local arithmetic. No fork: the factory is deployed locally.
contract HarborDeployRunTest is BaoTest, Deploy_ETH_Minter {
    address private constant RUN_OWNER = address(0x0117);
    address private constant RUN_TREASURY = address(0x7EA5);

    Config_MinterMarket private market;

    function setUp() public {
        _ensureBaoFactory();

        (, Config_MinterMarket[] memory mktConfigs) = createETHMintersConfig();
        market = mktConfigs[0];
    }

    /// Every identity value answers from the constructor, before any deploy call has run.
    function test_identityAnswersBeforeAnythingIsDeployed() public {
        HarborTestDeployRun run = new HarborTestDeployRun(
            RUN_OWNER,
            RUN_TREASURY,
            "run_identity",
            "mainnet",
            HarborTestDeployRun.Cut.Market
        );

        assertEq(run.owner(), RUN_OWNER, "owner");
        assertEq(run.treasury(), RUN_TREASURY, "treasury");
        assertEq(run.saltPrefix(), "run_identity", "salt prefix");
        assertEq(run.network(), "mainnet", "network");
        assertEq(uint8(run.cut()), uint8(HarborTestDeployRun.Cut.Market), "cut");

        assertNotEq(run.minterAddress(market), address(0), "a minter address resolves with nothing deployed");
    }

    /// The injected actors genuinely replace the production defaults rather than the base values leaking
    /// through, and they are distinct from each other — so a test can measure fees arriving at the treasury
    /// without that balance also being the owner's own holdings.
    function test_theRunsActorsReplaceTheProductionDefaults() public {
        HarborTestDeployRun run = new HarborTestDeployRun(
            RUN_OWNER,
            RUN_TREASURY,
            "run_actors",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );

        assertNotEq(run.owner(), owner(), "not the production multisig this test inherits");
        assertNotEq(run.owner(), run.treasury(), "owner and treasury are separately observable");
    }

    /// Two runs with different salt namespaces are independent deployments that cannot collide.
    function test_runsWithDifferentPrefixesResolveToDifferentContracts() public {
        HarborTestDeployRun first = new HarborTestDeployRun(
            RUN_OWNER,
            RUN_TREASURY,
            "run_first",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );
        HarborTestDeployRun second = new HarborTestDeployRun(
            RUN_OWNER,
            RUN_TREASURY,
            "run_second",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );

        assertNotEq(first.minterAddress(market), second.minterAddress(market), "minter");
        assertNotEq(first.peggedTokenAddress(market), second.peggedTokenAddress(market), "pegged token");
        assertNotEq(first.reservePoolAddress(market), second.reservePoolAddress(market), "reserve pool");
    }

    /// Unless told otherwise, a run looks for the price oracles under its own salt prefix, so runs under different
    /// prefixes look for different oracles.
    function test_aRunFindsTheOraclesUnderItsOwnPrefix() public {
        HarborTestDeployRun first = new HarborTestDeployRun(
            RUN_OWNER,
            RUN_TREASURY,
            "run_first",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );
        HarborTestDeployRun second = new HarborTestDeployRun(
            RUN_OWNER,
            RUN_TREASURY,
            "run_second",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );

        assertEq(first.oracleSaltPrefix(), "run_first", "the run's own prefix");
        assertNotEq(
            first.wrappedPriceOracleAddress(market),
            second.wrappedPriceOracleAddress(market),
            "each run's own oracle"
        );
    }

    /// A run told the oracles' salt prefix - a trial deploy beside the live one - finds each oracle exactly where a run
    /// under that prefix does, while its own contracts stay under its own prefix.
    function test_aRunGivenAnOracleSaltFindsTheOraclesThere() public {
        HarborTestDeployRun live = new HarborTestDeployRun(
            RUN_OWNER,
            RUN_TREASURY,
            "harbor_v1",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );
        HarborDeployRun trial = new HarborDeployRun(RUN_OWNER, RUN_TREASURY, "test_1.3", "harbor_v1", "mainnet");

        assertEq(trial.oracleSaltPrefix(), "harbor_v1", "the oracles' prefix");
        assertEq(trial.wrappedPriceOracleAddress(market), live.wrappedPriceOracleAddress(market), "the live oracle");
        assertNotEq(trial.minterAddress(market), live.minterAddress(market), "its own minter");
    }

    /// The mirror, and the one that matters for a shared peg: two runs SHARING a namespace resolve to the same
    /// contracts, so several minters can be stood up against one pegged token — each run its own instance,
    /// one peg between them.
    function test_runsSharingAPrefixResolveToTheSameContracts() public {
        HarborTestDeployRun first = new HarborTestDeployRun(
            RUN_OWNER,
            RUN_TREASURY,
            "run_shared",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );
        HarborTestDeployRun second = new HarborTestDeployRun(
            RUN_OWNER,
            RUN_TREASURY,
            "run_shared",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );

        assertEq(first.peggedTokenAddress(market), second.peggedTokenAddress(market), "one pegged token");
        assertEq(first.minterAddress(market), second.minterAddress(market), "one minter for one market");
    }
}

/// A composed run driven entirely from outside: construct it, tell it to deploy, read back what it built.
/// @dev The end-to-end composition path, and the reason `deploy` is public — an internal entry point can only
///      be reached by inheritance, which would leave a composed instance constructible but unusable. The run
///      registers ITSELF as the factory operator, so it deploys on its own account rather than the test's.
contract ComposedHarborDeployRunTest is BaoForkTest, HarborForkBlocks, Deploy_ETH_Minter {
    function test_aComposedRunDeploysOnItsOwnAccountAndHandsOver() public {
        forkMainnetWithBaoFactory(SHARED_FORK_BLOCK);

        address runOwner = makeAddr("composedRunOwner");
        HarborTestDeployRun run = new HarborTestDeployRun(
            runOwner,
            makeAddr("composedRunTreasury"),
            "composed",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );

        // The run registers ITSELF rather than the test doing it for the run: `ensureFactory` is public and
        // inlines the library, so `address(this)` inside it is the run.
        run.ensureFactory();

        (ConfigPeg peg, Config_MinterMarket[] memory mktConfigs) = createETHMintersConfig();
        Config_MinterMarket[] memory marketsToDeploy = new Config_MinterMarket[](1);
        marketsToDeploy[0] = mktConfigs[0];

        run.deploy(peg, mktConfigs, true, marketsToDeploy);

        address minter = run.minterAddress(mktConfigs[0]);
        assertGt(minter.code.length, 0, "the composed run deployed a minter");
        assertEq(IBaoOwnable(minter).owner(), runOwner, "and handed it to ITS owner, not the test's");
        assertNotEq(runOwner, owner(), "which is not the production multisig this test inherits");
    }
}

/// What a run reports about a market it deployed - its addresses - and the mock it stands in for the one dependency
/// it does not deploy, the price oracle.
/// @dev Forked, because the run deploys through the mainnet BaoFactory, as the composed test above does.
contract HarborDeployRunReportsTest is BaoForkTest, HarborForkBlocks, Deploy_ETH_Minter {
    HarborTestDeployRun private deployRun;
    Config_MinterMarket private config;

    function setUp() public {
        forkMainnetWithBaoFactory(SHARED_FORK_BLOCK);
        deployRun = new HarborTestDeployRun(
            makeAddr("reportsRunOwner"),
            makeAddr("reportsRunTreasury"),
            "reports",
            "mainnet",
            HarborTestDeployRun.Cut.Whole
        );
        deployRun.ensureFactory();

        (ConfigPeg peg, Config_MinterMarket[] memory mktConfigs) = createETHMintersConfig();
        config = mktConfigs[0];
        Config_MinterMarket[] memory marketsToDeploy = new Config_MinterMarket[](1);
        marketsToDeploy[0] = config;
        deployRun.deploy(peg, mktConfigs, true, marketsToDeploy);
    }

    /// @dev A run with the same markets in its configuration and a salt namespace of its own, which has deployed none.
    function _undeployedRun() private returns (HarborTestDeployRun) {
        return
            new HarborTestDeployRun(
                makeAddr("undeployedRunOwner"),
                makeAddr("undeployedRunTreasury"),
                "reports_undeployed",
                "mainnet",
                HarborTestDeployRun.Cut.Whole
            );
    }

    /// Each address the run reports belongs to the market it deployed, wired as the market uses it: the minter is the
    /// one deployed, the tokens and the oracle are that minter's own, each pool serves this minter, holds the pegged
    /// token and carries its own kind's name, and the manager serves this minter and these two pools.
    function test_deployedMarketAddresses_describesTheMarketTheRunDeployed() public {
        MarketAddresses memory addresses = deployRun.deployedMarketAddresses(config);

        assertEq(addresses.minter, deployRun.minterAddress(config), "the minter the run deployed");
        assertGt(addresses.minter.code.length, 0, "which is deployed");
        assertEq(addresses.pegged, IMinter(addresses.minter).PEGGED_TOKEN(), "the minter's pegged token");
        assertEq(addresses.leveraged, IMinter(addresses.minter).LEVERAGED_TOKEN(), "its leveraged token");
        assertEq(
            addresses.wrappedCollateral,
            IMinter(addresses.minter).WRAPPED_COLLATERAL_TOKEN(),
            "its wrapped collateral"
        );
        assertEq(addresses.oracle, IMinter(addresses.minter).priceOracle(), "the oracle it reads");

        ConfigTokenNames names = ConfigTokenNames(address(config));
        assertEq(IStabilityPool_v3(addresses.collateralPool).MINTER(), addresses.minter, "a pool of this minter");
        assertEq(IStabilityPool_v3(addresses.collateralPool).ASSET_TOKEN(), addresses.pegged, "a pool of pegged");
        assertEq(
            IERC20Metadata(addresses.collateralPool).name(),
            names.stabilityPoolCollateralName(),
            "named the collateral pool"
        );
        assertEq(IStabilityPool_v3(addresses.leveragedPool).MINTER(), addresses.minter, "a pool of this minter");
        assertEq(IStabilityPool_v3(addresses.leveragedPool).ASSET_TOKEN(), addresses.pegged, "a pool of pegged");
        assertEq(
            IERC20Metadata(addresses.leveragedPool).name(),
            names.stabilityPoolLeveragedName(),
            "named the leveraged pool"
        );

        assertEq(IStabilityPoolManager_v2(addresses.manager).MINTER(), addresses.minter, "the manager of this minter");
        address[] memory pools = IStabilityPoolManager_v2(addresses.manager).stabilityPools();
        assertEq(pools.length, 2, "and of two pools");
        assertTrue(
            (pools[0] == addresses.collateralPool && pools[1] == addresses.leveragedPool) ||
                (pools[0] == addresses.leveragedPool && pools[1] == addresses.collateralPool),
            "these two"
        );
    }

    /// Asked about a market it has not deployed, a run reverts, naming the minter it would have deployed.
    function test_deployedMarketAddresses_revertsOnAMarketNotYetDeployed() public {
        HarborTestDeployRun undeployed = _undeployedRun();
        address minter = undeployed.minterAddress(config);

        vm.expectRevert(abi.encodeWithSelector(HarborTestDeployRun.MinterNotDeployed.selector, minter));
        undeployed.deployedMarketAddresses(config);
    }

    /// The mock goes where the deployed minter reads its price and answers as a freshly constructed mock does - the
    /// same price and wrapped-to-underlying rate bands, and the same quote name, none of which `vm.etch` copies - and
    /// then answers what it is set to.
    function test_installMockPriceOracle_putsTheMockWhereTheMinterReads() public {
        address minter = deployRun.minterAddress(config);
        MockWrappedPriceOracle template = new MockWrappedPriceOracle();
        (uint256 minPrice, uint256 maxPrice, uint256 minRate, uint256 maxRate) = template.latestAnswer();

        address oracle = deployRun.installMockPriceOracle(config);

        assertEq(oracle, IMinter(minter).priceOracle(), "where the minter reads its price");
        (uint256 minPriceNow, uint256 maxPriceNow, uint256 minRateNow, uint256 maxRateNow) = IWrappedPriceOracle(oracle)
            .latestAnswer();
        assertEq(minPriceNow, minPrice, "the low end of the price band a new mock answers");
        assertEq(maxPriceNow, maxPrice, "the high end");
        assertEq(minRateNow, minRate, "the low end of the wrapped-to-underlying rate band");
        assertEq(maxRateNow, maxRate, "the high end");
        assertEq(MockWrappedPriceOracle(oracle).quoteName(), template.quoteName(), "and the quote name");

        MockWrappedPriceOracle(oracle).setLatestAnswer(1 ether, 2 ether);
        (minPriceNow, , minRateNow, ) = IWrappedPriceOracle(oracle).latestAnswer();
        assertEq(minPriceNow, 1 ether, "a price it is set to");
        assertEq(minRateNow, 2 ether, "and a wrapped-to-underlying rate");
    }

    /// Before its market is deployed there is no minter reading an oracle, and a mock put there first would hide the
    /// deploy's reference to a codeless address; the run reverts, naming the minter.
    function test_installMockPriceOracle_revertsOnAMarketNotYetDeployed() public {
        HarborTestDeployRun undeployed = _undeployedRun();
        address minter = undeployed.minterAddress(config);

        vm.expectRevert(abi.encodeWithSelector(HarborTestDeployRun.MinterNotDeployed.selector, minter));
        undeployed.installMockPriceOracle(config);
    }

    /// A minter wired to an oracle other than the one the run predicts would read none of what the mock is set to; the
    /// run reverts, naming the minter, where it reads, and where the run predicted.
    function test_installMockPriceOracle_revertsOnAMinterWiredToAnotherOracle() public {
        address minter = deployRun.minterAddress(config);
        address predicted = deployRun.wrappedPriceOracleAddress(config);
        address elsewhere = makeAddr("elsewhere");
        vm.mockCall(minter, abi.encodeCall(IMinter.priceOracle, ()), abi.encode(elsewhere));

        vm.expectRevert(
            abi.encodeWithSelector(HarborTestDeployRun.MinterReadsAnotherOracle.selector, minter, elsewhere, predicted)
        );
        deployRun.installMockPriceOracle(config);
    }
}

/// The cut a run is made with: each deploys exactly the contracts it names, where the run predicts them, and no others.
/// @dev Forked, deploying ETH::fxUSD through the mainnet BaoFactory as the composed test does. What a cut put down is
///      read from the factory's own `Deployed` events rather than from the run: a contract the run deployed without
///      naming it would never show through the run's address resolvers, and the factory reports everything it deploys.
contract HarborDeployRunCutsTest is BaoForkTest, HarborForkBlocks, Deploy_ETH_Minter {
    /// @dev A contract a cut should deploy, named for the failure that reports it missing.
    struct Expected {
        string name;
        address at;
    }

    ConfigPeg private peg;
    Config_MinterMarket[] private ethMarkets;
    Config_MinterMarket private market;

    function setUp() public {
        forkMainnetWithBaoFactory(SHARED_FORK_BLOCK);
        Config_MinterMarket[] memory mktConfigs;
        (peg, mktConfigs) = createETHMintersConfig();
        ethMarkets = mktConfigs;
        market = mktConfigs[0];
    }

    /// The minter's cut is the minter and what it is built from: the pegged and leveraged tokens and the reserve pool.
    function test_minterCut_deploysTheTokensTheReservePoolAndTheMinter() public {
        (HarborTestDeployRun run, address[] memory deployed) = _deployCut(HarborTestDeployRun.Cut.Minter);
        _assertDeployedExactly(deployed, _theMinterAndWhatItNeeds(run));
    }

    /// Genesis needs only the minter, so its cut adds Genesis and none of the stability pools or their manager.
    function test_minterAndGenesisCut_addsGenesisAndNoPool() public {
        (HarborTestDeployRun run, address[] memory deployed) = _deployCut(HarborTestDeployRun.Cut.MinterAndGenesis);
        _assertDeployedExactly(deployed, _and(_theMinterAndWhatItNeeds(run), "genesis", run.genesisAddress(market)));
    }

    /// The collateral pool's cut adds the stability pool that takes wrapped collateral.
    function test_collateralPoolCut_addsTheCollateralPool() public {
        (HarborTestDeployRun run, address[] memory deployed) = _deployCut(HarborTestDeployRun.Cut.CollateralPool);
        _assertDeployedExactly(deployed, _withTheCollateralPool(run));
    }

    /// Both pools' cut adds the one that takes the leveraged token.
    function test_bothPoolsCut_addsBothPools() public {
        (HarborTestDeployRun run, address[] memory deployed) = _deployCut(HarborTestDeployRun.Cut.BothPools);
        _assertDeployedExactly(deployed, _withBothPools(run));
    }

    /// The market's cut adds the manager that coordinates the two pools.
    function test_marketCut_addsTheManager() public {
        (HarborTestDeployRun run, address[] memory deployed) = _deployCut(HarborTestDeployRun.Cut.Market);
        _assertDeployedExactly(deployed, _withTheManager(run));
    }

    /// Production's deploy is the market and its genesis. Stated, not derived from the cuts, so that production's
    /// deploy growing a contract none of them names fails here, naming that contract's address.
    function test_wholeCut_isTheMarketAndGenesis() public {
        (HarborTestDeployRun run, address[] memory deployed) = _deployCut(HarborTestDeployRun.Cut.Whole);
        _assertDeployedExactly(deployed, _and(_withTheManager(run), "genesis", run.genesisAddress(market)));
    }

    /// @dev Deploys the market with a run made with `cut`, returning the run and every address the factory deployed to
    ///      while it ran.
    function _deployCut(
        HarborTestDeployRun.Cut cut
    ) private returns (HarborTestDeployRun run, address[] memory deployed) {
        run = new HarborTestDeployRun(makeAddr("cutsRunOwner"), makeAddr("cutsRunTreasury"), "cuts", "mainnet", cut);
        run.ensureFactory();
        Config_MinterMarket[] memory marketsToDeploy = new Config_MinterMarket[](1);
        marketsToDeploy[0] = market;

        vm.recordLogs();
        run.deploy(peg, ethMarkets, true, marketsToDeploy);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        address factory = run.baoFactory();
        uint256 count;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == factory && logs[i].topics[0] == IBaoFactory.Deployed.selector) {
                count++;
            }
        }
        deployed = new address[](count);
        count = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == factory && logs[i].topics[0] == IBaoFactory.Deployed.selector) {
                deployed[count] = address(uint160(uint256(logs[i].topics[1])));
                count++;
            }
        }
    }

    /// @dev What every cut deploys: the peg's pegged token, which each deploy here asks for, and the minter with what
    ///      it is built from.
    function _theMinterAndWhatItNeeds(HarborTestDeployRun run) private returns (Expected[] memory expected) {
        expected = new Expected[](4);
        expected[0] = Expected("pegged token", run.peggedTokenAddress(market));
        expected[1] = Expected("leveraged token", run.leveragedTokenAddress(market));
        expected[2] = Expected("reserve pool", run.reservePoolAddress(market));
        expected[3] = Expected("minter", run.minterAddress(market));
    }

    function _withTheCollateralPool(HarborTestDeployRun run) private returns (Expected[] memory) {
        return
            _and(
                _theMinterAndWhatItNeeds(run),
                "collateral pool",
                run.stabilityPoolAddress(market, StabilityPoolType.Collateral)
            );
    }

    function _withBothPools(HarborTestDeployRun run) private returns (Expected[] memory) {
        return
            _and(
                _withTheCollateralPool(run),
                "leveraged pool",
                run.stabilityPoolAddress(market, StabilityPoolType.Leveraged)
            );
    }

    function _withTheManager(HarborTestDeployRun run) private returns (Expected[] memory) {
        return _and(_withBothPools(run), "stability pool manager", run.stabilityPoolManagerAddress(market));
    }

    /// @dev `expected` with one more contract.
    function _and(
        Expected[] memory expected,
        string memory name,
        address at
    ) private pure returns (Expected[] memory more) {
        more = new Expected[](expected.length + 1);
        for (uint256 i = 0; i < expected.length; i++) {
            more[i] = expected[i];
        }
        more[expected.length] = Expected(name, at);
    }

    /// @dev The factory deployed every expected contract, and nothing else.
    function _assertDeployedExactly(address[] memory deployed, Expected[] memory expected) private pure {
        for (uint256 i = 0; i < expected.length; i++) {
            bool found = false;
            for (uint256 j = 0; j < deployed.length; j++) {
                if (deployed[j] == expected[i].at) {
                    found = true;
                }
            }
            assertTrue(found, string.concat("the cut deploys the ", expected[i].name));
        }
        for (uint256 j = 0; j < deployed.length; j++) {
            bool named = false;
            for (uint256 i = 0; i < expected.length; i++) {
                if (expected[i].at == deployed[j]) {
                    named = true;
                }
            }
            assertTrue(named, string.concat("and nothing else, but it deployed ", vm.toString(deployed[j])));
        }
    }
}
