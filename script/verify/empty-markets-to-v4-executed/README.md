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

The steps of a batch, on a local node and on mainnet, with the optional checks between them, are in
[../README.md](../README.md). This campaign is step 4 for each anchor's upgrade. After GOLD's batch on a local node,
which follows GOLD's emptying there:

```
lib/bao-base/run run-verify empty-markets-to-v4-executed \
  --network mainnet --local --transactions GOLD_UPGRADE=<the transactions run-batch prints> --match-test gold -vv
```

On mainnet, after the signers execute the batch: the same command without `--local`, with
`GOLD_UPGRADE=<the Safe's transaction>`.

The output goes to the terminal. To keep it, add `2>&1 | tee <file>`.

The checks read each anchor's markets after its upgrade's transactions, `GOLD_UPGRADE`, `SILVER_…`, `MCAP_…` or
`USD_…`, replayed. They read no state from before the upgrade. `--match-test gold` (or `silver`, `mcap`, `usd`) runs
one anchor's checks. Without it all four run, and all four anchors' transactions are needed.

[rehearse](rehearse) `--peg GOLD` (or `SILVER`, `MCAP`, `USD`) runs steps 2 to 4 on a running node for one anchor, each
step handing the next the file it wrote ([rehearse-batch](../rehearse-batch)). GOLD's and SILVER's need their emptying
on the node first.

A check fails when the transactions given are not its anchor's upgrade: its minter is then still paused, and its
genesis is the first one, ended.
