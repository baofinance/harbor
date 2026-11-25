// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {DeploymentSnapLib} from "@bao-test/snap/DeploymentSnapLib.sol";

import {EmptyMarketsForSecondGenesis} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {WhereTheBatchRan} from "@harbor-script/verify/WhereTheBatchRan.sol";
import {GoldEmptyingClaims, SilverEmptyingClaims} from "@harbor-script/verify/gold-silver-emptying/EmptyingClaims.sol";

/// @title EmptyMarketsForSecondGenesisGoldExecutedTest
/// @notice GOLD's markets after their batch, where it already ran: forked at the batch's first transaction, the state
///         before it, then the batch's transactions (`GOLD_EMPTYING_TRANSACTIONS`) replayed, and every change they make
///         claimed.
/// @dev Run with `lib/bao-base/run run-campaign-test script/verify/gold-silver-emptying-executed <log> --network <net>
///      [--local] --transactions GOLD_EMPTYING=<hash>[,<hash>...] --state <file>... --match-contract Gold` (README.md).
///      The script's run deployed the emptiers on the chain, and the state files it wrote name them, so the build
///      here deploys nothing.
contract EmptyMarketsForSecondGenesisGoldExecutedTest is GoldEmptyingClaims, WhereTheBatchRan {
    function _fork() internal override {
        _selectBeforeTheBatch(string.concat(_anchor(), "_EMPTYING"));
    }

    function _buildTheBatch(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory
    ) internal pure override returns (DeploymentSnapLib.Implementation[] memory) {
        return new DeploymentSnapLib.Implementation[](0);
    }

    function _runTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory) internal override {
        _replayTheBatch(string.concat(_anchor(), "_EMPTYING"));
    }
}

/// @title EmptyMarketsForSecondGenesisSilverExecutedTest
/// @notice SILVER's markets after their batch, where it already ran: forked at the batch's first transaction, then the
///         batch's transactions (`SILVER_EMPTYING_TRANSACTIONS`) replayed, and every change they make claimed.
contract EmptyMarketsForSecondGenesisSilverExecutedTest is SilverEmptyingClaims, WhereTheBatchRan {
    function _fork() internal override {
        _selectBeforeTheBatch(string.concat(_anchor(), "_EMPTYING"));
    }

    function _buildTheBatch(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory
    ) internal pure override returns (DeploymentSnapLib.Implementation[] memory) {
        return new DeploymentSnapLib.Implementation[](0);
    }

    function _runTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory) internal override {
        _replayTheBatch(string.concat(_anchor(), "_EMPTYING"));
    }
}
