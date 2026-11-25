# The markets not live, upgraded to release 1.4: checked where the upgrade ran

The checks of the 1.4 upgrade of the ten markets not live - GOLD's and SILVER's once emptied, MCAP's and USD's - read
on a chain where the upgrade's batches already ran: a local node after `run-batch`, or mainnet after the Safe batches
are executed. The upgrade, and the campaign that builds and executes it on a fork before it is built:
[empty-markets-to-v4/](../empty-markets-to-v4/README.md).

## What it checks

The checks in `test/harness/`, on each anchor's markets as the chain holds them after its upgrade: forked at the
upgrade's first transaction, its transactions replayed (`../WhereTheBatchRan.sol`). They act on a fork of that chain, so
nothing is sent to it:

- `EmptyMarketsOpenOnV4Executed.t.sol` — `EmptyMarketsOpenOnV4Checks`: each upgraded market refuses retail before its
  genesis ends, opens through its genesis, then mints and redeems both its tokens, and harvests at its config's terms
  in the three cases it can meet.
- `UpgradedMarketsMatchANativeDeployExecuted.t.sol` — `UpgradedMarketsMatchANativeDeployChecks`: each upgraded market
  holds the settings a native 1.4 deploy of the same markets, made beside it, holds.

## Running it

Each anchor's upgrade is three steps, by the same commands on a local node and on mainnet: `--local` is the
difference, and step 2, which on mainnet is the signers'.

On a local node, started fresh in a terminal of its own
(`lib/bao-base/run anvil --network mainnet --block latest --state copy`), after GOLD's emptying:

```
lib/bao-base/run run-script UpgradeMarketsToV4_GOLD_mainnet --salt harbor_v1 --network mainnet --local --broadcast
lib/bao-base/run run-batch <each file it names>
lib/bao-base/run run-campaign-test script/verify/empty-markets-to-v4-executed tmp/v4-executed/gold.log \
  --network mainnet --local --transactions GOLD_UPGRADE=<the transactions run-batch prints> --match-test gold -vv
```

On mainnet:

```
lib/bao-base/run run-script UpgradeMarketsToV4_GOLD_mainnet --salt harbor_v1 --network mainnet --broadcast --account <name>
# the signers execute the file it names in the Safe app: one transaction
lib/bao-base/run run-campaign-test script/verify/empty-markets-to-v4-executed tmp/v4-executed/gold.log \
  --network mainnet --transactions GOLD_UPGRADE=<the Safe's transaction> --match-test gold -vv
```

Step 1 deploys and saves the batch, and executes nothing; it ends by naming each batch it saved. On a local node,
`run-batch` sends each call as the multisig, mines them into one block, and prints the batch's transactions. The checks
read each anchor's markets after its upgrade's transactions, `GOLD_UPGRADE`, `SILVER_…`, `MCAP_…` or `USD_…`, replayed:
they read no state from before the upgrade. `--match-test gold` (or `silver`, `mcap`, `usd`) runs one anchor's checks;
without it all four run, and all four anchors' transactions are needed.

[rehearse](rehearse) `--peg GOLD` (or `SILVER`, `MCAP`, `USD`) runs the three steps on the local node for one anchor,
each step handing the next the file it wrote ([rehearse-batch](../rehearse-batch)); GOLD's and SILVER's need their
emptying on the node first. [rehearse-second-genesis](../rehearse-second-genesis) starts a node and runs them for the
emptying's two anchors and this upgrade's four, in mainnet order.

A check fails when the transactions given are not its anchor's upgrade: its minter is then still paused, and its
genesis is the first one, ended.
