// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Test} from "forge-std/Test.sol";
import {UnsafeUpgrades, Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC5313} from "@openzeppelin/contracts/interfaces/IERC5313.sol";

import {HarborPauser_v1} from "@bao/HarborPauser_v1.sol";
import {MintableBurnableERC20_v1} from "@bao/MintableBurnableERC20_v1.sol";
import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";
import {IHarborFixedOwnable} from "@bao/interfaces/IHarborFixedOwnable.sol";
import {IMintable} from "@bao/interfaces/IMintable.sol";
import {MockERC20} from "@bao-test/mocks/MockERC20.sol";

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {Minter_v2} from "@harbor/minter/Minter_v2.sol";
import {MockWrappedPriceOracle} from "@harbor-test/mocks/MockWrappedPriceOracle.sol";

import {IMinter_v2_Emptier} from "@harbor-script/EmptyMarket_v2/IMinter_v2_Emptier.sol";
import {Minter_v2_Emptier} from "@harbor-script/EmptyMarket_v2/Minter_v2_Emptier.sol";

/// @title Minter_v2_EmptierTest
/// @notice A paused Minter_v2 emptied for a second genesis: what `Minter_v2_Emptier.emptyAndPause` burns, pays and
///         records, and that it leaves the minter paused. The minter is a hand-built Minter_v2 fixture, the version the
///         mainnet minters ran before their pause, its state minted through v2's own free mints.
contract Minter_v2_EmptierTest is Test {
    /// @dev The wrapped collateral each of the fixture's two free mints takes.
    uint256 internal constant MINTED = 10 ether;

    /// @dev What the pauser reverts every call with.
    string internal constant PAUSED_MESSAGE = "Contract is paused and all functions are disabled";

    address internal pauser;
    address internal multisig;
    address internal emptier;
    address internal wrappedCollateral;
    address internal pegged;
    address internal leveraged;
    /// @dev The Minter_v2 implementation the minter ran before its pause.
    address internal minterV2;
    address internal minter;
    address internal holder;

    uint256 internal countBefore;
    uint256 internal recordBefore;
    uint256 internal heldBefore;

    function setUp() public {
        pauser = address(new HarborPauser_v1());
        multisig = IERC5313(pauser).owner();
        emptier = address(new Minter_v2_Emptier(multisig));
        holder = makeAddr("holder");

        wrappedCollateral = address(new MockERC20("Wrapped collateral", "WCOL", 18));
        pegged = _newToken("Pegged", "PEG");
        leveraged = _newToken("Leveraged", "LEV");

        minterV2 = address(new Minter_v2(wrappedCollateral, pegged, leveraged, "burnFrom(address,uint256)"));
        minter = UnsafeUpgrades.deployUUPSProxy(minterV2, abi.encodeCall(Minter_v2.initialize, (address(this))));
        address oracle = address(new MockWrappedPriceOracle());
        MockWrappedPriceOracle(oracle).setLatestAnswer(1 ether, 1 ether);
        Minter_v2(minter).updatePriceOracle(oracle);
        IBaoRoles(minter).grantRoles(address(this), Minter_v2(minter).ZERO_FEE_ROLE());
        _grantMinterAndBurner(pegged, minter);
        _grantMinterAndBurner(leveraged, minter);

        MockERC20(wrappedCollateral).mint(address(this), 2 * MINTED);
        IERC20(wrappedCollateral).approve(minter, 2 * MINTED);
        IMinter(minter).freeMintPeggedToken(MINTED, holder);
        IMinter(minter).freeMintLeveragedToken(MINTED, holder);
        countBefore = IMinter(minter).peggedTokenBalance();
        recordBefore = IMinter(minter).collateralTokenBalance();
        heldBefore = IERC20(wrappedCollateral).balanceOf(minter);

        // The holder's tokens reach the minter, as the genesis contracts and the pools send theirs in the batch.
        vm.startPrank(holder);
        IERC20(pegged).transfer(minter, IERC20(pegged).balanceOf(holder));
        IERC20(leveraged).transfer(minter, IERC20(leveraged).balanceOf(holder));
        vm.stopPrank();

        // Paused, as the mainnet minters are.
        UUPSUpgradeable(minter).upgradeToAndCall(pauser, "");
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Helpers
    // ═══════════════════════════════════════════════════════════════════════

    function _newToken(string memory name, string memory symbol) internal returns (address token) {
        token = UnsafeUpgrades.deployUUPSProxy(
            address(new MintableBurnableERC20_v1()),
            abi.encodeCall(MintableBurnableERC20_v1.initialize, (address(this), name, symbol))
        );
    }

    function _grantMinterAndBurner(address token, address account) internal {
        IBaoRoles(token).grantRoles(
            account,
            MintableBurnableERC20_v1(token).MINTER_ROLE() | MintableBurnableERC20_v1(token).BURNER_ROLE()
        );
    }

    /// @dev `amount` of `token` minted to a wallet outside the minter, by another minter of the token, as GOLD's two
    ///      markets both mint GOLD.
    function _mintOutside(address token, uint256 amount) internal {
        IBaoRoles(token).grantRoles(address(this), MintableBurnableERC20_v1(token).MINTER_ROLE());
        IMintable(token).mint(makeAddr("outside"), amount);
    }

    function _payments(uint256 count) internal returns (IMinter_v2_Emptier.Payment[] memory payments) {
        payments = new IMinter_v2_Emptier.Payment[](count);
        for (uint256 i = 0; i < count; ++i) {
            payments[i] = IMinter_v2_Emptier.Payment({
                receiver: makeAddr(string.concat("receiver", vm.toString(i))),
                amount: (i + 1) * 1 ether
            });
        }
    }

    /// @dev Empty the minter as the batch does: the multisig upgrades it from the pauser to the emptier, running
    ///      `emptyAndPause` there.
    function _empty(IMinter_v2_Emptier.Payment[] memory payments) internal {
        bytes memory call = abi.encodeCall(IMinter_v2_Emptier.emptyAndPause, (minterV2, payments, pauser));
        vm.startPrank(multisig);
        UUPSUpgradeable(minter).upgradeToAndCall(emptier, call);
        vm.stopPrank();
    }

    /// @dev Put the minter back on its Minter_v2 implementation, as the multisig, so its views answer.
    function _backOnMinter_v2() internal {
        vm.startPrank(multisig);
        UUPSUpgradeable(minter).upgradeToAndCall(minterV2, "");
        vm.stopPrank();
    }

    /// @dev Each payment received its amount, the owner the rest of what the minter held, and the minter holds none.
    function _assertPaid(IMinter_v2_Emptier.Payment[] memory payments) internal view {
        uint256 paid;
        for (uint256 i = 0; i < payments.length; ++i) {
            assertEq(
                IERC20(wrappedCollateral).balanceOf(payments[i].receiver),
                payments[i].amount,
                "the payment's receiver"
            );
            paid += payments[i].amount;
        }
        assertEq(IERC20(wrappedCollateral).balanceOf(multisig), heldBefore - paid, "the owner, the rest");
        assertEq(IERC20(wrappedCollateral).balanceOf(minter), 0, "the minter holds none");
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Tests
    // ═══════════════════════════════════════════════════════════════════════

    // The minter burns all it holds of both its tokens, so neither has any supply left.
    function test_emptyAndPause_burnsAllItHolds() public {
        assertGt(IERC20(pegged).totalSupply(), 0, "pegged outstanding before");
        assertGt(IERC20(leveraged).totalSupply(), 0, "leveraged outstanding before");

        _empty(_payments(0));

        assertEq(IERC20(pegged).totalSupply(), 0, "pegged supply");
        assertEq(IERC20(leveraged).totalSupply(), 0, "leveraged supply");
    }

    // With no payment, all the wrapped collateral the minter held goes to the owner.
    function test_emptyAndPause_withNoPayment_paysAllToTheOwner() public {
        IMinter_v2_Emptier.Payment[] memory payments = _payments(0);

        _empty(payments);

        _assertPaid(payments);
    }

    // One payment is paid its amount, and the rest goes to the owner.
    function test_emptyAndPause_withOnePayment_paysItAndTheRestToTheOwner() public {
        IMinter_v2_Emptier.Payment[] memory payments = _payments(1);

        _empty(payments);

        _assertPaid(payments);
    }

    // Each of two payments is paid its amount, and the rest goes to the owner.
    function test_emptyAndPause_withTwoPayments_paysEachAndTheRestToTheOwner() public {
        IMinter_v2_Emptier.Payment[] memory payments = _payments(2);

        _empty(payments);

        _assertPaid(payments);
    }

    // The minter's recorded pegged count and backing are zero, as Minter_v2 itself reads them.
    function test_emptyAndPause_zeroesTheCountAndTheRecord() public {
        assertGt(countBefore, 0, "a count before");
        assertGt(recordBefore, 0, "a record before");

        _empty(_payments(0));
        _backOnMinter_v2();

        assertEq(IMinter(minter).peggedTokenBalance(), 0, "the pegged count");
        assertEq(IMinter(minter).collateralTokenBalance(), 0, "the backing record");
    }

    // The emptying reports the count and the record it set to zero, and what it paid the owner.
    function test_emptyAndPause_emitsWhatItEmptied() public {
        vm.expectEmit(minter);
        emit IMinter_v2_Emptier.MinterEmptied(countBefore, recordBefore, heldBefore);

        _empty(_payments(0));
    }

    // The emptying leaves the minter on the pauser, which refuses every call.
    function test_emptyAndPause_returnsTheMinterToThePauser() public {
        _empty(_payments(0));

        assertEq(Upgrades.getImplementationAddress(minter), pauser, "the minter's implementation");
        vm.expectRevert(abi.encodeWithSelector(HarborPauser_v1.Paused.selector, PAUSED_MESSAGE));
        IMinter(minter).peggedTokenBalance();
    }

    // Pegged tokens held outside the minter leave a supply, and the emptying refuses.
    function test_emptyAndPause_refusesWhilePeggedRemainsOutside() public {
        _mintOutside(pegged, 1 ether);
        bytes memory call = abi.encodeCall(IMinter_v2_Emptier.emptyAndPause, (minterV2, _payments(0), pauser));

        vm.startPrank(multisig);
        vm.expectRevert(abi.encodeWithSelector(IMinter_v2_Emptier.SupplyRemains.selector, pegged, 1 ether));
        UUPSUpgradeable(minter).upgradeToAndCall(emptier, call);
        vm.stopPrank();
    }

    // Leveraged tokens held outside the minter, as in a holder's wallet, leave a supply, and the emptying refuses.
    function test_emptyAndPause_refusesWhileLeveragedRemainsOutside() public {
        _mintOutside(leveraged, 1 ether);
        bytes memory call = abi.encodeCall(IMinter_v2_Emptier.emptyAndPause, (minterV2, _payments(0), pauser));

        vm.startPrank(multisig);
        vm.expectRevert(abi.encodeWithSelector(IMinter_v2_Emptier.SupplyRemains.selector, leveraged, 1 ether));
        UUPSUpgradeable(minter).upgradeToAndCall(emptier, call);
        vm.stopPrank();
    }

    // Only the owner can run the emptying.
    function test_emptyAndPause_refusesAnyoneButTheOwner() public {
        IMinter_v2_Emptier.Payment[] memory payments = _payments(0);

        vm.startPrank(makeAddr("stranger"));
        vm.expectRevert(IHarborFixedOwnable.Unauthorized.selector);
        IMinter_v2_Emptier(emptier).emptyAndPause(minterV2, payments, pauser);
        vm.stopPrank();
    }
}
