// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UnsafeUpgrades, Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {HarborPauser_v1} from "@bao/HarborPauser_v1.sol";
import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";
import {IHarborFixedOwnable} from "@bao/interfaces/IHarborFixedOwnable.sol";
import {MockERC20} from "@bao-test/mocks/MockERC20.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {Genesis_v1} from "@harbor/minter/Genesis_v1.sol";
import {Genesis_v2} from "@harbor/minter/Genesis_v2.sol";
import {Minter_v2} from "@harbor/minter/Minter_v2.sol";

import {IGenesis_v1_Emptier} from "@harbor-script/EmptyMarket_v2/IGenesis_v1_Emptier.sol";
import {Genesis_v1_Emptier} from "@harbor-script/EmptyMarket_v2/Genesis_v1_Emptier.sol";

import {TestMinter_v2SetUp} from "@harbor-test/harness/Minter_v2SetUp.sol";

/// @title Genesis_v1_EmptierTest
/// @notice An ended Genesis_v1 emptied for a second genesis: what `Genesis_v1_Emptier.emptyAndPause` sends and deletes,
///         and that it leaves the genesis paused with the records of a genesis before its first deposit, which
///         Genesis_v2 takes. The genesis is a hand-built Genesis_v1 ended through the suite's Minter_v2: one depositor
///         claims, the others do not, as on mainnet.
contract Genesis_v1_EmptierTest is TestMinter_v2SetUp {
    /// @dev What each depositor puts into the genesis.
    uint256 internal constant DEPOSIT = 10 ether;

    /// @dev What the pauser reverts every call with.
    string internal constant PAUSED_MESSAGE = "Contract is paused and all functions are disabled";

    address internal emptier;
    /// @dev The Genesis_v1 implementation the genesis runs before its pause.
    address internal genesisV1;
    address internal genesis;
    address internal claimer;
    address internal peggedReceiver;
    address internal leveragedReceiver;

    function setUp() public override {
        super.setUp();
        emptier = address(new Genesis_v1_Emptier(multisig));
        genesisV1 = address(new Genesis_v1(minter));
        genesis = UnsafeUpgrades.deployUUPSProxy(genesisV1, abi.encodeCall(Genesis_v1.initialize, (address(this))));
        IBaoRoles(minter).grantRoles(genesis, Minter_v2(minter).ZERO_FEE_ROLE());
        claimer = makeAddr("claimer");
        peggedReceiver = makeAddr("peggedReceiver");
        leveragedReceiver = makeAddr("leveragedReceiver");
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Helpers
    // ═══════════════════════════════════════════════════════════════════════

    function _deposit(address depositor) internal {
        MockERC20(wrappedCollateral).mint(depositor, DEPOSIT);
        vm.startPrank(depositor);
        IERC20(wrappedCollateral).approve(genesis, DEPOSIT);
        IGenesis(genesis).deposit(DEPOSIT, depositor);
        vm.stopPrank();
    }

    /// @dev `count` depositors who will not claim.
    function _unclaimed(uint256 count) internal returns (address[] memory depositors) {
        depositors = new address[](count);
        for (uint256 i = 0; i < count; ++i) {
            depositors[i] = makeAddr(string.concat("unclaimed", vm.toString(i)));
        }
    }

    /// @dev The claimer and `unclaimed` deposit, the genesis ends, and the claimer claims.
    function _end(address[] memory unclaimed) internal {
        _deposit(claimer);
        for (uint256 i = 0; i < unclaimed.length; ++i) {
            _deposit(unclaimed[i]);
        }
        IGenesis(genesis).endGenesis();
        vm.startPrank(claimer);
        IGenesis(genesis).claim(claimer);
        vm.stopPrank();
    }

    /// @dev Pause the genesis, as the mainnet genesis contracts are paused before they are emptied.
    function _pause() internal {
        UUPSUpgradeable(genesis).upgradeToAndCall(pauser, "");
    }

    function _endAndPause(address[] memory unclaimed) internal {
        _end(unclaimed);
        _pause();
    }

    function _emptyCall(address[] memory depositors) internal view returns (bytes memory) {
        return
            abi.encodeCall(
                IGenesis_v1_Emptier.emptyAndPause,
                (genesisV1, depositors, peggedReceiver, leveragedReceiver, pauser)
            );
    }

    /// @dev Empty the genesis as the batch does: the multisig upgrades it from the pauser to the emptier, running
    ///      `emptyAndPause` there.
    function _empty(address[] memory depositors) internal {
        bytes memory call = _emptyCall(depositors);
        vm.startPrank(multisig);
        UUPSUpgradeable(genesis).upgradeToAndCall(emptier, call);
        vm.stopPrank();
    }

    /// @dev Put the genesis on `implementation`, as the multisig, so its functions answer.
    function _onto(address implementation) internal {
        vm.startPrank(multisig);
        UUPSUpgradeable(genesis).upgradeToAndCall(implementation, "");
        vm.stopPrank();
    }

    /// @dev The genesis has not ended, `depositors` have no share, and the totals recorded at an end are zero. The
    ///      genesis exposes the totals only through `claimable`, which an unended genesis refuses, so they are read from
    ///      its namespace: the three fields after the shares' mapping.
    function _assertBeforeItsFirstDeposit(address[] memory depositors) internal view {
        assertFalse(IGenesis(genesis).genesisIsEnded(), "the genesis has not ended");
        for (uint256 i = 0; i < depositors.length; ++i) {
            assertEq(IGenesis(genesis).balanceOf(depositors[i]), 0, "a depositor's share");
        }
        uint256 namespace = uint256(
            keccak256(abi.encode(uint256(keccak256("bao.storage.Genesis")) - 1)) & ~bytes32(uint256(0xff))
        );
        assertEq(vm.load(genesis, bytes32(namespace + 1)), bytes32(0), "the total shares at the end");
        assertEq(vm.load(genesis, bytes32(namespace + 2)), bytes32(0), "the total pegged at the end");
        assertEq(vm.load(genesis, bytes32(namespace + 3)), bytes32(0), "the total leveraged at the end");
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Tests
    // ═══════════════════════════════════════════════════════════════════════

    // All the genesis holds of its pegged and leveraged tokens goes to their receivers.
    function test_emptyAndPause_sendsEachTokenToItsReceiver() public {
        address[] memory unclaimed = _unclaimed(1);
        _endAndPause(unclaimed);
        uint256 peggedHeld = IERC20(pegged).balanceOf(genesis);
        uint256 leveragedHeld = IERC20(leveraged).balanceOf(genesis);
        assertGt(peggedHeld, 0, "the genesis holds pegged");
        assertGt(leveragedHeld, 0, "the genesis holds leveraged");

        _empty(unclaimed);

        assertEq(IERC20(pegged).balanceOf(peggedReceiver), peggedHeld, "the pegged receiver");
        assertEq(IERC20(leveraged).balanceOf(leveragedReceiver), leveragedHeld, "the leveraged receiver");
        assertEq(IERC20(pegged).balanceOf(genesis), 0, "the genesis's pegged");
        assertEq(IERC20(leveraged).balanceOf(genesis), 0, "the genesis's leveraged");
    }

    // Wrapped collateral the genesis holds, sent to it after its end, goes to the owner.
    function test_emptyAndPause_sendsTheWrappedCollateralToTheOwner() public {
        address[] memory unclaimed = _unclaimed(1);
        _endAndPause(unclaimed);
        MockERC20(wrappedCollateral).mint(genesis, 1 ether);

        _empty(unclaimed);

        assertEq(IERC20(wrappedCollateral).balanceOf(multisig), 1 ether, "the owner");
        assertEq(IERC20(wrappedCollateral).balanceOf(genesis), 0, "the genesis");
    }

    // A genesis whose depositors all claimed, emptied with none listed, has not ended.
    function test_emptyAndPause_withNoDepositor_leavesAGenesisBeforeItsFirstDeposit() public {
        address[] memory unclaimed = _unclaimed(0);
        _endAndPause(unclaimed);

        _empty(unclaimed);

        _onto(genesisV1);
        _assertBeforeItsFirstDeposit(unclaimed);
    }

    // A genesis with one depositor who has not claimed, emptied with that depositor listed, has not ended and the
    // depositor has no share.
    function test_emptyAndPause_withOneDepositor_leavesAGenesisBeforeItsFirstDeposit() public {
        address[] memory unclaimed = _unclaimed(1);
        _end(unclaimed);
        assertGt(IGenesis(genesis).balanceOf(unclaimed[0]), 0, "a share before");
        _pause();

        _empty(unclaimed);

        _onto(genesisV1);
        _assertBeforeItsFirstDeposit(unclaimed);
    }

    // A genesis with two depositors who have not claimed, emptied with both listed, has not ended, neither has a
    // share, and it takes a new deposit.
    function test_emptyAndPause_withTwoDepositors_leavesAGenesisBeforeItsFirstDeposit() public {
        address[] memory unclaimed = _unclaimed(2);
        _endAndPause(unclaimed);

        _empty(unclaimed);

        _onto(genesisV1);
        _assertBeforeItsFirstDeposit(unclaimed);
        address newcomer = makeAddr("newcomer");
        _deposit(newcomer);
        assertEq(IGenesis(genesis).balanceOf(newcomer), DEPOSIT, "a new deposit");
    }

    // The emptying reports what it sent on and how many depositors' shares it deleted.
    function test_emptyAndPause_emitsWhatItEmptied() public {
        address[] memory unclaimed = _unclaimed(2);
        _endAndPause(unclaimed);
        uint256 peggedHeld = IERC20(pegged).balanceOf(genesis);
        uint256 leveragedHeld = IERC20(leveraged).balanceOf(genesis);

        vm.expectEmit(genesis);
        emit IGenesis_v1_Emptier.GenesisEmptied(peggedHeld, leveragedHeld, unclaimed.length);
        _empty(unclaimed);
    }

    // The emptying leaves the genesis on the pauser, which refuses every call.
    function test_emptyAndPause_returnsTheGenesisToThePauser() public {
        address[] memory unclaimed = _unclaimed(1);
        _endAndPause(unclaimed);

        _empty(unclaimed);

        assertEq(Upgrades.getImplementationAddress(genesis), pauser, "the genesis's implementation");
        vm.expectRevert(abi.encodeWithSelector(HarborPauser_v1.Paused.selector, PAUSED_MESSAGE));
        IGenesis(genesis).genesisIsEnded();
    }

    // Only the owner can run the emptying.
    function test_emptyAndPause_refusesAnyoneButTheOwner() public {
        address[] memory depositors = _unclaimed(0);

        vm.startPrank(makeAddr("stranger"));
        vm.expectRevert(IHarborFixedOwnable.Unauthorized.selector);
        IGenesis_v1_Emptier(emptier).emptyAndPause(genesisV1, depositors, peggedReceiver, leveragedReceiver, pauser);
        vm.stopPrank();
    }

    // An emptied genesis upgrades to Genesis_v2 as a genesis before its first deposit, and takes one.
    function test_anEmptiedGenesis_upgradesToGenesis_v2_asOneBeforeItsFirstDeposit() public {
        address[] memory unclaimed = _unclaimed(1);
        _endAndPause(unclaimed);
        _empty(unclaimed);

        _onto(address(new Genesis_v2(minter, wrappedCollateral, pegged, leveraged)));

        _assertBeforeItsFirstDeposit(unclaimed);
        address newcomer = makeAddr("newcomer");
        _deposit(newcomer);
        assertEq(IGenesis(genesis).balanceOf(newcomer), DEPOSIT, "a new deposit on Genesis_v2");
    }
}
