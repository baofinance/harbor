// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";

import {IHarborFixedOwnable} from "@bao/interfaces/IHarborFixedOwnable.sol";
import {DeployedCodeLib} from "@bao-script/snap/DeployedCodeLib.sol";
import {DeploymentCheckLib} from "@bao-script/snap/DeploymentCheckLib.sol";
import {DeploymentSnapLib} from "@bao-script/snap/DeploymentSnapLib.sol";
import {NodeCheck} from "@bao-script/snap/NodeCheck.sol";

import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {EmptyMarketsForSecondGenesis} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {CheckNamesLib} from "@harbor-script/verify/CheckNamesLib.sol";

import {
    AnchorEmptiedChecks,
    EmptyMarketsForSecondGenesisChecks
} from "@harbor-script/verify/gold-silver-emptying/EmptyMarketsForSecondGenesisChecks.sol";

/// @title AnchorEmptyingNodeChecks
/// @notice What the checks of an anchor's emptying read on a node share: the anchor's contracts, and the addresses
///         their entries are read at.
/// @dev Each check reads the node and a block of mainnet: the deploy's `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE`, the
///      markets as the pause left them and the deploy finds them; the batch's `MANAGERS_BEFORE_THEIR_PAUSE`, where
///      every minter, pool and manager runs its release 1.2 implementation and answers. Each passes a restore of what a
///      proxy ran at `MANAGERS_BEFORE_THEIR_PAUSE`. The runner compares the changes between the two with the file the
///      reviewer approved beside the check. The read the batch is built from is made again where a check starts
///      (`_read`), as the script made it.
abstract contract AnchorEmptyingNodeChecks is EmptyMarketsForSecondGenesisChecks, NodeCheck {
    /// @dev The check of the proxies under the anchor's key, read at `_known`'s addresses, with the names
    ///      `CheckNamesLib` gives the anchor's markets, its readings in a folder named after the anchor.
    function _pointCheck(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input
    ) internal returns (DeploymentCheckLib.PointCheck memory) {
        (, Config_MinterMarket[] memory markets) = pegNamed(_anchor());
        return
            DeploymentCheckLib.PointCheck({
                listing: _listing(),
                prefix: string.concat(_anchor(), "::"),
                known: _known(input),
                named: CheckNamesLib.named(run, markets),
                folder: string.concat(_checksFolder(), "/", _anchor())
            });
    }

    /// @dev The addresses the anchor's mapping entries are read at, beside its contracts' own and those their views
    ///      return: the multisig, each genesis's depositors, each pool's holders and reward tokens, and each holder whose
    ///      leveraged token is taken. A check reads an entry only at an address it names.
    function _known(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input
    ) internal returns (address[] memory known) {
        known = new address[](1);
        known[0] = run.owner();
        for (uint256 i = 0; i < input.markets.length; ++i) {
            EmptyMarketsForSecondGenesis.MarketEmptyingInput memory market = input.markets[i];
            MarketAddresses memory a = run.marketAddresses(market.market);
            known = DeploymentSnapLib.union(known, market.genesisDepositors);
            known = DeploymentSnapLib.union(known, market.collateralPoolHolders);
            known = DeploymentSnapLib.union(known, market.leveragedPoolHolders);
            known = DeploymentSnapLib.union(
                known,
                _rewardTokens(a.collateralPool, market.collateralPoolImplementation)
            );
            known = DeploymentSnapLib.union(known, _rewardTokens(a.leveragedPool, market.leveragedPoolImplementation));
            for (uint256 t = 0; t < market.takenSails.length; ++t) {
                address[] memory holder = new address[](1);
                holder[0] = market.takenSails[t].holder;
                known = DeploymentSnapLib.union(known, holder);
            }
        }
    }

    /// @dev The reward tokens `pool` streams, asked of its StabilityPool_v2 `implementation` in a snapshot reverted
    ///      after: a pool on the pauser answers no view.
    function _rewardTokens(address pool, address implementation) internal returns (address[] memory tokens) {
        uint256 snapshot = vm.snapshotState();
        _backOn(pool, implementation);
        tokens = IMultipleRewardDistributor(pool).activeRewardTokens();
        vm.revertToState(snapshot);
    }
}

