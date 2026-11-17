// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UnsafeUpgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";

import {BaoTest} from "@bao-test/BaoTest.sol";
import {MintableBurnableERC20_v1} from "@bao/MintableBurnableERC20_v1.sol";
import {IBaoOwnable} from "@bao/interfaces/IBaoOwnable.sol";
import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";
import {IMintableRole} from "@bao/interfaces/IMintableRole.sol";
import {IBurnableRole} from "@bao/interfaces/IBurnableRole.sol";

import {PeggedToken_v1} from "@harbor/minter/PeggedToken_v1.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {MockMinter_v3} from "@harbor-test/mocks/MockMinter_v3.sol";

/// @notice The upgrade of a deployed pegged token, from `MintableBurnableERC20_v1` to `PeggedToken_v1`: what holders
///         hold survives, and the markets passed in are listed with their counts.
/// @dev The fixture is a proxy on version 1 built here, as production's were: balances minted by two markets, an
///      allowance, a used permit, and a third holder of `MINTER_ROLE` that has minted nothing and is not passed in.
contract PeggedTokenUpgradeTest is BaoTest {
    bytes32 private constant _PERMIT_TYPEHASH =
        keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)");

    address internal tokenOwner = makeAddr("tokenOwner");
    address internal spender = makeAddr("spender");
    address internal holder;
    uint256 internal holderKey;
    address internal otherHolder = makeAddr("otherHolder");

    address internal token;
    address internal marketA;
    address internal marketB;
    address internal stray;

    function setUp() public {
        (holder, holderKey) = makeAddrAndKey("holder");

        token = UnsafeUpgrades.deployUUPSProxy(
            address(new MintableBurnableERC20_v1()),
            abi.encodeCall(MintableBurnableERC20_v1.initialize, (tokenOwner, "Harbor EUR", "haEUR"))
        );
        marketA = address(new MockMinter_v3(token));
        marketB = address(new MockMinter_v3(token));
        stray = address(new MockMinter_v3(token));

        uint256 roles = IMintableRole(token).MINTER_ROLE() | IBurnableRole(token).BURNER_ROLE();
        IBaoRoles(token).grantRoles(marketA, roles);
        IBaoRoles(token).grantRoles(marketB, roles);
        IBaoRoles(token).grantRoles(stray, roles);
        // BaoOwnable leaves the deployer owning the proxy until it completes the hand-over, as production's deploy did
        IBaoOwnable(token).transferOwnership(tokenOwner);

        MockMinter_v3(marketA).mintPegged(holder, 100 ether);
        MockMinter_v3(marketB).mintPegged(otherHolder, 50 ether);

        vm.startPrank(holder);
        IERC20(token).approve(spender, 7 ether);
        vm.stopPrank();
        _permit(holder, holderKey, spender, 9 ether);
    }

    function _permit(address owner_, uint256 key, address spender_, uint256 value) internal {
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 structHash = keccak256(
            abi.encode(_PERMIT_TYPEHASH, owner_, spender_, value, IERC20Permit(token).nonces(owner_), deadline)
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", IERC20Permit(token).DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        IERC20Permit(token).permit(owner_, spender_, value, deadline, v, r, s);
    }

    function _upgrade(address[] memory minters) internal {
        address implementation = address(new PeggedToken_v1());
        bytes memory call = abi.encodeCall(IPeggedToken_v1.initializeMarkets, (minters));
        vm.startPrank(tokenOwner);
        UUPSUpgradeable(token).upgradeToAndCall(implementation, call);
        vm.stopPrank();
    }

    function _marketsAAndB() internal view returns (address[] memory minters) {
        minters = new address[](2);
        (minters[0], minters[1]) = (marketA, marketB);
    }

    /// Balances, the supply, the allowance, the permit nonce, the domain, the name and the owner survive the upgrade.
    function test_upgrade_keepsWhatHoldersHold() public {
        bytes32 domain = IERC20Permit(token).DOMAIN_SEPARATOR();
        uint256 nonce = IERC20Permit(token).nonces(holder);
        assertEq(nonce, 1, "precondition: the permit was used");

        _upgrade(_marketsAAndB());

        assertEq(IERC20(token).balanceOf(holder), 100 ether, "holder");
        assertEq(IERC20(token).balanceOf(otherHolder), 50 ether, "other holder");
        assertEq(IERC20(token).totalSupply(), 150 ether, "supply");
        assertEq(IERC20(token).allowance(holder, spender), 9 ether, "the allowance the permit set");
        assertEq(IERC20Permit(token).nonces(holder), nonce, "nonce");
        assertEq(IERC20Permit(token).DOMAIN_SEPARATOR(), domain, "domain");
        assertEq(IERC20Metadata(token).name(), "Harbor EUR", "name");
        assertEq(IERC20Metadata(token).symbol(), "haEUR", "symbol");
        assertEq(IBaoOwnable(token).owner(), tokenOwner, "owner");
    }

    /// The markets passed in are listed in order, may mint, and start from their Minters' counts.
    function test_initializeMarkets_listsTheMintersWithTheirCounts() public {
        _upgrade(_marketsAAndB());

        address[] memory listed = IPeggedToken_v1(token).markets();
        assertEq(listed.length, 2, "two markets");
        assertEq(listed[0], marketA, "A");
        assertEq(listed[1], marketB, "B");
        (bool listedA, bool mintsA, uint256 mintedA) = IPeggedToken_v1(token).marketOf(marketA);
        assertTrue(listedA && mintsA, "A listed and minting");
        assertEq(mintedA, 100 ether, "A's count");
        assertEq(IPeggedToken_v1(token).mintedBy(marketB), 50 ether, "B's count");

        MockMinter_v3(marketA).mintPegged(holder, 1 ether);
        assertEq(IPeggedToken_v1(token).mintedBy(marketA), 101 ether, "A mints, and its count moves");
    }

    /// A holder of version 1's `MINTER_ROLE` that is not passed in cannot mint: minting depends on the list alone.
    function test_upgrade_strandsAMinterRoleNotPassedIn() public {
        _upgrade(_marketsAAndB());
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.MarketNotMinting.selector, stray));
        MockMinter_v3(stray).mintPegged(holder, 1 ether);
    }

    /// The counts passed in must sum to the supply: a market left out is refused.
    function test_initializeMarkets_revertsUnlessTheCountsSumToTheSupply() public {
        address[] memory onlyA = new address[](1);
        onlyA[0] = marketA;
        address implementation = address(new PeggedToken_v1());
        bytes memory call = abi.encodeCall(IPeggedToken_v1.initializeMarkets, (onlyA));
        vm.startPrank(tokenOwner);
        vm.expectRevert(
            abi.encodeWithSelector(IPeggedToken_v1.MintedCountsDoNotSumToSupply.selector, 100 ether, 150 ether)
        );
        UUPSUpgradeable(token).upgradeToAndCall(implementation, call);
        vm.stopPrank();
    }

    /// The list of a deployed token is written once.
    function test_initializeMarkets_runsOnce() public {
        _upgrade(_marketsAAndB());
        address[] memory minters = _marketsAAndB();
        vm.startPrank(tokenOwner);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        IPeggedToken_v1(token).initializeMarkets(minters);
        vm.stopPrank();
    }
}
