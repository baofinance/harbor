// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";

import {AnchorsUpgradeSetUp} from "@harbor-script/verify/upgrade-to-v4/AnchorsUpgradeSetUp.sol";

/// @title AnchorTokenCountsEachMarketChecks
/// @notice An anchor upgraded to release 1.4 (`AnchorsUpgradeSetUp`): its token lists each market of the peg, in the
///         peg's order, and counts each at what the market's minter counted before the batch.
/// @dev Run by test/upgrade/AnchorTokenCountsEachMarket.t.sol, one contract per anchor, and on a node by a live
///      anchor's batch check (`UpgradeToV4Checks.sol`). The minters' counts are read where the check starts, the state
///      the batch finds.
abstract contract AnchorTokenCountsEachMarketChecks is AnchorsUpgradeSetUp {
    // The anchor token lists each market of the peg by its minter, in the peg's order, which a redemption takes its
    // minimums in, and counts each at what its minter counted before the batch: a live market's anchor tokens
    // outstanding, an empty market's none.
    function test_countsEachMarketByItsMinter() public {
        (, Config_MinterMarket[] memory ofThePeg) = pegNamed(_peg());
        address[] memory minters = new address[](ofThePeg.length);
        uint256[] memory counted = new uint256[](ofThePeg.length);
        for (uint256 i = 0; i < ofThePeg.length; ++i) {
            minters[i] = upgrade.minterAddress(ofThePeg[i]);
            counted[i] = IMinter(minters[i]).peggedTokenBalance();
        }

        _upgraded();

        address pegged = upgrade.peggedTokenAddress(_peg());
        assertEq(IPeggedToken_v1(pegged).markets(), minters, "the markets listed, in the peg's order");
        for (uint256 i = 0; i < minters.length; ++i) {
            assertEq(IPeggedToken_v1(pegged).mintedBy(minters[i]), counted[i], "the market's count");
        }
    }
}
