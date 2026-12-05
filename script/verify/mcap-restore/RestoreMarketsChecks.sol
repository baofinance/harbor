// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Test} from "forge-std/Test.sol";
import {Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";

import {DeploymentCheckLib} from "@bao-script/snap/DeploymentCheckLib.sol";
import {NodeCheck} from "@bao-script/snap/NodeCheck.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {RestorePausedMarkets} from "@harbor-script/src/RestorePausedMarkets.sol";
import {RestoreMarketsRun} from "@harbor-script/src/RestoreMarketsRun.sol";

import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";
import {CheckNamesLib} from "@harbor-script/verify/CheckNamesLib.sol";
import {EmptyRelease12MarketChecks} from "@harbor-script/verify/EmptyRelease12MarketChecks.sol";

/// @title RestoreMarketsChecks
/// @notice What the checks of an anchor's restore share: the run that reads and builds the batch as the script does,
///         the fork the checks start on, and the anchor's markets.
/// @dev The checks start forked at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, where the anchor's markets are
///      paused: in CI (test/upgrade/RestorePausedMarkets.t.sol), which builds and executes the batch there in memory,
///      and in the batch's check on a node. The deploy's check starts on the node as the deploy left it. Each needs
///      archival access to mainnet at the capture's block and at the block before the managers' pause, which the
///      restore reads.
abstract contract RestoreMarketsChecks is Test, HarborForkBlocks {
    RestoreMarketsRun internal run;

    function setUp() public {
        _fork();
        run = new RestoreMarketsRun();
        vm.makePersistent(address(run));
    }

    /// @dev Select the fork the checks start on.
    function _fork() internal virtual {
        createSelectFork("mainnet", GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS);
    }

    /// @dev The anchor restored.
    function _anchor() internal pure virtual returns (string memory);

    /// @dev The anchor's markets, each a config object made here.
    function _markets() internal returns (Config_MinterMarket[] memory markets) {
        (, markets) = pegNamed(_anchor());
    }
}

/// @title MarketsRestoredChecks
/// @notice An anchor's paused markets after the batch that restores them: every minter, pool and manager on the
///         implementation it ran before the pause, a retail mint of either token refused, and a rebalance refused.
/// @dev Each check reads the restore on the fork the checks start on, then reaches the state after the batch
///      (`_afterTheRestore`): here by building and executing it in memory; in the batch's check on a node, by selecting
///      the node just after its execution.
abstract contract MarketsRestoredChecks is RestoreMarketsChecks, EmptyRelease12MarketChecks {
    /// @dev Reach the state after the batch from the fork the checks start on: here, by queueing the batch as the script
    ///      does, then executing it as the multisig executes it.
    function _afterTheRestore(RestorePausedMarkets.ContractRestore[] memory restores) internal virtual {
        run.restore(_anchor(), restores);
    }

    /// @dev The anchor's markets and their restore read on the fork the checks start on, then the state after the
    ///      batch selected.
    function _restored()
        internal
        returns (Config_MinterMarket[] memory markets, RestorePausedMarkets.ContractRestore[] memory restores)
    {
        markets = _markets();
        restores = run.read(markets);
        _afterTheRestore(restores);
    }

    // Every minter, pool and manager of the anchor's markets runs, after the batch, the implementation it ran before
    // the pause, as the read found them: the minters and pools at the capture, the managers before their own pause.
    function test_restoresEveryContractsImplementationBeforeThePause() public {
        (Config_MinterMarket[] memory markets, RestorePausedMarkets.ContractRestore[] memory restores) = _restored();

        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(markets[i]);
            assertEq(Upgrades.getImplementationAddress(a.minter), restores[4 * i].implementation, "the minter");
            assertEq(
                Upgrades.getImplementationAddress(a.collateralPool),
                restores[4 * i + 1].implementation,
                "the collateral pool"
            );
            assertEq(
                Upgrades.getImplementationAddress(a.leveragedPool),
                restores[4 * i + 2].implementation,
                "the leveraged pool"
            );
            assertEq(Upgrades.getImplementationAddress(a.manager), restores[4 * i + 3].implementation, "the manager");
        }
    }

    // A retail mint of either token on each restored market is refused (`_assertRefusesARetailMint`).
    function test_refusesARetailMintOfEitherToken() public {
        (Config_MinterMarket[] memory markets, ) = _restored();

        for (uint256 i = 0; i < markets.length; ++i) {
            _assertRefusesARetailMint(run.marketAddresses(markets[i]));
        }
    }

    // A rebalance of each restored market is refused (`_assertRefusesARebalance`).
    function test_refusesARebalance() public {
        (Config_MinterMarket[] memory markets, ) = _restored();

        for (uint256 i = 0; i < markets.length; ++i) {
            _assertRefusesARebalance(run.marketAddresses(markets[i]));
        }
    }
}