/// @title AnchorEmptyingDeployChecks
/// @notice An anchor's emptying deployed, read on the node as the deploy left it: what the batch installs is in place,
///         and the markets are as the batch expects them.
/// @dev verify-script runs `EmptyMarkets_<ANCHOR>_mainnet_Deploy` (README.md).
abstract contract AnchorEmptyingDeployChecks is AnchorEmptyingNodeChecks {
    function _fork() internal override {
        selectTheDeployBlock();
    }

    // The anchor's contracts, read at `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE` and as the deploy left the node, for the
    // runner to compare with the approved file: the deploy writes none of them. Each implementation the batch installs
    // is the build's code of its type, but a manager's restore: the implementation it ran at
    // `MANAGERS_BEFORE_THEIR_PAUSE`.
    function test_readsTheAnchorsContracts() public {
        checkTheDeploy(_pointCheck(_read(_anchor())), MANAGERS_BEFORE_THEIR_PAUSE, ALL_MARKETS_PAUSED_FOR_V3_UPGRADE);
    }

    // The batch installs the three emptiers, and the burner where it takes a holding, in the order its calls first
    // install them. Each is owned by the multisig, which executes the batch: an emptier refuses any other caller. Then
    // it installs each manager's implementation before the pause, as the read found it, in the markets' order.
    function test_installsTheEmptiersAndRestoresTheManagers() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read(_anchor());
        bool takes;
        for (uint256 i = 0; i < input.markets.length; ++i) {
            takes = takes || input.markets[i].takenSails.length != 0;
        }
        string[] memory expected = new string[](takes ? 4 : 3);
        uint256 count;
        expected[count++] = "Genesis_v1_Emptier";
        if (takes) {
            expected[count++] = "MintableBurnableERC20_v1_Burner";
        }
        expected[count++] = "StabilityPool_v2_Emptier";
        expected[count++] = "Minter_v2_Emptier";

        DeploymentSnapLib.Listing memory listing = DeploymentSnapLib.parse(_listing());
        address[] memory installed = DeployedCodeLib.installed(_batch());
        assertEq(installed.length, expected.length + input.markets.length, "the implementations the batch installs");
        for (uint256 i = 0; i < expected.length; ++i) {
            (bool named, string memory contractType) = DeploymentSnapLib.typeOf(listing, installed[i]);
            assertTrue(named, "the listing names it");
            assertEq(contractType, expected[i], "its type");
            assertEq(IHarborFixedOwnable(installed[i]).owner(), run.owner(), "its owner");
        }
        for (uint256 i = 0; i < input.markets.length; ++i) {
            assertEq(installed[expected.length + i], input.markets[i].managerImplementation, "a manager's restore");
        }
    }

    // The anchor's markets are as the batch expects them there. Each minter, pool and manager is on the pauser,
    // and each genesis on the Genesis_v1 the read names. The read the batch is built from passes there: each genesis
    // and pool holds what it held at the capture, every token of the anchor is held by its contracts or the multisig,
    // and each holder whose leveraged token is taken holds some.
    function test_findsTheMarketsAsTheBatchExpects() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read(_anchor());

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            _assertPaused(a.minter);
            _assertPaused(a.collateralPool);
            _assertPaused(a.leveragedPool);
            _assertPaused(a.manager);
            assertEq(
                Upgrades.getImplementationAddress(run.genesisAddress(input.markets[i].market)),
                input.markets[i].genesisImplementation,
                "the genesis runs its Genesis_v1"
            );
        }
    }
}

/// @title AnchorEmptyingBatchChecks
/// @notice An anchor's emptying executed, read on the node just after the batch's execution: the end state
///         (`AnchorEmptiedChecks`), and the anchor's contracts with the execution's transfers, role updates and ether,
///         for the runner to compare with the approved file.
/// @dev verify-batch runs `EmptyMarkets_<ANCHOR>_mainnet_Batch` (README.md). Each check starts at
///      `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, where it reads the emptying, then selects the node just after
///      the batch's execution.
abstract contract AnchorEmptyingBatchChecks is AnchorEmptiedChecks, AnchorEmptyingNodeChecks {
    /// @dev The state after the batch: the node just after its execution.
    function _afterTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory) internal override {
        selectAfterTheBatch();
    }

    // The anchor's contracts, read at `MANAGERS_BEFORE_THEIR_PAUSE` and just after the batch's execution, with each
    // slot the execution wrote, for the runner to compare with the approved file. Each implementation the batch
    // installs is the build's code, but a manager's restore, as the deploy check finds it. The execution, replayed,
    // writes each slot as the node holds it.
    function test_readsTheAnchorsContracts() public {
        checkTheBatch(_pointCheck(_read(_anchor())), MANAGERS_BEFORE_THEIR_PAUSE, MANAGERS_BEFORE_THEIR_PAUSE);
    }
}
