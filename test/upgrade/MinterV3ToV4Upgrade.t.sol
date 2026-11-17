// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IBaoOwnable} from "@bao/interfaces/IBaoOwnable.sol";
import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";
import {ITokenHolder} from "@bao/interfaces/ITokenHolder.sol";
import {MockERC20} from "@bao-test/mocks/MockERC20.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IMinter_v4} from "@harbor/interfaces/IMinter_v4.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IPeggedTokenMarket_v1} from "@harbor/interfaces/IPeggedTokenMarket_v1.sol";
import {Minter_v3} from "@harbor/minter/Minter_v3.sol";
import {Minter_v4} from "@harbor/minter/Minter_v4.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {HarborDeployRun} from "@harbor-test/HarborDeployRun.sol";
import {TestMinterSetUp} from "@harbor-test/Minter_base.t.sol";
import {TestMinterMarketConfig} from "@harbor-test/config/TestMinterMarketConfig.sol";
import {MarketDeployRun} from "@harbor-test/harness/MarketDeployRun.sol";

/// @notice The unit-test market's deploy run with `Minter_v3` as its minter, installed through the deploy's own
///         override point, whatever version the deploy builds.
contract MinterV3MarketDeployRun is MarketDeployRun {
    constructor(
        address owner_,
        address treasury_,
        TestMinterMarketConfig marketConfig_
    ) MarketDeployRun(owner_, treasury_, HarborDeployRun.Cut.Minter, marketConfig_) {}

    function deployMinterImplementation(
        DeploymentTypes.State memory stateData,
        string memory key,
        MarketAddresses memory addresses
    ) internal override returns (address impl) {
        impl = address(new Minter_v3(addresses.wrappedCollateral, addresses.pegged, addresses.leveraged));
        _recordImplementation(stateData, key, "@harbor/minter/Minter_v3.sol", "Minter_v3", impl);
    }
}

