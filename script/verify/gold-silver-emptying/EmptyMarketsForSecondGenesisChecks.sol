// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Test, console} from "forge-std/Test.sol";
import {Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {HarborPauser_v1} from "@bao/HarborPauser_v1.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {IStabilityPool} from "@harbor/interfaces/IStabilityPool.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {AnchorEmptyingRun} from "@harbor-script/src/AnchorEmptyingRun.sol";
import {EmptyMarketsForSecondGenesis, TakenSail} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {goldMarkets, silverMarkets} from "@harbor-script/src/GoldSilverMarkets.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {pauserNamed} from "@harbor-script/src/Pausers.sol";

import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";
import {EmptyRelease12MarketChecks} from "@harbor-script/verify/EmptyRelease12MarketChecks.sol";

/// @title EmptyMarketsForSecondGenesisChecks
/// @notice What the checks of GOLD's and SILVER's emptying share: the run that reads and builds the batch as the
///         scripts do, the fork the checks start on, and the reads.
/// @dev The checks start forked at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`: in CI (test/upgrade/EmptyMarketsForSecondGenesis.t.sol),
///      which builds and executes the batch there in memory, and in the batch's check on a node
///      (script/verify/gold-silver-emptying/), which compares the node with that block. The deploy's check starts on
///      the node as the deploy left it. Each needs archival access to mainnet at the capture's block, which the
///      emptying reads.
abstract contract EmptyMarketsForSecondGenesisChecks is Test, HarborForkBlocks {
    /// @dev The pauser the emptied contracts are left on, by its type.
    string internal constant PAUSER_TYPE = "BaoPauser_v1";

    /// @dev What the pauser reverts every call with.
    string internal constant PAUSED_MESSAGE = "Contract is paused and all functions are disabled";

    /// @dev The genesis contracts' ERC-7201 namespace: the shares' mapping, then the totals recorded at the end - the
    ///      shares, the pegged and the leveraged.
    uint256 internal constant GENESIS_NAMESPACE =
        uint256(keccak256(abi.encode(uint256(keccak256("bao.storage.Genesis")) - 1)) & ~bytes32(uint256(0xff)));

    AnchorEmptyingRun internal run;
    address internal pauser;

    function setUp() public {
        _fork();
        run = new AnchorEmptyingRun();
        vm.makePersistent(address(run));
        pauser = pauserNamed("mainnet", PAUSER_TYPE);
    }

    /// @dev Select the fork the checks start on.
    function _fork() internal virtual {
        createSelectFork("mainnet", GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS);
    }

    /// @dev The anchor checked.
    function _anchor() internal pure virtual returns (string memory);

    /// @dev The read of `anchor`'s emptying, with each payment it found logged.
    function _read(
        string memory anchor
    ) internal returns (EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input) {
        (Config_MinterMarket[] memory markets, address[][] memory depositors, TakenSail[][] memory taken) = keccak256(
            bytes(anchor)
        ) == keccak256("GOLD")
            ? goldMarkets()
            : silverMarkets();
        input = run.read(anchor, markets, depositors, taken);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            for (uint256 p = 0; p < input.markets[i].payments.length; ++p) {
                console.log(
                    string.concat(
                        run.minterKey(input.markets[i].market),
                        " pays ",
                        vm.toString(input.markets[i].payments[p].receiver),
                        " ",
                        vm.toString(input.markets[i].payments[p].amount)
                    )
                );
            }
        }
    }

    /// @dev What the anchor's minters and pools hold of `token`.
    function _wrappedHeld(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input,
        address token
    ) internal returns (uint256 held) {
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            held +=
                IERC20(token).balanceOf(a.minter) +
                IERC20(token).balanceOf(a.collateralPool) +
                IERC20(token).balanceOf(a.leveragedPool);
        }
    }

    /// @dev Put `proxy` back on `implementation`, as the multisig, so its views answer.
    function _backOn(address proxy, address implementation) internal {
        vm.startPrank(run.owner());
        UUPSUpgradeable(proxy).upgradeToAndCall(implementation, "");
        vm.stopPrank();
    }

    /// @dev `proxy` runs the pauser, and refuses a call.
    function _assertPaused(address proxy) internal {
        assertEq(Upgrades.getImplementationAddress(proxy), pauser, "runs the pauser");
        vm.expectRevert(abi.encodeWithSelector(HarborPauser_v1.Paused.selector, PAUSED_MESSAGE));
        IStabilityPool(proxy).totalAssetSupply();
    }
}

