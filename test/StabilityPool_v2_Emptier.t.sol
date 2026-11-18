// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC5313} from "@openzeppelin/contracts/interfaces/IERC5313.sol";

import {HarborPauser_v1} from "@bao/HarborPauser_v1.sol";
import {IHarborFixedOwnable} from "@bao/interfaces/IHarborFixedOwnable.sol";

import {IStabilityPool} from "@harbor/interfaces/IStabilityPool.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {DecrementalFloatingPoint} from "@harbor/math/DecrementalFloatingPoint.sol";
import {StabilityPool_v3} from "@harbor/minter/StabilityPool_v3.sol";

import {IStabilityPool_v2_Emptier} from "@harbor-script/EmptyMarket_v2/IStabilityPool_v2_Emptier.sol";
import {StabilityPool_v2_Emptier} from "@harbor-script/EmptyMarket_v2/StabilityPool_v2_Emptier.sol";

import {TestStabilityPoolV2SetUp} from "@harbor-test/harness/StabilityPoolV2SetUp.sol";

/// @title StabilityPool_v2_EmptierTest
/// @notice A paused StabilityPool_v2 emptied for a second genesis: what `StabilityPool_v2_Emptier.emptyAndPause`
///         sends, deletes and records, what it refuses, and that it leaves the pool paused, in the state the v2 to v3
///         upgrade takes directly. The pool is the suites' hand-built StabilityPool_v2, the version the mainnet pools
///         ran before their pause, its state made through v2's own functions.
contract StabilityPool_v2_EmptierTest is TestStabilityPoolV2SetUp {
    /// @dev Each deposit here. Its size is free above the pool's minimum deposit, every comparison being an equality.
    uint256 internal constant DEPOSIT = 10 ether;

    /// @dev What each liquidation here pays the pool, in wrapped collateral.
    uint256 internal constant LIQUIDATION_PROCEEDS = 1 ether;

    /// @dev What the pauser reverts every call with.
    string internal constant PAUSED_MESSAGE = "Contract is paused and all functions are disabled";

    address internal pauser;
    address internal multisig;
    address internal emptier;
    /// @dev The StabilityPool_v2 implementation the pool ran before its pause.
    address internal stabilityPoolV2;
    address internal assetReceiver;

    function setUp() public override {
        super.setUp();
        pauser = address(new HarborPauser_v1());
        multisig = IERC5313(pauser).owner();
        emptier = address(new StabilityPool_v2_Emptier(multisig));
        stabilityPoolV2 = Upgrades.getImplementationAddress(stabilityPoolCollateral);
        assetReceiver = makeAddr("assetReceiver");
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Helpers
    // ═══════════════════════════════════════════════════════════════════════

    /// @dev Pause the pool, as the mainnet pools are: its owner upgrades it to the pauser.
    function _pause() internal {
        vm.startPrank(owner());
        UUPSUpgradeable(stabilityPoolCollateral).upgradeToAndCall(pauser, "");
        vm.stopPrank();
    }

    function _emptyCall(address[] memory holders) internal view returns (bytes memory) {
        return
            abi.encodeCall(IStabilityPool_v2_Emptier.emptyAndPause, (stabilityPoolV2, holders, assetReceiver, pauser));
    }

    /// @dev Empty the pool as the batch does: the multisig upgrades it from the pauser to the emptier, running
    ///      `emptyAndPause` there.
    function _empty(address[] memory holders) internal {
        bytes memory call = _emptyCall(holders);
        vm.startPrank(multisig);
        UUPSUpgradeable(stabilityPoolCollateral).upgradeToAndCall(emptier, call);
        vm.stopPrank();
    }

    /// @dev Put the pool back on its StabilityPool_v2 implementation, as the multisig, so its views answer.
    function _backOnStabilityPool_v2() internal {
        vm.startPrank(multisig);
        UUPSUpgradeable(stabilityPoolCollateral).upgradeToAndCall(stabilityPoolV2, "");
        vm.stopPrank();
    }

    function _list() internal pure returns (address[] memory holders) {
        holders = new address[](0);
    }

    function _list(address a) internal pure returns (address[] memory holders) {
        holders = new address[](1);
        holders[0] = a;
    }

    function _list(address a, address b) internal pure returns (address[] memory holders) {
        holders = new address[](2);
        holders[0] = a;
        holders[1] = b;
    }

    /// @dev The number of records in the supply's history: v2 exposes each record, not their count, and a record the
    ///      history does not hold reads a timestamp of zero.
    function _historyLength() internal view returns (uint256 length) {
        (uint40 atDay, ) = IStabilityPool(stabilityPoolCollateral).totalAssetSupplyHistory(0);
        while (atDay != 0) {
            ++length;
            (atDay, ) = IStabilityPool(stabilityPoolCollateral).totalAssetSupplyHistory(length);
        }
    }

    /// @dev The first slot of the pool's ERC-7201 namespace, derived from the namespace's name.
    function _namespaceSlot() internal pure returns (uint256) {
        return
            uint256(
                keccak256(abi.encode(uint256(keccak256("bao.storage.StabilityPool")) - 1)) & ~bytes32(uint256(0xff))
            );
    }

    /// @dev The supply's loss product, which v2 exposes through no view: the low 128 bits of the namespace's first
    ///      slot, where the supply's two-slot record starts.
    function _supplyLossProduct() internal view returns (uint128) {
        return uint128(uint256(vm.load(stabilityPoolCollateral, bytes32(_namespaceSlot()))));
    }

    /// @dev The pool, back on v2, has no supply, no loss error, and nothing for any of `holders`.
    function _assertEmpty(address[] memory holders) internal view {
        assertEq(IStabilityPool(stabilityPoolCollateral).totalAssetSupply(), 0, "the supply");
        assertEq(IStabilityPool(stabilityPoolCollateral).lastAssetLossError(), 0, "the loss error");
        for (uint256 h = 0; h < holders.length; ++h) {
            assertEq(IStabilityPool(stabilityPoolCollateral).assetBalanceOf(holders[h]), 0, "the holder's balance");
            (uint64 start, uint64 end) = IStabilityPool(stabilityPoolCollateral).getWithdrawalRequest(holders[h]);
            assertEq(start, 0, "the holder's withdrawal request start");
            assertEq(end, 0, "the holder's withdrawal request end");
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Tests
    // ═══════════════════════════════════════════════════════════════════════

    // A pool nobody holds, with only a reward in it, is emptied with no holder listed.
    function test_emptyAndPause_withNoHolder_emptiesThePool() public {
        _depositReward(steam, 1 ether);
        _pause();

        _empty(_list());

        _backOnStabilityPool_v2();
        _assertEmpty(_list());
    }

    // A pool one holder holds, as a mainnet pool holds its floor, is emptied with that holder listed.
    function test_emptyAndPause_withOneHolder_emptiesThePool() public {
        _deposit(user1, DEPOSIT);
        assertEq(IStabilityPool(stabilityPoolCollateral).assetBalanceOf(user1), DEPOSIT, "the holder before");
        _pause();

        _empty(_list(user1));

        _backOnStabilityPool_v2();
        _assertEmpty(_list(user1));
    }

    // A pool two holders hold, one of them with a withdrawal requested, is emptied with both listed.
    function test_emptyAndPause_withTwoHolders_emptiesThePool() public {
        _deposit(user1, DEPOSIT);
        _deposit(user2, 2 * DEPOSIT);
        vm.startPrank(user1);
        IStabilityPool(stabilityPoolCollateral).requestWithdrawal();
        vm.stopPrank();
        (uint64 start, ) = IStabilityPool(stabilityPoolCollateral).getWithdrawalRequest(user1);
        assertGt(start, 0, "a withdrawal requested before");
        _pause();

        _empty(_list(user1, user2));

        _backOnStabilityPool_v2();
        _assertEmpty(_list(user1, user2));
    }

    // All the pool holds of its asset token goes to the asset receiver.
    function test_emptyAndPause_sendsTheAnchorsToTheReceiver() public {
        _deposit(user1, DEPOSIT);
        _deposit(user2, 2 * DEPOSIT);
        _pause();

        _empty(_list(user1, user2));

        assertEq(IERC20(peggedToken).balanceOf(assetReceiver), 3 * DEPOSIT, "the asset receiver");
        assertEq(IERC20(peggedToken).balanceOf(stabilityPoolCollateral), 0, "the pool");
    }

    // All the pool holds of each active reward token goes to the owner: deposited rewards and plain transfers alike.
    function test_emptyAndPause_sendsEachRewardTokenToTheOwner() public {
        _deposit(user1, DEPOSIT);
        _depositReward(steam, 1 ether);
        _depositReward(wrappedCollateralToken, 2 ether);
        deal(wrappedCollateralToken, address(this), 3 ether);
        IERC20(wrappedCollateralToken).transfer(stabilityPoolCollateral, 3 ether);
        address[] memory rewardTokens = IMultipleRewardDistributor(stabilityPoolCollateral).activeRewardTokens();
        assertGe(rewardTokens.length, 2, "two reward tokens or more");
        uint256[] memory held = new uint256[](rewardTokens.length);
        // The owner is the multisig, which holds tokens of its own on the forked chain: what it gains is measured.
        uint256[] memory ownerBefore = new uint256[](rewardTokens.length);
        for (uint256 t = 0; t < rewardTokens.length; ++t) {
            held[t] = IERC20(rewardTokens[t]).balanceOf(stabilityPoolCollateral);
            assertGt(held[t], 0, "the pool holds the reward token before");
            ownerBefore[t] = IERC20(rewardTokens[t]).balanceOf(multisig);
        }
        _pause();

        _empty(_list(user1));

        for (uint256 t = 0; t < rewardTokens.length; ++t) {
            assertEq(IERC20(rewardTokens[t]).balanceOf(multisig) - ownerBefore[t], held[t], "the owner's gain");
            assertEq(IERC20(rewardTokens[t]).balanceOf(stabilityPoolCollateral), 0, "the pool");
        }
    }

    // Every active reward token's stream record reads zero, so with no supply the pool passes the v2 to v3 upgrade's
    // test of an empty pool.
    function test_emptyAndPause_zeroesEveryRewardStreamRecord() public {
        _deposit(user1, DEPOSIT);
        _depositReward(steam, 1 ether);
        _depositReward(wrappedCollateralToken, 2 ether);
        vm.warp(block.timestamp + 1 days);
        address[] memory rewardTokens = IMultipleRewardDistributor(stabilityPoolCollateral).activeRewardTokens();
        (, , uint256 rateBefore, ) = IMultipleRewardDistributor(stabilityPoolCollateral).rewardData(steam);
        assertGt(rateBefore, 0, "a stream running before");
        _pause();

        _empty(_list(user1));

        _backOnStabilityPool_v2();
        assertEq(IStabilityPool(stabilityPoolCollateral).totalAssetSupply(), 0, "the supply");
        for (uint256 t = 0; t < rewardTokens.length; ++t) {
            (uint256 lastUpdate, uint256 finishAt, uint256 rate, uint256 queued) = IMultipleRewardDistributor(
                stabilityPoolCollateral
            ).rewardData(rewardTokens[t]);
            assertEq(lastUpdate, 0, "the stream's last update");
            assertEq(finishAt, 0, "the stream's finish");
            assertEq(rate, 0, "the stream's rate");
            assertEq(queued, 0, "the stream's queued");
        }
    }

    // A loss error the pool carries is set to zero. No loss the suites' liquidations make leaves one with every holder
    // at the supply's loss product, so it is written into the pool's storage, at the field after the supply's
    // two-slot record and the history's mapping and length, and read back through v2's own view first.
    function test_emptyAndPause_zeroesTheLossError() public {
        _deposit(user1, DEPOSIT);
        vm.store(stabilityPoolCollateral, bytes32(_namespaceSlot() + 5), bytes32(uint256(7)));
        assertEq(IStabilityPool(stabilityPoolCollateral).lastAssetLossError(), 7, "a loss error before");
        _pause();

        _empty(_list(user1));

        _backOnStabilityPool_v2();
        assertEq(IStabilityPool(stabilityPoolCollateral).lastAssetLossError(), 0, "the loss error");
    }

    // Emptied at a later second than the history's last record, the empty supply is recorded after it.
    function test_emptyAndPause_recordsTheEmptySupplyInItsHistory() public {
        _deposit(user1, DEPOSIT);
        uint256 length = _historyLength();
        vm.warp(block.timestamp + 1 days);
        _pause();

        _empty(_list(user1));

        _backOnStabilityPool_v2();
        assertEq(_historyLength(), length + 1, "the history's length");
        (uint40 atDay, uint256 amount) = IStabilityPool(stabilityPoolCollateral).totalAssetSupplyHistory(length);
        assertEq(atDay, block.timestamp, "the empty record's time");
        assertEq(amount, 0, "the empty record's amount");
        (, uint256 previous) = IStabilityPool(stabilityPoolCollateral).totalAssetSupplyHistory(length - 1);
        assertEq(previous, DEPOSIT, "the record before it");
    }

    // Emptied in the same second as the history's last record, the empty supply is recorded over it.
    function test_emptyAndPause_recordsTheEmptySupplyOverTheLastRecordOfTheSameSecond() public {
        _deposit(user1, DEPOSIT);
        uint256 length = _historyLength();
        _pause();

        _empty(_list(user1));

        _backOnStabilityPool_v2();
        assertEq(_historyLength(), length, "the history's length");
        (uint40 atDay, uint256 amount) = IStabilityPool(stabilityPoolCollateral).totalAssetSupplyHistory(length - 1);
        assertEq(atDay, block.timestamp, "the last record's time");
        assertEq(amount, 0, "the last record's amount");
    }

    // The emptying leaves the pool on the pauser, which refuses every call.
    function test_emptyAndPause_returnsThePoolToThePauser() public {
        _deposit(user1, DEPOSIT);
        _pause();

        _empty(_list(user1));

        assertEq(Upgrades.getImplementationAddress(stabilityPoolCollateral), pauser, "the pool's implementation");
        vm.expectRevert(abi.encodeWithSelector(HarborPauser_v1.Paused.selector, PAUSED_MESSAGE));
        IStabilityPool(stabilityPoolCollateral).totalAssetSupply();
    }

    // Listed holders who do not hold the whole supply between them are refused: an unlisted holder would be left
    // with a deposit the pool no longer backs.
    function test_emptyAndPause_refusesHoldersThatDoNotMakeUpTheSupply() public {
        _deposit(user1, DEPOSIT);
        _deposit(user2, 2 * DEPOSIT);
        _pause();
        bytes memory call = _emptyCall(_list(user1));

        vm.startPrank(multisig);
        vm.expectRevert(
            abi.encodeWithSelector(
                IStabilityPool_v2_Emptier.ListedHoldersHoldOtherThanTheSupply.selector,
                3 * DEPOSIT,
                DEPOSIT
            )
        );
        UUPSUpgradeable(stabilityPoolCollateral).upgradeToAndCall(emptier, call);
        vm.stopPrank();
    }

    // A holder whose record predates a loss is refused: its record's amount is not what it holds.
    function test_emptyAndPause_refusesAHolderAtAnotherLossProduct() public {
        _deposit(user1, DEPOSIT);
        _deposit(user2, 2 * DEPOSIT);
        _liquidateOnV2(DEPOSIT, LIQUIDATION_PROCEEDS);
        uint128 supplyProduct = _supplyLossProduct();
        assertNotEq(supplyProduct, DecrementalFloatingPoint.init(), "the liquidation moved the supply's product");
        _pause();
        bytes memory call = _emptyCall(_list(user1, user2));

        vm.startPrank(multisig);
        vm.expectRevert(
            abi.encodeWithSelector(
                IStabilityPool_v2_Emptier.HolderRecordAtAnotherLossProduct.selector,
                user1,
                DecrementalFloatingPoint.init(),
                supplyProduct
            )
        );
        UUPSUpgradeable(stabilityPoolCollateral).upgradeToAndCall(emptier, call);
        vm.stopPrank();
    }

    // Only the owner can run the emptying.
    function test_emptyAndPause_refusesAnyoneButTheOwner() public {
        address[] memory holders = _list();

        vm.startPrank(makeAddr("stranger"));
        vm.expectRevert(IHarborFixedOwnable.Unauthorized.selector);
        IStabilityPool_v2_Emptier(emptier).emptyAndPause(stabilityPoolV2, holders, assetReceiver, pauser);
        vm.stopPrank();
    }

    // An emptied pool upgrades straight to StabilityPool_v3 and works as a fresh one: no supply, and a deposit is
    // credited in full.
    function test_anEmptiedPool_upgradesToStabilityPool_v3_asAFreshPool() public {
        _deposit(user1, DEPOSIT);
        _depositReward(steam, 1 ether);
        _pause();
        _empty(_list(user1));
        address v3Implementation = address(
            new StabilityPool_v3(
                minter,
                peggedToken,
                marketConfig.stabilityPoolWithdrawalDelay(),
                marketConfig.stabilityPoolWithdrawalPeriod(),
                IStabilityPool(stabilityPoolV2).MIN_TOTAL_ASSET_SUPPLY(),
                "StabilityPool",
                "SP"
            )
        );

        vm.startPrank(multisig);
        UUPSUpgradeable(stabilityPoolCollateral).upgradeToAndCall(v3Implementation, "");
        vm.stopPrank();

        assertEq(IStabilityPool_v3(stabilityPoolCollateral).totalAssetSupply(), 0, "the supply on v3");
        assertEq(IStabilityPool_v3(stabilityPoolCollateral).assetBalanceOf(user1), 0, "the old holder on v3");
        _deposit(user2, DEPOSIT);
        assertEq(IStabilityPool_v3(stabilityPoolCollateral).assetBalanceOf(user2), DEPOSIT, "a new deposit on v3");
        assertEq(IStabilityPool_v3(stabilityPoolCollateral).totalAssetSupply(), DEPOSIT, "the supply after it");
    }
}
