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

    /// @notice The block after the frozen-markets capture, script/UpgradeStabilityPool_v2_v3/holders-26248723, where
    ///         the pause took effect: the tests take the capture's block from its manifest, plus one.
    uint256 internal constant FROZEN_MARKETS_PAUSED = 26_248_724;

    /// @notice After the USD markets' oracles were deployed, which `SHARED_FORK_BLOCK` predates.
    uint256 internal constant USD_ORACLES_LIVE = 26_308_489;

    /// @notice A block after the markets' pause and before GOLD's and SILVER's emptying, which the emptying's and the
    ///         1.4 upgrade's tests fork at. They retire, or move to a block after it, once the emptying has executed.
    uint256 internal constant BEFORE_THE_EMPTYING = 26_308_489;

    /// @notice A block before MCAP's and USD's 1.4 upgrade, which the checks of its deploy and of its batches compare
    ///         the node with (script/verify/upgrade-to-v4/). Their markets' contracts read at it as at
    ///         `BEFORE_THE_EMPTYING`. The highest block harbor registers, and so `LATEST`, until a later one is
    ///         registered.
    uint256 internal constant BEFORE_THE_UPGRADE = 26_508_190;

    /// @notice The BTC::stETH rebalance dilution exploit.
    bytes32 internal constant BTC_STETH_EXPLOIT = 0xb8701591c0fa3ee44a9f42379d167261f70e0532f7c0cea6fcda26ef999df3db;

    function _forkBlocks() internal pure virtual override returns (ForkBlock[] memory) {
        ForkBlock[] memory own = new ForkBlock[](6);
        own[0] = ForkBlock("mcap-fxusd-measured", MCAP_FXUSD_MEASURED, bytes32(0));
        own[1] = ForkBlock("frozen-markets-paused", FROZEN_MARKETS_PAUSED, bytes32(0));
        own[2] = ForkBlock("usd-oracles-live", USD_ORACLES_LIVE, bytes32(0));
        own[3] = ForkBlock("before-the-emptying", BEFORE_THE_EMPTYING, bytes32(0));
        own[4] = ForkBlock("before-the-upgrade", BEFORE_THE_UPGRADE, bytes32(0));
        own[5] = ForkBlock("btc-steth-exploit", 0, BTC_STETH_EXPLOIT);
        return _extended(super._forkBlocks(), own);
    }
}
