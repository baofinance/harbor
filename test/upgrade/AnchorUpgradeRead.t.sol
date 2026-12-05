// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {BaoForkTest} from "@bao-test/BaoForkTest.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {UpgradeMarketToV4} from "@harbor-script/src/UpgradeMarketToV4.sol";
import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";
import {AnchorUpgradeRun} from "@harbor-script/verify/upgrade-to-v4/AnchorsUpgradeSetUp.sol";

/// @title AnchorUpgradeReadTest
/// @notice What an anchor's 1.4 upgrade is built from, read on a fork of mainnet: the read's refusal of an anchor that
///         holds something off release 1.3.
contract AnchorUpgradeReadTest is BaoForkTest, HarborForkBlocks {
    AnchorUpgradeRun internal upgrade;

    function setUp() public {
        createSelectFork("mainnet", MANAGERS_BEFORE_THEIR_PAUSE);
        upgrade = new AnchorUpgradeRun();
    }

    // An anchor that holds anything is upgraded only from release 1.3. Before its pause, GOLD's anchor token is held and
    // its markets run release 1.2, unpaused: the read stops at the first holding it reads, the anchor's supply, naming
    // the minter of the peg's first market, which does not report `IMinter_v3`.
    function test_readAnchorUpgrade_stopsAnAnchorHoldingSomethingOffRelease13() public {
        (, Config_MinterMarket[] memory markets) = pegNamed("GOLD");
        uint256 supply = IERC20(upgrade.peggedTokenAddress("GOLD")).totalSupply();
        assertGt(supply, 0, "GOLD's anchor token is held");
        bytes memory refusal = abi.encodeWithSelector(
            UpgradeMarketToV4.HeldOffRelease13.selector,
            upgrade.peggedTokenKey("GOLD"),
            "supply",
            supply,
            upgrade.minterKey(markets[0])
        );

        vm.expectRevert(refusal);
        upgrade.read("GOLD", markets);
    }
}
