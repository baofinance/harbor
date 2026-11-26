# The markets not live, upgraded to release 1.4

The campaign for the 1.4 upgrade of the ten markets that are not live, built by
`script/src/UpgradeMarketToV4.sol`'s entry point for an anchor whose markets hold nothing: GOLD's and SILVER's, once
emptied (`script/verify/gold-silver-emptying/`), and MCAP's and USD's, which never opened. None of them goes live on
anything earlier than 1.4. What the work is for: [doc/gold-silver-second-genesis.md](../../../doc/gold-silver-second-genesis.md).

## What the upgrade does

One Safe batch per anchor, saved by `script/UpgradeMarketsToV4_<PEG>_mainnet.s.sol`:

1. The anchor token upgrades to `PeggedToken_v1`, counting no market, and each market is listed on it. `Minter_v4`
   reads its market's minted count from it, so it goes first.
2. Each market's leveraged token, reserve pool, minter, two pools, manager and genesis upgrade to their 1.4
   implementations, each built by the deploy's own function, then take the settings a deploy writes, queued through
   the deploy's own `write*Settings`. A pool registers only the reward tokens it does not already have.

The build refuses an anchor or a market that holds anything - a token outstanding, a record or a count, a pool's
deposit or reward stream - and a genesis that has ended. A paused contract is read on the implementation it ran
before its pause.

## Running it

```
lib/bao-base/run run-verify empty-markets-to-v4 -vv
```

The output goes to the terminal: to keep it, add `2>&1 | tee <file>`. It forks mainnet at the chain's head, and at the
capture's block, so it needs archival access. Run it before the
batches are built and executed. It runs, at the chain's head, the checks in `test/harness/`, whose setup
(`EmptyAnchorsUpgradeSetUp.sol`) empties each anchor's markets first where they hold anything, then upgrades them.
GOLD's emptying takes its wallet's leveraged token against a refund, as the batch does.

- `EmptyMarketsOpenOnV4AtHead.t.sol` — `EmptyMarketsOpenOnV4Checks`: each upgraded market refuses retail before its
  genesis ends, opens through its genesis, then mints and redeems both its tokens, and harvests at its config's terms
  in the three cases it can meet (no pool deposit, pools holding deposits, a bounty at its ceiling), by
  `MarketHarvestCheck.sol`.
- `UpgradedMarketsMatchANativeDeployAtHead.t.sol` — `UpgradedMarketsMatchANativeDeployChecks`: each upgraded market
  holds the settings a native 1.4 deploy of the same markets holds, deployed beside it under a salt of its own: those
  of its anchor token, minter, reserve pool, tokens, pools, manager and genesis, each read by `MarketSettings.sol`.

The same checks read where the upgrade already ran - a local node after `run-batch`, or mainnet after the Safe batches
are executed - by [empty-markets-to-v4-executed/](../empty-markets-to-v4-executed/README.md).

harbor's permanent suite runs the same checks on every change, forked at a pinned block before the emptying
(`test/upgrade/EmptyMarketsOpenOnV4.t.sol`, `test/upgrade/UpgradedMarketsMatchANativeDeploy.t.sol`).

The comparison reads the roles a deploy grants - the manager's and the genesis's on the minter, the minter's on its
tokens and reserve pool, the manager's on the pools - not every account holding a role, so a role an earlier version
granted to another account is not compared.
