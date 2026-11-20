# GOLD and SILVER emptied: the end state where the batch ran

The end-state checks of GOLD's and SILVER's emptying, read on a chain where the batch already ran: a local node after
a rehearsal or after `script/run-batch`, or mainnet after the Safe batch is executed. The batches, and the campaign
that builds and executes them on a fork before they are built: [gold-silver-emptying/](../gold-silver-emptying/README.md).

## What it checks

`EmptyMarketsForSecondGenesisExecuted.t.sol` runs the checks in `test/harness/EmptyMarketsForSecondGenesisChecks.sol`
(`AnchorEmptiedChecks`), one test contract per anchor. Each check reads the emptying and the state before the batch at
one block, then the state after it at another, and executes nothing:

- no anchor token or leveraged token outstanding, and each minter counts and records nothing;
- each beneficiary paid exactly what its market's own Minter_v2 redeems for its tokens at the capture's block, and
  nobody paid on the fxUSD market;
- what the minters and pools held of each market's wrapped collateral, less the payments and the refunds, gone to the
  multisig, and none left in them;
- each holding taken gone from its holder, the holder refunded what the emptying lists, the token back on its own
  implementation (GOLD's GOLD::fxUSD leveraged token in `0xf1e7…8060`'s wallet; SILVER takes nothing);
- each pool with no supply and every reward stream record zero;
- each genesis as one before its first deposit;
- every minter, pool, manager and genesis on the pauser, refusing every call.

## Running it

It reads the chain named by `EMPTYING_FORK`, which is an alias from foundry.toml (`local` or `mainnet`) or a URL, and
each anchor's two blocks:

| Variable | The block |
|---|---|
| `GOLD_EMPTYING_BEFORE_BLOCK`, `SILVER_EMPTYING_BEFORE_BLOCK` | before the anchor's batch, or the deploys that came with it |
| `GOLD_EMPTYING_AFTER_BLOCK`, `SILVER_EMPTYING_AFTER_BLOCK` | after the anchor's batch, and nothing else |

Each anchor has its own two blocks, because each anchor is its own batch. GOLD's and SILVER's batches pay the same two
holders in wstETH, so one window over both would count both payments for each holder. `--match-contract Gold` or
`--match-contract Silver` runs one anchor's checks. Without it both run, and both anchors' blocks are needed.

The reads at the capture's block are made on mainnet, so `mainnet` needs archival access whatever `EMPTYING_FORK`
names.

### After a rehearsal on a local node

```
script/anvil --block latest            # in its own terminal
cast block-number --rpc-url local      # SILVER's before block
script/run-script EmptyMarkets_SILVER_mainnet --salt harbor_v1 --network mainnet --local --broadcast
cast block-number --rpc-url local      # SILVER's after block, and GOLD's before block
script/run-script EmptyMarkets_GOLD_mainnet --salt harbor_v1 --network mainnet --local --broadcast
cast block-number --rpc-url local      # GOLD's after block

EMPTYING_FORK=local \
  SILVER_EMPTYING_BEFORE_BLOCK=<n> SILVER_EMPTYING_AFTER_BLOCK=<n> \
  GOLD_EMPTYING_BEFORE_BLOCK=<n> GOLD_EMPTYING_AFTER_BLOCK=<n> \
  script/verify/run-campaign-test script/verify/gold-silver-emptying-executed tmp/emptying-executed/local.log -vv
```

The same works for a saved batch file executed on the node by `script/run-batch <batch.json>`, with the blocks around
it. A batch built for mainnet names the emptiers its build deployed there, so the node must fork mainnet after that
build: `script/anvil --block latest` once the build has run.

### After the Safe batch is executed on mainnet

The after block is the block holding the Safe's execution, and the before block is the one before it. A later block
would see a holder move what it was paid.

```
EMPTYING_FORK=mainnet GOLD_EMPTYING_BEFORE_BLOCK=<n - 1> GOLD_EMPTYING_AFTER_BLOCK=<n> \
  script/verify/run-campaign-test script/verify/gold-silver-emptying-executed tmp/emptying-executed/gold.log \
  --match-contract Gold -vv
```

A check fails when its window holds no batch, or a different one: the state after is then not an emptied market's.
