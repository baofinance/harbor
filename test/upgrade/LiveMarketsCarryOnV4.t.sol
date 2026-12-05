// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {AnchorsUpgradeSetUp} from "@harbor-script/verify/upgrade-to-v4/AnchorsUpgradeSetUp.sol";
import {LiveMarketsCarryOnV4Checks} from "@harbor-script/verify/upgrade-to-v4/LiveMarketsCarryOnV4Checks.sol";
import {
    UpgradedMarketsMatchANativeDeployChecks
} from "@harbor-script/verify/upgrade-to-v4/UpgradedMarketsMatchANativeDeployChecks.sol";

/// @title LiveMarketsCarryOnV4Test
/// @notice A live anchor's markets upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`: the checks a
///         node check shares (`LiveMarketsCarryOnV4Checks`), and those it cannot make, as the node has run the batch
///         and a check deploys nothing: anchors minted before the batch redeem through the anchor token after it; a
///         deposit made before it is withdrawn; and the markets hold a native 1.4 deploy's settings
///         (`UpgradedMarketsMatchANativeDeployChecks`).
/// @dev What a test does before the batch it does on the release 1.3 contracts the fork holds, before `_upgraded` builds
///      and executes the batch.
abstract contract LiveMarketsCarryOnV4Test is LiveMarketsCarryOnV4Checks, UpgradedMarketsMatchANativeDeployChecks {
    function setUp() public override(AnchorsUpgradeSetUp, LiveMarketsCarryOnV4Checks) {
        super.setUp();
    }

    // Anchors minted on the 1.3 minter before the batch redeem through the anchor token after it
    // (`_redeemsThroughTheToken`).
    function test_anAnchorHolderRedeemsThroughTheToken() public {
        Config_MinterMarket[] memory markets = _markets();
        address holder = makeAddr("anchor holder");
        MarketAddresses memory a = upgrade.marketAddresses(markets[0]);
        uint256 collateral = _dollars(markets[0], DOLLARS_RETAIL);
        _fund(a.wrappedCollateral, holder, a.minter, collateral);
        vm.startPrank(holder);
        uint256 anchors = IMinter(a.minter).mintPeggedToken(collateral, holder, 0);
        vm.stopPrank();

        _upgraded();
        _redeemsThroughTheToken(holder, anchors, a.pegged);
    }

    // A deposit made in each pool before the batch, with a withdrawal requested, is withdrawn in full after it inside
    // the window requested: the pool pays its depositor the anchors it credited.
    function test_aPoolDepositorWithdraws() public {
        Config_MinterMarket[] memory markets = _markets();
        address[] memory pools = new address[](2 * markets.length);
        uint256[] memory credited = new uint256[](pools.length);
        address pegged;
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = upgrade.marketAddresses(markets[i]);
            pegged = a.pegged;
            (pools[2 * i], pools[2 * i + 1]) = (a.collateralPool, a.leveragedPool);
            for (uint256 p = 2 * i; p < 2 * i + 2; ++p) {
                address depositor = makeAddr(string.concat("depositor in ", vm.toString(pools[p])));
                uint256 collateral = _dollars(markets[i], DOLLARS_RETAIL);
                _fund(a.wrappedCollateral, depositor, a.minter, collateral);
                vm.startPrank(depositor);
                uint256 anchors = IMinter(a.minter).mintPeggedToken(collateral, depositor, 0);
                IERC20(a.pegged).approve(pools[p], anchors);
                credited[p] = IStabilityPool_v3(pools[p]).deposit(anchors, depositor, 0);
                IStabilityPool_v3(pools[p]).requestWithdrawal();
                vm.stopPrank();
            }
        }

        _upgraded();
        for (uint256 p = 0; p < pools.length; ++p) {
            address depositor = makeAddr(string.concat("depositor in ", vm.toString(pools[p])));
            (uint64 start, ) = IStabilityPool_v3(pools[p]).withdrawalRequest(depositor);
            vm.warp(start);
            vm.startPrank(depositor);
            uint256 paid = IStabilityPool_v3(pools[p]).withdraw(type(uint256).max, depositor, 0);
            vm.stopPrank();
            assertEq(paid, credited[p], "the depositor is paid what the pool credited");
            assertEq(IERC20(pegged).balanceOf(depositor), credited[p], "in anchors");
        }
    }
}

/// @title LiveMarketsCarryOnV4BtcTest
/// @notice BTC's markets, live on release 1.3, upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         their holders, settings, mints, redemptions, withdrawals and harvests carry on.
contract LiveMarketsCarryOnV4BtcTest is LiveMarketsCarryOnV4Test {
    function _peg() internal pure override returns (string memory) {
        return "BTC";
    }
}

/// @title LiveMarketsCarryOnV4EthTest
/// @notice ETH's market, live on release 1.3, upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         its holders, settings, mints, redemptions, withdrawals and harvests carry on.
contract LiveMarketsCarryOnV4EthTest is LiveMarketsCarryOnV4Test {
    function _peg() internal pure override returns (string memory) {
        return "ETH";
    }
}

/// @title LiveMarketsCarryOnV4EurTest
/// @notice EUR's markets, live on release 1.3, upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         their holders, settings, mints, redemptions, withdrawals and harvests carry on.
contract LiveMarketsCarryOnV4EurTest is LiveMarketsCarryOnV4Test {
    function _peg() internal pure override returns (string memory) {
        return "EUR";
    }
}
