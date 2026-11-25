# GOLD and SILVER emptied: the end state where the batch ran

The end-state checks of GOLD's and SILVER's emptying, read on a chain where the batch already ran: a local node after
`run-batch`, or mainnet after the Safe batch is executed. The batches, and the campaign that builds and executes them on
a fork before they are built: [gold-silver-emptying/](../gold-silver-emptying/README.md).

## What it checks

`EmptyMarketsForSecondGenesisExecuted.t.sol` runs the checks in `test/harness/EmptyMarketsForSecondGenesisChecks.sol`
(`AnchorEmptiedChecks`), one test contract per anchor. Each check forks at the batch's first transaction, where it
reads the emptying and the state before the batch, then replays the batch's transactions (`../WhereTheBatchRan.sol`)
and reads the state after it:

- no anchor token or leveraged token outstanding, and each minter counts and records nothing;
- each beneficiary paid exactly what its market's own Minter_v2 redeems for its tokens at the capture's block, and
  nobody paid on the fxUSD market;
- what the minters and pools held of each market's wrapped collateral, less the payments and the refunds, gone to the
  multisig, and none left in them;
- each holding taken gone from its holder, the holder refunded what the emptying lists, the token back on its own
  implementation (GOLD's GOLD::fxUSD leveraged token in `0xf1e7…8060`'s wallet; SILVER takes nothing);
- each pool with no supply and every reward stream record zero;
- each genesis as one before its first deposit;
- every minter, pool, manager and genesis on the pauser, refusing every call;
- every change the replayed transactions make to the anchor's deployment claimed with the value it ends with
  (`../gold-silver-emptying/EmptyingClaims.sol`), its reads named by the listing of the state files `--state` gives.

## Running it

Each anchor's emptying is three steps, by the same commands on a local node and on mainnet: `--local` is the
difference, and step 2, which on mainnet is the signers'.

On a local node, started fresh in a terminal of its own
(`lib/bao-base/run anvil --network mainnet --block latest --state copy`):

```
lib/bao-base/run run-script EmptyMarkets_GOLD_mainnet --salt harbor_v1 --network mainnet --local --broadcast
lib/bao-base/run run-batch <each file it names>
lib/bao-base/run run-campaign-test script/verify/gold-silver-emptying-executed tmp/emptying-executed/gold.log \
  --network mainnet --local --transactions GOLD_EMPTYING=<the transactions run-batch prints> \
  --state deployments/local/mainnet/harbor_v1.state.json --state lib/bao-base/deployments/mainnet/state.json \
  --match-contract Gold -vv
```

On mainnet:

```
lib/bao-base/run run-script EmptyMarkets_GOLD_mainnet --salt harbor_v1 --network mainnet --broadcast --account <name>
# the signers execute the file it names in the Safe app: one transaction
lib/bao-base/run run-campaign-test script/verify/gold-silver-emptying-executed tmp/emptying-executed/gold.log \
  --network mainnet --transactions GOLD_EMPTYING=<the Safe's transaction> \
  --state deployments/mainnet/harbor_v1.state.json --state lib/bao-base/deployments/mainnet/state.json \
  --match-contract Gold -vv
```

- **Step 1** deploys and saves the batch, and executes nothing. It ends by naming each batch it saved.
- **Step 2** executes the batch. On a local node, `run-batch` sends each call as the multisig, mines them into one
  block, and prints the batch's transactions.
- **Step 3** checks the end state. `--network`, with `--local` on the node, names the chain the checks read.
  `--transactions` gives the batch's transactions: the checks fork at the first, the state before the batch, and
  replay them all, the state after it, so nothing that ran after the batch reaches what they read. `--state` names
  the state files step 1 wrote, which name the emptiers it deployed: the claims name each change by their listing.

Each anchor has its own transactions, because each anchor is its own batch. `--match-contract Gold` or
`--match-contract Silver` runs one anchor's checks. Without it both run, and both are needed:
`--transactions SILVER_EMPTYING=<…> --transactions GOLD_EMPTYING=<…>`.

The reads at the capture's block are made on mainnet, so `mainnet` needs archival access, on a local node too.

The batch built for mainnet can be executed on a local node before the signers execute it: after step 1 has run on
mainnet, fork it (`lib/bao-base/run anvil --network mainnet --block latest --state copy`), then run steps 2 and 3 with
`--local`, on the mainnet file.

[rehearse](rehearse) `--peg GOLD` (or `SILVER`) runs the three steps on the local node for one anchor, each step
handing the next the file it wrote ([rehearse-batch](../rehearse-batch)).
[rehearse-second-genesis](../rehearse-second-genesis) starts a node and runs them for both anchors' emptying and the
1.4 upgrade's four anchors, in mainnet order.

A check fails when the transactions given are not the batch's: the state after is then not an emptied market's.
