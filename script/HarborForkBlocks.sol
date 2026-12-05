// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {ForkBlock} from "@bao-script/ForkBlockRegistry.sol";
import {BaoForkBlocks} from "@bao-script/BaoForkBlocks.sol";

/// @title HarborForkBlocks
/// @notice harbor's blocks and transactions, over bao-base's: every block harbor's forks are taken at. A fork-taking
///         test is `<Test> is BaoForkTest, HarborForkBlocks`. A test base another repo inherits does not inherit it.
abstract contract HarborForkBlocks is BaoForkBlocks {
    /// @notice Where the deployed MCAP::fxUSD is measured (test/harness/DeployedMarket.sol): the measurements fork at
    ///         it, so moving it changes their results.
    uint256 internal constant MCAP_FXUSD_MEASURED = 25_272_609;

    /// @notice The last block before the pause of every market's stability pool manager (`Pause_AllStabilityPoolManagers`'
    ///         batch, which took effect at 26,241,030): each minter, pool and manager of GOLD, SILVER and MCAP runs its
    ///         release 1.2 implementation there, which their emptying and restore put it back on. Their batch checks
    ///         compare the node with it, and their deploy and batch checks pass a restore of what a proxy ran there
    ///         (script/verify/gold-silver-emptying/, script/verify/mcap-restore/).
    uint256 internal constant MANAGERS_BEFORE_THEIR_PAUSE = 26_241_029;

    /// @notice The block the pause of every market's minters and pools took effect, for the v3 upgrade: the one after
    ///         the holder capture the upgrade read, script/UpgradeStabilityPool_v2_v3/holders-26248723. The tests take
    ///         the capture's block from its manifest, plus one. GOLD's, SILVER's and MCAP's minters, pools and managers
    ///         are on the pauser there, as their emptying's and restore's deploys find them: those deploy checks
    ///         compare the node with it.
    uint256 internal constant ALL_MARKETS_PAUSED_FOR_V3_UPGRADE = 26_248_724;

    /// @notice After the USD markets' oracles were deployed, which `SHARED_FORK_BLOCK` predates.
    uint256 internal constant USD_ORACLES_LIVE = 26_308_489;

    /// @notice A block after the markets' pause and before GOLD's and SILVER's emptying for a second genesis, which the
    ///         emptying's and the restore's tests fork at. They retire, or move to a block after it, once the emptying
    ///         has executed.
    uint256 internal constant GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS = 26_308_489;

    /// @notice A block before every anchor's upgrade to release 1.4, which the 1.4 upgrade's tests fork at, and which
    ///         the checks of MCAP's and USD's deploy and batches compare the node with (script/verify/upgrade-to-v4/).
    ///         BTC's, ETH's and EUR's minters and managers run release 1.3 there, and each anchor's minters' counts sum
    ///         to its supply. GOLD's, SILVER's and MCAP's markets read at it as at
    ///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, paused. The highest block harbor registers, and so
    ///         `LATEST`, until a later one is registered.
    uint256 internal constant BEFORE_RELEASE_1_4 = 26_508_190;

    /// @notice The BTC::stETH rebalance dilution exploit.
    bytes32 internal constant BTC_STETH_EXPLOIT = 0xb8701591c0fa3ee44a9f42379d167261f70e0532f7c0cea6fcda26ef999df3db;

    function _forkBlocks() internal pure virtual override returns (ForkBlock[] memory) {
        ForkBlock[] memory own = new ForkBlock[](7);
        own[0] = ForkBlock("mcap-fxusd-measured", MCAP_FXUSD_MEASURED, bytes32(0));
        own[1] = ForkBlock("managers-before-their-pause", MANAGERS_BEFORE_THEIR_PAUSE, bytes32(0));
        own[2] = ForkBlock("all-markets-paused-for-v3-upgrade", ALL_MARKETS_PAUSED_FOR_V3_UPGRADE, bytes32(0));
        own[3] = ForkBlock("usd-oracles-live", USD_ORACLES_LIVE, bytes32(0));
        own[4] = ForkBlock(
            "gold-silver-before-emptying-for-second-genesis",
            GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS,
            bytes32(0)
        );
        own[5] = ForkBlock("before-release-1-4", BEFORE_RELEASE_1_4, bytes32(0));
        own[6] = ForkBlock("btc-steth-exploit", 0, BTC_STETH_EXPLOIT);
        return _extended(super._forkBlocks(), own);
    }
}
