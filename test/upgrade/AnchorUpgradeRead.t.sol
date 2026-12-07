// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {BaoForkTest} from "@bao-test/BaoForkTest.sol";
import {IBaoOwnable} from "@bao/interfaces/IBaoOwnable.sol";
import {IGenesis} from "@harbor/interfaces/IGenesis.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {UpgradeMarketToV4} from "@harbor-script/src/UpgradeMarketToV4.sol";
import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";
import {AnchorUpgradeRun} from "@harbor-script/verify/upgrade-to-v4/AnchorsUpgradeSetUp.sol";

/// @title AnchorUpgradeReadTest
/// @notice What an anchor's 1.4 upgrade is built from, read on a fork of mainnet: the read's refusals of an anchor the
///         upgrade does not take.
contract AnchorUpgradeReadTest is BaoForkTest, HarborForkBlocks {
    // An anchor that holds anything is upgraded only from release 1.3. Before its pause, GOLD's anchor token is held and
    // its markets run release 1.2, unpaused: the read stops at the first holding it reads, the anchor's supply, naming
    // the minter of the peg's first market, which does not report `IMinter_v3`.
    function test_readAnchorUpgrade_stopsAnAnchorHoldingSomethingOffRelease13() public {
        AnchorUpgradeRun upgrade = _runAt(MANAGERS_BEFORE_THEIR_PAUSE);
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

    // An anchor that holds nothing is upgraded only while each of its geneses can still open its market. USD holds
    // nothing before release 1.4. With the genesis of the peg's last market ended by its owner, which mints nothing
    // from a genesis holding nothing, the read passes the open geneses before it and stops at that one.
    function test_readAnchorUpgrade_stopsAnEmptyAnchorWithAnEndedGenesis() public {
        AnchorUpgradeRun upgrade = _runAt(BEFORE_RELEASE_1_4);
        (, Config_MinterMarket[] memory markets) = pegNamed("USD");
        Config_MinterMarket last = markets[markets.length - 1];
        address genesis = upgrade.genesisAddress(last);
        address owner = IBaoOwnable(genesis).owner();
        vm.startPrank(owner);
        IGenesis(genesis).endGenesis();
        vm.stopPrank();
        assertTrue(IGenesis(genesis).genesisIsEnded(), "the last market's genesis has ended");
        assertEq(IERC20(upgrade.peggedTokenAddress("USD")).totalSupply(), 0, "USD's anchor token is not held");
        bytes memory refusal = abi.encodeWithSelector(
            UpgradeMarketToV4.GenesisHasEnded.selector,
            upgrade.genesisKey(last)
        );

        vm.expectRevert(refusal);
        upgrade.read("USD", markets);
    }

    /// @dev The upgrade's read, on a fork of mainnet at `blockNumber`.
    function _runAt(uint256 blockNumber) private returns (AnchorUpgradeRun) {
        createSelectFork("mainnet", blockNumber);
        return new AnchorUpgradeRun();
    }
}
