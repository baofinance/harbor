# Verification Scripts

The tests of a deployment, upgrade or remediation about to be performed, and the checks of its deploy and its batch
where they ran, each run by hand. They are not regression tests: harbor's permanent suite in `test/` runs on every
change. Each campaign is a folder here, and its README says what it checks.

## Running a campaign

```
lib/bao-base/run run-verify <campaign> [--out <folder>] [<where the batch ran>] <forge arguments>
```

- `<campaign>` is the campaign's folder name here: `empty-markets-to-v4`, not `script/verify/empty-markets-to-v4`.
- forge runs tests only from its test directory: a filter outside it finds nothing and exits 0. `run-verify` points
  forge's test directory at the campaign's folder, and fails unless a test ran.
- It builds into `out/_campaign` and `cache/_campaign`. forge starts its cache afresh when the test directory changes,
  so one shared build would be recompiled in full each time a test run and a campaign run follow each other.
- Its files go in `tmp/<campaign>/`, or the folder `--out` names: forge's results, the listing `--state` writes, and
  each check's reads.
- Its output goes to the terminal. To keep it, add `2>&1 | tee <file>`.

A campaign whose name ends `-executed` checks a batch on the chain where the batch already ran: a local node or
mainnet. It is told where: `--network <net> [--local] --transactions <NAME>=<hash>[,<hash>...]`. Its checks fork at the
batch's first transaction, the state before it, and replay the batch's transactions (`WhereTheBatchRan.sol`).

## The checks of a script

A script whose deploy and batch have checks of their own names them after itself, `<Script>_Deploy` and
`<Script>_Batch`, anywhere in this folder. Each reads the node the deploy or the batch ran on, and deploys, builds and
executes nothing:

```
lib/bao-base/run verify-script <Script> --salt harbor_v1 --network mainnet [--local] <forge arguments>
lib/bao-base/run verify-batch <batch file> --network mainnet [--local] --block <n> <forge arguments>
```

- `verify-script` runs `<Script>_Deploy` at the node's head, with the newest batch file the script saved there.
- `verify-batch` runs `<Script>_Batch` at block n. It first checks that block n holds the batch file's calls, and
  writes the transfers their execution logged to `transfers.tsv`.
- Each writes the listing of the node's state files, forge's results and each check's readings in
  `tmp/verify/<check>/`, and fails unless a test ran.

GOLD's and SILVER's emptying have them: [gold-silver-emptying/](gold-silver-emptying/README.md).

## A batch on a local node, step by step

Each step is one command. The optional checks between them show what a step did. A step's output names the file the
next step takes.

### 0. Before the node: the in-memory checks (optional)

Neither needs a node. Each builds the batch with the builder in `script/src/` that the script calls, then executes it
as the multisig on a fork held in memory.

```
yarn test --match-path 'test/upgrade/*'
lib/bao-base/run run-verify <campaign> <its options>
```

- The first runs harbor's permanent tests of the upgrade, at a pinned block, as CI does.
- The second runs a campaign at the chain's head, where the operation has one: the 1.4 upgrade's
  `empty-markets-to-v4`. The campaign's README gives its options.

### 1. Start the node

In a terminal of its own:

```
lib/bao-base/run anvil --network mainnet --block latest --state copy
```

- It forks mainnet at its head and impersonates every account.
- `--state copy` makes `deployments/local/mainnet/` a copy of `deployments/mainnet/`'s state files, and empties its
  batch folder.
- It listens on port 8545. foundry.toml's `local` alias reads `LOCAL_URL`, which must name it: `http://localhost:8545`.
- A wallet or a UI can connect to it there, chain id 1, at any step.
- Ctrl-C stops it, and what it held is gone. The next node starts again at step 1.

### 2. Deploy and save the batch

Optional, a dry run first: the same command without `--broadcast`.

```
lib/bao-base/run run-script <Script> --salt harbor_v1 --network mainnet --local
```

- forge simulates the run on the node and deploys nothing.
- It saves the batch in `deployments/local/mainnet/batch/`, for review only: its calls can target contracts that were
  never deployed.
