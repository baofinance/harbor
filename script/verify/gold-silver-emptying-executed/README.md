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

The steps of a batch, on a local node and on mainnet, with the optional checks between them, are in
[../README.md](../README.md). This campaign is step 4 for GOLD's and SILVER's emptying. After GOLD's batch on a local
node:

```
lib/bao-base/run run-verify gold-silver-emptying-executed --out tmp/emptying-executed/gold \
  --network mainnet --local --transactions GOLD_EMPTYING=<the transactions run-batch prints> \
  --state deployments/local/mainnet/harbor_v1.state.json --state lib/bao-base/deployments/mainnet/state.json \
  --match-contract Gold -vv
```

On mainnet, after the signers execute the batch, the same command differs in three places:
- no `--local`;
- `GOLD_EMPTYING=<the Safe's transaction>`;
- `deployments/mainnet/harbor_v1.state.json` as the first state file.

- `--transactions` gives the batch's transactions. The checks fork at the first, the state before the batch, and
  replay them all, the state after it. So nothing that ran after the batch reaches what they read.
- `--state` names the state files the deploy wrote, which name the emptiers it deployed. The claims name each change
  by their listing.
- `--out` names the folder the listing, the results and each check's reads go in. Give each anchor its own: a run
  removes the reads in its folder first.

The output goes to the terminal. To keep it, add `2>&1 | tee <file>`.

Each anchor has its own transactions, because each anchor is its own batch. `--match-contract Gold` or
`--match-contract Silver` runs one anchor's checks. Without it both run, and both are needed:
`--transactions SILVER_EMPTYING=<…> --transactions GOLD_EMPTYING=<…>`.

The reads at the capture's block are made on mainnet, so `mainnet` needs archival access, on a local node too.

[rehearse](rehearse) `--peg GOLD` (or `SILVER`) runs steps 2 to 4 on a running node for one anchor, each step
handing the next the file it wrote ([rehearse-batch](../rehearse-batch)).

A check fails when the transactions given are not the batch's: the state after is then not an emptied market's.
