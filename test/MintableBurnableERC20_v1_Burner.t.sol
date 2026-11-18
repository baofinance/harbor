// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Test} from "forge-std/Test.sol";
import {UnsafeUpgrades, Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

import {MintableBurnableERC20_v1} from "@bao/MintableBurnableERC20_v1.sol";
import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";
import {IHarborFixedOwnable} from "@bao/interfaces/IHarborFixedOwnable.sol";
import {IMintable} from "@bao/interfaces/IMintable.sol";
import {IMintableRole} from "@bao/interfaces/IMintableRole.sol";

import {IMintableBurnableERC20_v1_Burner} from "@harbor-script/EmptyMarket_v2/IMintableBurnableERC20_v1_Burner.sol";
import {MintableBurnableERC20_v1_Burner} from "@harbor-script/EmptyMarket_v2/MintableBurnableERC20_v1_Burner.sol";

/// @title MintableBurnableERC20_v1_BurnerTest
/// @notice A holder's MintableBurnableERC20_v1 tokens burned without its approval by
///         `MintableBurnableERC20_v1_Burner.burnAndRestore`, which leaves the token on its own implementation. The token
///         is a MintableBurnableERC20_v1 proxy, the implementation the market tokens run, owned by this test.
contract MintableBurnableERC20_v1_BurnerTest is Test {
    uint256 internal constant HELD = 10 ether;
    uint256 internal constant HELD_BY_ANOTHER = 5 ether;

    address internal token;
    /// @dev The MintableBurnableERC20_v1 implementation the token runs.
    address internal tokenV1;
    address internal burner;
    address internal holder;
    address internal another;

    function setUp() public {
        tokenV1 = address(new MintableBurnableERC20_v1());
        token = UnsafeUpgrades.deployUUPSProxy(
            tokenV1,
            abi.encodeCall(MintableBurnableERC20_v1.initialize, (address(this), "Leveraged", "LEV"))
        );
        IBaoRoles(token).grantRoles(address(this), IMintableRole(token).MINTER_ROLE());
        holder = makeAddr("holder");
        another = makeAddr("another");
        IMintable(token).mint(holder, HELD);
        IMintable(token).mint(another, HELD_BY_ANOTHER);
        burner = address(new MintableBurnableERC20_v1_Burner(address(this)));
    }

    /// @dev Burn `amount` of the holder's tokens as the owner does: the token upgraded to the burner, running
    ///      `burnAndRestore` there.
    function _burn(uint256 amount) internal {
        UUPSUpgradeable(token).upgradeToAndCall(
            burner,
            abi.encodeCall(IMintableBurnableERC20_v1_Burner.burnAndRestore, (holder, amount, tokenV1))
        );
    }

    // The holder's whole holding is burned, with no approval from it, and the supply falls by it.
    function test_burnAndRestore_burnsTheWholeHoldingWithoutApproval() public {
        assertEq(IERC20(token).allowance(holder, address(this)), 0, "precondition: no approval");

        _burn(HELD);

        assertEq(IERC20(token).balanceOf(holder), 0, "the holder's balance");
        assertEq(IERC20(token).totalSupply(), HELD_BY_ANOTHER, "the supply");
    }

    // Part of a holding is burned, and the rest stays with the holder.
    function test_burnAndRestore_burnsPartOfAHolding() public {
        _burn(4 ether);

        assertEq(IERC20(token).balanceOf(holder), HELD - 4 ether, "the holder's balance");
        assertEq(IERC20(token).totalSupply(), HELD + HELD_BY_ANOTHER - 4 ether, "the supply");
    }

    // The burn is announced as ERC-20's transfer to the zero address, and as a burn without the holder's approval.
    function test_burnAndRestore_emitsTheBurn() public {
        vm.expectEmit(token);
        emit IERC20.Transfer(holder, address(0), HELD);
        vm.expectEmit(token);
        emit IMintableBurnableERC20_v1_Burner.BurnedWithoutTheHoldersApproval(holder, HELD);

        _burn(HELD);
    }

    // The token is left on its own implementation, and works as before: it still answers its roles and transfers.
    function test_burnAndRestore_restoresTheTokensImplementation() public {
        _burn(HELD);

        assertEq(Upgrades.getImplementationAddress(token), tokenV1, "the token's implementation");
        assertEq(IMintableRole(token).MINTER_ROLE(), MintableBurnableERC20_v1(tokenV1).MINTER_ROLE(), "its roles");
        vm.startPrank(another);
        IERC20(token).transfer(holder, 1 ether);
        vm.stopPrank();
        assertEq(IERC20(token).balanceOf(holder), 1 ether, "a transfer after");
    }

    // More than the holder holds is refused, with ERC-20's own error.
    function test_burnAndRestore_refusesMoreThanTheHolderHolds() public {
        bytes memory call = abi.encodeCall(
            IMintableBurnableERC20_v1_Burner.burnAndRestore,
            (holder, HELD + 1, tokenV1)
        );

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, holder, HELD, HELD + 1));
        UUPSUpgradeable(token).upgradeToAndCall(burner, call);
    }

    // Only the owner can burn.
    function test_burnAndRestore_refusesAnyoneButTheOwner() public {
        vm.startPrank(makeAddr("stranger"));
        vm.expectRevert(IHarborFixedOwnable.Unauthorized.selector);
        IMintableBurnableERC20_v1_Burner(burner).burnAndRestore(holder, HELD, tokenV1);
        vm.stopPrank();
    }
}