- It still prepares the node, as every local run does: it sends BaoFactory's owner 1 ETH, and makes anvil's first
  account a BaoFactory operator.

Then the deploy:

```
lib/bao-base/run run-script <Script> --salt harbor_v1 --network mainnet --local --broadcast
```

- It deploys what the batch needs and saves the batch. It executes nothing.
- It writes `deployments/local/mainnet/harbor_v1.state.json`, which names each contract it deployed.
- forge records the deploy's transactions in `broadcast/<Script>.s.sol/1/run-latest.json`.
- It ends by naming each batch file it saved, in the `run-batch` command that executes them.

Optional, what it deployed:
- The state file's new entries give each contract's address and type.
- `cast code <address> --rpc-url local` shows the code at an address.
- The batch file is what the signers load in the Safe app: each call's `to`, `value` and `data`.
- Where the script has checks, the deploy's: `lib/bao-base/run verify-script <Script> --salt harbor_v1 --network
  mainnet --local -vv`.

### 3. Execute the batch

```
lib/bao-base/run run-batch <the batch file step 2 names> --network mainnet --local
```

- It sends each call as the multisig, then mines them all into one block. The batch lands whole or not at all.
- It prints the block, the batch's transactions, comma-separated, as a campaign's `--transactions` takes them, and the
  `verify-batch` command that checks the batch at that block.

Optional: the node now holds the state after the batch. Read it with `cast call <address> <signature> --rpc-url local`,
or through a UI.

### 4. Check the batch where it ran

Where the script has checks, at the block step 3 printed:

```
lib/bao-base/run verify-batch <the batch file step 2 names> --network mainnet --local --block <n> -vv
```

Otherwise, the operation's campaign of the batch where it ran:

```
lib/bao-base/run run-verify <campaign>-executed --network mainnet --local \
  --transactions <NAME>=<the transactions step 3 printed> [--out <folder>] <filter> -vv