/// @title RestoreMarketsNodeChecks
/// @notice What the checks of an anchor's restore read on a node share: the anchor's contracts, read at the multisig's
///         address beside those the check finds.
/// @dev Each check reads the node and mainnet at `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE`, the markets as the pause left
///      them and as the deploy and the batch find them. Each passes a restore of what a proxy ran at
///      `MANAGERS_BEFORE_THEIR_PAUSE`, where every minter, pool and manager runs its release 1.2 implementation. The
///      runner compares the changes between the two with the file the reviewer approved beside the check.
abstract contract RestoreMarketsNodeChecks is RestoreMarketsChecks, NodeCheck {
    /// @dev The check of the proxies under the anchor's key, with the names `CheckNamesLib` gives the anchor's markets,
    ///      its readings in a folder named after the anchor.
    function _pointCheck() internal returns (DeploymentCheckLib.PointCheck memory) {
        address[] memory known = new address[](1);
        known[0] = run.owner();
        return
            DeploymentCheckLib.PointCheck({
                listing: _listing(),
                prefix: string.concat(_anchor(), "::"),
                known: known,
                named: CheckNamesLib.named(run, _markets()),
                folder: string.concat(_checksFolder(), "/", _anchor())
            });
    }
}

/// @title RestoreMarketsDeployChecks
/// @notice An anchor's restore saved, read on the node as the deploy left it: the anchor's contracts for approval, and
///         the markets as the batch expects them. The script deploys nothing.
/// @dev verify-script runs `RestoreMarkets_<ANCHOR>_mainnet_Deploy`.
abstract contract RestoreMarketsDeployChecks is RestoreMarketsNodeChecks {
    function _fork() internal override {
        selectTheDeployBlock();
    }

    // The anchor's contracts, read at `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE` and as the deploy left the node, for the
    // runner to compare with the approved file. Each implementation the batch installs is the one its proxy ran at
    // `MANAGERS_BEFORE_THEIR_PAUSE`, or the build's code of its type.
    function test_readsTheAnchorsContracts() public {
        checkTheDeploy(_pointCheck(), MANAGERS_BEFORE_THEIR_PAUSE, ALL_MARKETS_PAUSED_FOR_V3_UPGRADE);
    }

    // The read the batch is built from passes there: a restore of each minter, pool and manager, each on the
    // pauser there.
    function test_findsTheMarketsAsTheBatchExpects() public {
        Config_MinterMarket[] memory markets = _markets();
        assertEq(run.read(markets).length, 4 * markets.length, "a restore of each paused contract");
    }
}

/// @title RestoreMarketsBatchChecks
/// @notice An anchor's restore executed, read on the node just after the batch's execution: the end state
///         (`MarketsRestoredChecks`), and the anchor's contracts with the execution's transfers, role updates and
///         ether, for the runner to compare with the approved file.
/// @dev verify-batch runs `RestoreMarkets_<ANCHOR>_mainnet_Batch`. Each check starts at
///      `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, where it reads the restore, then selects the node just after
///      the batch's execution.
abstract contract RestoreMarketsBatchChecks is MarketsRestoredChecks, RestoreMarketsNodeChecks {
    /// @dev The state after the batch: the node just after its execution.
    function _afterTheRestore(RestorePausedMarkets.ContractRestore[] memory) internal override {
        selectAfterTheBatch();
    }

    // The anchor's contracts, read at `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE`, the state the batch found, and just after
    // the batch's execution, with each slot the execution wrote, for the runner to compare with the approved file. Each
    // implementation the batch installs is the one its proxy ran at `MANAGERS_BEFORE_THEIR_PAUSE`, or the build's code,
    // as the deploy check finds it; the execution replayed leaves each slot it wrote as the node holds it.
    function test_readsTheAnchorsContracts() public {
        checkTheBatch(_pointCheck(), MANAGERS_BEFORE_THEIR_PAUSE, ALL_MARKETS_PAUSED_FOR_V3_UPGRADE);
    }
}