/// @title AnchorEmptiedChecks
/// @notice An anchor's paused markets after the batch that empties them: every supply, count and record at zero, each
///         holding taken gone from its holder, every pool empty by the v3 upgrade's test, every genesis as one before
///         its first deposit, every contract on the implementation it ran before the pause, a retail mint of either
///         token refused, and a rebalance refused.
/// @dev Each check reads the emptying on the fork the checks start on, then reaches the state after the batch
///      (`_afterTheBatch`): here by building and executing it in memory; in the batch's check on a node, by selecting
///      the node just after its execution.
abstract contract AnchorEmptiedChecks is EmptyMarketsForSecondGenesisChecks, EmptyRelease12MarketChecks {
    /// @dev Reach the state after the batch from the fork the checks start on: here, by building the batch as the
    ///      script builds it, deploying the emptiers on the fork, then executing it as the multisig executes it.
    function _afterTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input) internal virtual {
        run.build(input);
        run.execute(input.anchor);
    }

    /// @dev The anchor's emptying read on the fork the checks start on, then the state after the batch selected.
    function _emptied() internal returns (EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input) {
        input = _read(_anchor());
        _afterTheBatch(input);
    }

    function _assertPoolEmpty(address pool) internal view {
        assertEq(IStabilityPool(pool).totalAssetSupply(), 0, "the pool's supply");
        address[] memory tokens = IMultipleRewardDistributor(pool).activeRewardTokens();
        for (uint256 t = 0; t < tokens.length; ++t) {
            (uint256 lastUpdate, uint256 finishAt, uint256 rate, uint256 queued) = IMultipleRewardDistributor(pool)
                .rewardData(tokens[t]);
            assertEq(lastUpdate + finishAt + rate + queued, 0, "a reward stream record");
        }
    }

    // After the batch no anchor token or leveraged token of the anchor's markets is outstanding, and each minter counts
    // and records nothing.
    function test_leavesEverySupplyCountAndRecordAtZero() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        assertEq(IERC20(run.marketAddresses(input.markets[0].market).pegged).totalSupply(), 0, "the anchor's supply");
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            assertEq(IERC20(a.leveraged).totalSupply(), 0, "a leveraged supply");
            assertEq(IMinter(a.minter).peggedTokenBalance(), 0, "the minter's pegged count");
            assertEq(IMinter(a.minter).collateralTokenBalance(), 0, "the minter's backing record");
        }
    }

    // Each holding of a leveraged token the batch takes is gone from its holder, and the token is back on its own
    // implementation.
    function test_takesEachListedHolding() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            for (uint256 t = 0; t < input.markets[i].takenSails.length; ++t) {
                assertGt(input.markets[i].takenAmounts[t], 0, "the holder held the leveraged token");
                assertEq(
                    IERC20(a.leveraged).balanceOf(input.markets[i].takenSails[t].holder),
                    0,
                    "the holding is taken"
                );
            }
            if (input.markets[i].takenSails.length > 0) {
                assertEq(
                    Upgrades.getImplementationAddress(a.leveraged),
                    input.markets[i].leveragedTokenImplementation,
                    "the leveraged token is back on its implementation"
                );
            }
        }
    }

    // Each pool has no supply and every reward stream record zero: the pool the v2 to v3 upgrade takes directly.
    function test_leavesEveryPoolEmptyByTheV3ToolsTest() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            _assertPoolEmpty(a.collateralPool);
            _assertPoolEmpty(a.leveragedPool);
        }
    }

    // Each genesis is left with the records of a genesis before its first deposit: not ended, no share for any
    // depositor who had not claimed, and the totals recorded at an end zero - read from its namespace, as the genesis
    // exposes them only through `claimable`, which an unended genesis refuses.
    function test_leavesEveryGenesisAsBeforeItsFirstDeposit() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            address genesis = run.genesisAddress(input.markets[i].market);
            assertFalse(IGenesis(genesis).genesisIsEnded(), "the genesis has not ended");
            for (uint256 d = 0; d < input.markets[i].genesisDepositors.length; ++d) {
                assertEq(IGenesis(genesis).balanceOf(input.markets[i].genesisDepositors[d]), 0, "a depositor's share");
            }
            for (uint256 field = 1; field <= 3; ++field) {
                assertEq(
                    vm.load(genesis, bytes32(GENESIS_NAMESPACE + field)),
                    bytes32(0),
                    "a total recorded at the end"
                );
            }
        }
    }

    // Every minter, pool, manager and genesis of the anchor's markets runs, after the batch, the implementation it ran
    // before the pause, as the read found them: the minters and pools at the capture, the managers before their own
    // pause.
    function test_restoresEveryContractsImplementationBeforeThePause() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            EmptyMarketsForSecondGenesis.MarketEmptyingInput memory market = input.markets[i];
            MarketAddresses memory a = run.marketAddresses(market.market);
            assertEq(Upgrades.getImplementationAddress(a.minter), market.minterImplementation, "the minter");
            assertEq(
                Upgrades.getImplementationAddress(a.collateralPool),
                market.collateralPoolImplementation,
                "the collateral pool"
            );
            assertEq(
                Upgrades.getImplementationAddress(a.leveragedPool),
                market.leveragedPoolImplementation,
                "the leveraged pool"
            );
            assertEq(Upgrades.getImplementationAddress(a.manager), market.managerImplementation, "the manager");
            assertEq(
                Upgrades.getImplementationAddress(run.genesisAddress(market.market)),
                market.genesisImplementation,
                "the genesis"
            );
        }
    }

    // A retail mint of either token on each emptied market is refused (`_assertRefusesARetailMint`).
    function test_refusesARetailMintOfEitherToken() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            _assertRefusesARetailMint(run.marketAddresses(input.markets[i].market));
        }
    }

    // A rebalance of each emptied market is refused (`_assertRefusesARebalance`).
    function test_refusesARebalance() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            _assertRefusesARebalance(run.marketAddresses(input.markets[i].market));
        }
    }
}