```

- `--network mainnet --local` names the node as the chain the checks read.
- `--transactions` gives the batch's transactions, under the name the checks read them by.
- `<filter>` runs one anchor's checks.

### 5. The next batch

Run steps 2 to 4 for each batch, on the same node, in the order the batches run on mainnet:

| Batch | Script | Step 2's check | Step 4's check |
|---|---|---|---|
| SILVER's emptying | `EmptyMarkets_SILVER_mainnet` | `verify-script` | `verify-batch` |
| GOLD's emptying | `EmptyMarkets_GOLD_mainnet` | `verify-script` | `verify-batch` |
| GOLD's 1.4 upgrade | `UpgradeMarketsToV4_GOLD_mainnet` | none | `empty-markets-to-v4-executed`, `GOLD_UPGRADE`, `--match-test gold` |
| SILVER's 1.4 upgrade | `UpgradeMarketsToV4_SILVER_mainnet` | none | `empty-markets-to-v4-executed`, `SILVER_UPGRADE`, `--match-test silver` |
| MCAP's 1.4 upgrade | `UpgradeMarketsToV4_MCAP_mainnet` | none | `empty-markets-to-v4-executed`, `MCAP_UPGRADE`, `--match-test mcap` |
| USD's 1.4 upgrade | `UpgradeMarketsToV4_USD_mainnet` | none | `empty-markets-to-v4-executed`, `USD_UPGRADE`, `--match-test usd` |

- Give each run of a campaign its own `--out` folder, such as `tmp/upgrade-executed/gold`: a run removes the checks'
  reads in its folder first. `verify-script` and `verify-batch` write to a folder named after the check.
- A 1.4 upgrade's build refuses a market that holds anything. So GOLD's and SILVER's need their emptying on the node
  first.

## A batch on mainnet

The same steps, without `--local`, with the signers in place of step 3.

1. Optional: step 0's in-memory checks, and a dry run on mainnet, `run-script <Script> --salt harbor_v1 --network
   mainnet`. A mainnet dry run saves its batch in `deployments/mainnet/batch/`, which git tracks: delete the file after
   review.
2. Deploy and save the batch:
   ```
   lib/bao-base/run run-script <Script> --salt harbor_v1 --network mainnet --broadcast --account <name>
   ```
   It writes `deployments/mainnet/harbor_v1.state.json` and saves the batch in `deployments/mainnet/batch/`.
   `git diff deployments/mainnet/` shows what the state file gained. Where the script has checks, the deploy's:
   `lib/bao-base/run verify-script <Script> --salt harbor_v1 --network mainnet -vv`.
3. The signers execute the batch file in the Safe app: one transaction.
4. Check the batch where it ran. Where the script has checks, at the block of the Safe's execution:
   ```
   lib/bao-base/run verify-batch <the batch file> --network mainnet --block <n> -vv
   ```
   Otherwise, the operation's campaign:
   ```
   lib/bao-base/run run-verify <campaign>-executed --network mainnet \
     --transactions <NAME>=<the Safe's transaction> [--out <folder>] <filter> -vv
   ```

## Deployed on mainnet, executed first on a local node

A batch saved on mainnet can be executed on a node before the signers execute it:

1. On mainnet, step 2: the deploy.
2. A fresh node, forked after the deploy: step 1. `--state copy` copies the state files the deploy wrote.
3. On the node, step 3 with the mainnet batch file: `lib/bao-base/run run-batch deployments/mainnet/batch/<file>
   --network mainnet --local`.
4. On the node, step 4.
5. After the signers execute the batch on mainnet, step 4 against mainnet.

GOLD's and SILVER's 1.4 deploys are refused on mainnet until their emptying has been executed there. Before that, run
a 1.4 upgrade wholly on the node, after the emptying: steps 2 to 4.

## Campaigns

### [empty-markets-to-v4/](empty-markets-to-v4/)

The 1.4 upgrade of the ten markets not live - GOLD's and SILVER's once emptied, MCAP's and USD's - one Safe batch per
anchor, by `script/src/UpgradeMarketToV4.sol`. What it checks and how to run it:
[empty-markets-to-v4/README.md](empty-markets-to-v4/README.md).

### [empty-markets-to-v4-executed/](empty-markets-to-v4-executed/)

The same upgrade's checks, read where its batches already ran: a local node after `run-batch`, or mainnet after the
Safe batches are executed: [empty-markets-to-v4-executed/README.md](empty-markets-to-v4-executed/README.md).

### [gold-silver-emptying/](gold-silver-emptying/)

The emptying of GOLD's and SILVER's paused markets for a second genesis, one Safe batch per anchor, by
`script/EmptyMarkets_SILVER_mainnet.s.sol` and `script/EmptyMarkets_GOLD_mainnet.s.sol`: the checks of each script's
deploy and of its batch, read on the node they ran on. What they check and how to run them:
[gold-silver-emptying/README.md](gold-silver-emptying/README.md).

### [deployment-state/](deployment-state/)

Every proxy address `deployments/mainnet/harbor_v1.state.json` records is the address its salt derives to, read from
BaoFactory at a pinned block: `lib/bao-base/run run-verify deployment-state`.

## Retired campaigns

Campaigns whose operation has been carried out are kept, no longer compiled, under `deprecated/script/verify/`:
- the Minter v1→v2 and StabilityPool v1→v2 upgrades;
- the ETH::fxUSD SPL remediation;
- the live markets' upgrade to Minter_v3, StabilityPool_v3 and StabilityPoolManager_v2, and its pre-flight
  (`sp-v3-reward-divisor-migration`);
- the figures and the compensation tests of the 2026-10-16 rebalance dilution exploits (`incidents`);
- the check of the roles each market's StabilityPoolManager and genesis hold on its minter (`roles`).

The StabilityPool v3 accumulator force-migration (`sp-v3-migration`, with its script
`deprecated/script/Remediate_Accumulators.s.sol`) is kept there too. The v3 upgrade's rehearsal tests are kept under
`deprecated/tests/toolchain/`.

Holder captures, which the emptying and the 1.4 upgrade read, are taken with
[`script/holders/capture-holders`](../holders/capture-holders) and read with
[`HolderCaptureLib.sol`](../holders/HolderCaptureLib.sol) beside it.
