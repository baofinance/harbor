// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Test} from "forge-std/Test.sol";

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IStabilityPoolManager} from "@harbor/interfaces/IStabilityPoolManager.sol";

import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

/// @title EmptyRelease12MarketChecks
/// @notice What an empty market on release 1.2 - Minter_v2, StabilityPool_v2, StabilityPoolManager_v1, Genesis_v1 -
///         refuses: a retail mint of either token, and a rebalance. GOLD's and SILVER's markets once emptied, and
///         MCAP's once restored, are such markets (script/verify/gold-silver-emptying/, script/verify/mcap-restore/).
abstract contract EmptyRelease12MarketChecks is Test {
    /// @dev A retail mint of either token of the market at `a` is refused, before any transfer, so the caller needs no
    ///      funds. A leveraged mint values the leveraged token at nothing, the market holding nothing, and mints none
    ///      (Minter_v2's `_mintLeveragedToken`). A pegged mint finds the band at the minter's collateral ratio - the
    ///      1e18 it reads for an empty market - disallowed, a fee ratio of 1e18, and takes no collateral.
    function _assertRefusesARetailMint(MarketAddresses memory a) internal {
        address retail = makeAddr("retail");
        assertEq(IMinter(a.minter).mintPeggedTokenIncentiveRatio(), 1 ether, "the band disallows a pegged mint");
        vm.startPrank(retail);
        vm.expectRevert(abi.encodeWithSelector(IMinter.ReturnZeroAmount.selector, a.leveraged));
        IMinter(a.minter).mintLeveragedToken(1 ether, retail, 0);
        vm.expectRevert(abi.encodeWithSelector(IMinter.MintZeroAmount.selector, a.pegged));
        IMinter(a.minter).mintPeggedToken(1 ether, retail, 0);
        vm.stopPrank();
    }

    /// @dev A rebalance of the market at `a` is refused: its manager answers `rebalanceable()` true, the minter reading
    ///      a collateral ratio of 1e18, below the threshold, but its pools hold no anchor to liquidate, so it pays no
    ///      bounty.
    function _assertRefusesARebalance(MarketAddresses memory a) internal {
        address keeper = makeAddr("keeper");
        assertTrue(IStabilityPoolManager(a.manager).rebalanceable(), "the manager answers rebalanceable");
        vm.startPrank(keeper);
        vm.expectRevert(abi.encodeWithSelector(IStabilityPoolManager.NoTokensToLiquidate.selector, a.pegged));
        IStabilityPoolManager(a.manager).rebalance(keeper, 0);
        vm.stopPrank();
    }
}