/// @notice Upgrading a Minter from v3 to v4 works, and preserves everything the contract exposes.
/// @dev The PENDING upgrade: mainnet runs `Minter_v3` and `Minter_v4` is this repo's source, so this is the
///      step about to be performed rather than one already made.
///
///      Reproducible by construction, which is what puts it in `test/`: the v3 minter is a fixture the deploy
///      builds here, not real forked state. That is the correct input for proving upgrade MECHANICS - that the
///      proxy accepts the new implementation, that ownership and storage survive it, and that the contract still
///      works afterwards. Verifying the real upgrade SCRIPT against live data is `script/verify/`'s job.
///
///      v4 reads the market's count from the pegged token instead of its own record. The deploy's pegged token
///      is `PeggedToken_v1`, which has counted every mint and burn of this minter, so the two agree before the
///      upgrade: that is checked, and the count is then compared as the token keeps it.
contract MinterV3ToV4UpgradeTest is TestMinterSetUp {
    function newDeployRun() internal override returns (MarketDeployRun) {
        return new MinterV3MarketDeployRun(owner(), treasury(), new TestMinterMarketConfig());
    }

    /// @dev The upgrade itself: a plain implementation swap. `Minter_v4.initialize` is `initializer` and the
    ///      proxy has already consumed that slot as v3, so there is no re-initialisation step - which is
    ///      precisely why the storage layouts have to line up on their own.
    function _upgradeToV4() private {
        address implementation = address(new Minter_v4(wrappedCollateralToken, peggedToken, leveragedToken));

        vm.startPrank(owner());
        UUPSUpgradeable(minter).upgradeToAndCall(implementation, "");
        vm.stopPrank();
    }

    /// @dev Everything the minter exposes that the upgrade must not disturb. Read through `IMinter_v4`, whose
    ///      functions here v3 has too, with the same selectors.
    struct MinterState {
        uint256 count;
        uint256 collateralTokenBalance;
        uint256 collateralRatio;
        uint256 peggedTokenPrice;
        uint256 leveragedTokenPrice;
        address feeReceiver;
        address reservePool;
        address priceOracle;
        address owner;
        bytes config;
    }

    function _readMinterState() private view returns (MinterState memory state) {
        state.count = IPeggedToken_v1(peggedToken).mintedBy(minter);
        state.collateralTokenBalance = IMinter_v4(minter).collateralTokenBalance();
        state.collateralRatio = IMinter_v4(minter).collateralRatio();
        state.peggedTokenPrice = IPeggedTokenMarket_v1(minter).peggedTokenPrice();
        state.leveragedTokenPrice = IMinter_v4(minter).leveragedTokenPrice();
        state.feeReceiver = IMinter_v4(minter).feeReceiver();
        state.reservePool = IMinter_v4(minter).reservePool();
        state.priceOracle = IMinter_v4(minter).priceOracle();
        state.owner = IBaoOwnable(minter).owner();
        // Encoded whole rather than field by field: the config nests dynamic arrays, and comparing the
        // encoding covers every one of them without a comparator that can fall behind the struct.
        state.config = abi.encode(IMinter_v4(minter).config());
    }

    /// @dev The state before the upgrade, with v3's own count of the market checked against the token's: the
    ///      record the upgrade stops reading agrees with the one it reads instead.
    function _readMinterStateBeforeTheUpgrade() private view returns (MinterState memory state) {
        state = _readMinterState();
        assertEq(IMinter_v3(minter).peggedTokenBalance(), state.count, "v3's count is the token's");
    }

    function _assertPreserved(MinterState memory before, string memory what) private view {
        MinterState memory afterUpgrade = _readMinterState();

        assertEq(afterUpgrade.count, before.count, string.concat(what, ": count"));
        assertEq(
            afterUpgrade.collateralTokenBalance,
            before.collateralTokenBalance,
            string.concat(what, ": collateral")
        );
        assertEq(afterUpgrade.collateralRatio, before.collateralRatio, string.concat(what, ": collateral ratio"));
        assertEq(afterUpgrade.peggedTokenPrice, before.peggedTokenPrice, string.concat(what, ": pegged price"));
        assertEq(
            afterUpgrade.leveragedTokenPrice,
            before.leveragedTokenPrice,
            string.concat(what, ": leveraged price")
        );
        assertEq(afterUpgrade.feeReceiver, before.feeReceiver, string.concat(what, ": fee receiver"));
        assertEq(afterUpgrade.reservePool, before.reservePool, string.concat(what, ": reserve pool"));
        assertEq(afterUpgrade.priceOracle, before.priceOracle, string.concat(what, ": price oracle"));
        assertEq(afterUpgrade.owner, before.owner, string.concat(what, ": owner"));
        assertEq(afterUpgrade.config, before.config, string.concat(what, ": config"));
    }

    /// The fixture really is a v3 before the upgrade, and a v4 afterwards. Without this the whole file could pass
    /// vacuously: an upgrade that silently did nothing leaves every comparison trivially equal.
    function test_theUpgradeActuallyReplacesTheImplementation() public {
        bytes32 implementationSlot = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;
        address before = address(uint160(uint256(vm.load(minter, implementationSlot))));
        assertTrue(IERC165(minter).supportsInterface(type(IMinter_v3).interfaceId), "a v3 before");
        assertFalse(IERC165(minter).supportsInterface(type(IMinter_v4).interfaceId), "not a v4 before");

        _upgradeToV4();

        address afterUpgrade = address(uint160(uint256(vm.load(minter, implementationSlot))));
        assertNotEq(afterUpgrade, before, "the proxy points at a different implementation");
        assertGt(afterUpgrade.code.length, 0, "and that implementation exists");
        assertTrue(IERC165(minter).supportsInterface(type(IMinter_v4).interfaceId), "a v4 after");
    }

    /// An untouched minter upgrades cleanly and is usable afterwards.
    function test_upgradeFromV3_freshMinter() public {
        assertEq(IPeggedToken_v1(peggedToken).mintedBy(minter), 0, "no pegged before upgrade");
        assertEq(IMinter_v3(minter).collateralTokenBalance(), 0, "no collateral before upgrade");

        MinterState memory before = _readMinterStateBeforeTheUpgrade();
        _upgradeToV4();
        _assertPreserved(before, "fresh");

        setUp_collateral(1 ether, 0);
        assertGt(IPeggedToken_v1(peggedToken).mintedBy(minter), 0, "minting works after the upgrade");
    }

    /// A minter holding both token positions keeps every balance and derived price across the upgrade.
    function test_upgradeFromV3_afterMint() public {
        setUp_collateral(5 ether, 5 ether);

        MinterState memory before = _readMinterStateBeforeTheUpgrade();
        _upgradeToV4();
        _assertPreserved(before, "after mint");

        setUp_collateral(1 ether, 1 ether);
        assertGt(IPeggedToken_v1(peggedToken).mintedBy(minter), before.count, "more can be minted after");
    }

    /// A partially redeemed position survives too - the path that has written to storage twice.
    function test_upgradeFromV3_afterRedeem() public {
        setUp_collateral(5 ether, 5 ether);

        uint256 toRedeem = IERC20(peggedToken).balanceOf(zeroFee) / 4;
        vm.startPrank(zeroFee);
        IERC20(peggedToken).approve(minter, toRedeem);
        IMinter_v3(minter).freeRedeemPeggedToken(toRedeem, 0, zeroFee);
        vm.stopPrank();

        MinterState memory before = _readMinterStateBeforeTheUpgrade();
        _upgradeToV4();
        _assertPreserved(before, "after redeem");

        uint256 more = IERC20(peggedToken).balanceOf(zeroFee) / 4;
        vm.startPrank(zeroFee);
        IERC20(peggedToken).approve(minter, more);
        IMinter_v4(minter).freeRedeemPeggedToken(more, 0, zeroFee);
        vm.stopPrank();
        assertEq(IPeggedToken_v1(peggedToken).mintedBy(minter), before.count - more, "redeeming works after");
    }

    /// The incentive config - the one piece of state that nests dynamic arrays - survives, and can still be
    /// changed afterwards, which is the operation `UpdateVolatility_*.s.sol` performs in production. The suite's
    /// config is `IMinter`'s struct, whose layout and selectors v4 keeps.
    function test_upgradeFromV3_configSurvivesAndRemainsSettable() public {
        setUp_config_free();
        vm.startPrank(owner());
        IMinter(minter).updateConfig(config);
        vm.stopPrank();

        MinterState memory before = _readMinterStateBeforeTheUpgrade();
        _upgradeToV4();
        _assertPreserved(before, "config");

        setUp_config_flat();
        vm.startPrank(owner());
        IMinter(minter).updateConfig(config);
        vm.stopPrank();
        _assertEqConfig(IMinter(minter).config(), config);
    }

    /// Roles live in storage the upgrade does not touch, read through constants v4 must keep: the zero-fee,
    /// harvester and donor roles granted under v3 still authorise a free mint, a sweep and a donation under v4.
    function test_rolesGrantedUnderV3_stillAuthoriseAfterTheUpgrade() public {
        setUp_collateral(5 ether, 5 ether);
        address harvester = makeAddr("harvester");
        uint256 harvesterRole = IMinter_v3(minter).HARVESTER_ROLE();
        vm.startPrank(owner());
        IBaoRoles(minter).grantRoles(harvester, harvesterRole);
        vm.stopPrank();

        _upgradeToV4();

        deal(wrappedCollateralToken, zeroFee, 1 ether);
        vm.startPrank(zeroFee);
        IERC20(wrappedCollateralToken).approve(minter, 1 ether);
        uint256 minted = IMinter_v4(minter).freeMintPeggedToken(1 ether, zeroFee);
        vm.stopPrank();
        assertGt(minted, 0, "the zero-fee role granted under v3 free-mints under v4");

        address stray = address(new MockERC20("stray", "STRAY", 18));
        MockERC20(stray).mint(minter, 1 ether);
        vm.startPrank(harvester);
        ITokenHolder(minter).sweep(stray, 1 ether, harvester);
        vm.stopPrank();
        assertEq(IERC20(stray).balanceOf(harvester), 1 ether, "the harvester role granted under v3 sweeps under v4");

        uint256 backing = IMinter_v4(minter).collateralTokenBalance();
        deal(wrappedCollateralToken, donor, 1 ether);
        vm.startPrank(donor);
        IERC20(wrappedCollateralToken).approve(minter, 1 ether);
        IMinter_v4(minter).donateWrappedCollateral(1 ether);
        vm.stopPrank();
        assertGt(
            IMinter_v4(minter).collateralTokenBalance(),
            backing,
            "the donor role granted under v3 donates under v4"
        );
    }

    /// Mint, redeem across both token types, then upgrade - the state a live market would actually be in.
    function test_upgradeFromV3_mixedOperations() public {
        setUp_collateral(5 ether, 5 ether);

        uint256 toRedeem = IERC20(leveragedToken).balanceOf(zeroFee) / 3;
        vm.startPrank(zeroFee);
        IERC20(leveragedToken).approve(minter, toRedeem);
        IMinter_v3(minter).freeRedeemLeveragedToken(toRedeem, zeroFee);
        vm.stopPrank();

        MinterState memory before = _readMinterStateBeforeTheUpgrade();
        _upgradeToV4();
        _assertPreserved(before, "mixed");
    }

    /// After the upgrade a holder redeems through the pegged token, and the minter refuses the holder's own call:
    /// the fee-paying redeem moved to the token with the upgrade.
    function test_afterTheUpgrade_holdersRedeemThroughThePeggedToken() public {
        address holder = makeAddr("holder");
        setUp_collateral(5 ether, 5 ether, holder);

        _upgradeToV4();

        uint256 amount = IERC20(peggedToken).balanceOf(holder) / 4;
        uint256 countBefore = IPeggedToken_v1(peggedToken).mintedBy(minter);
        uint256 markets = IPeggedToken_v1(peggedToken).markets().length;
        vm.startPrank(holder);
        vm.expectRevert(abi.encodeWithSelector(IMinter_v4.CallerIsNotPeggedToken.selector, holder));
        IPeggedTokenMarket_v1(minter).redeemPeggedToken(amount, holder, 0);
        uint256[] memory paid = IPeggedToken_v1(peggedToken).redeemForCollateral(
            amount,
            holder,
            new uint256[](markets)
        );
        vm.stopPrank();

        assertEq(paid[0], IERC20(wrappedCollateralToken).balanceOf(holder), "the holder is paid the minter's part");
        assertGt(paid[0], 0, "which is worth something");
        assertEq(
            IPeggedToken_v1(peggedToken).mintedBy(minter),
            countBefore - amount,
            "the whole amount is the minter's"
        );
    }
}
