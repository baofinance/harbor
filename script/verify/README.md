# Verification Scripts

The checks of a script's deploy and of its batch, read on the node they ran on, each run by hand. They are not
regression tests: harbor's permanent suite in `test/` runs on every change. Each operation's checks are a folder here,
and its README says what they check.

## The checks of a script

A script whose deploy and batch have checks of their own names them after itself, `<Script>_Deploy` and
`<Script>_Batch`, anywhere in this folder. Each reads the node the deploy or the batch ran on, and deploys, builds and
executes nothing:

```
lib/bao-base/run verify-script <Script> --salt harbor_v1 --network mainnet [--local] <forge arguments>
lib/bao-base/run verify-batch <batch file> --network mainnet [--local] --block <n> <forge arguments>
```

- `verify-script` runs `<Script>_Deploy` at the node's head, with the newest batch file the script saved there. Once
  a batch has run after the deploy, `--block <n>` names the block the deploy left the node at, which the check reads.
- `verify-batch` runs `<Script>_Batch` at block n. It first checks that block n holds the batch file's calls. It
  writes the execution's transactions to `transactions.tsv`, the transfers they logged to `transfers.tsv`, their role
  updates to `role-updates.tsv`, and the accounts those name to `parties.tsv`. The check replays the transactions to
  find each slot they wrote, and writes the ether they moved to `ether.tsv`.
- Each compares the code of every implementation the batch installs, and of each library it links, with the build's,
  each code asked of the node. An implementation that each proxy it goes into ran at a block the check names for a
  restore, read on mainnet, restores code that proxy ran, and is not compared.
- Each check reads its contracts at a reference block of mainnet and on the node: a deploy's check at the state the
  deploy found, a batch's before the activity began. The command writes the changes
  between the two: an entry a line per reading whose value differs, with its value at each, `(absent)` where one has
  none, a blank line between contracts and before each section. A view that reverts reads as the error the check's
  build has for it, its arguments decoded, `reverted GenesisIsNotEnded()`; revert data no error of the build decodes
  stays in hex.
  It compares them, with the execution's transfers, role updates and ether, every address named, with the file a
  reviewer approved beside the check, `<Script>_Deploy.<folder>.approved.toml` or
  `<Script>_Batch.<folder>.approved.toml`: a TOML array for each section, `names`, `rules`, `state`, then, for a
  batch, `transfers`, `roles` and `ether`. Every entry is a row of values on a line of its own, ending with a comma,
  values in single quotes. A whole number of 10,000 or more is written as forge and cast print it,
  `8711264274495421 [8.711e15]`, the short form alone where it holds every figure, `1e18`. `#` starts a note. The comparison reads the values, so notes, blank lines, spacing and the
  kind of quote take no part: a Tab an editor turns into spaces changes nothing. Each section's opening line is
  followed by a note naming its columns.
  An address the approved
  file does not name is proposed one, marked `# proposed`: a contract's key or an implementation's label from the
  state files, else a name the check knows (`CheckNamesLib`: the multisig, the collateral tokens, each market's price
  oracle), `address(0)`, or `address(` and its first four hex digits `)`, more digits where those are taken. A rule
  in the approved file's `rules` section takes many changes at once, counting them: four Python regular expressions,
  for the contract, the reading, the value before and the value after, each matching the whole field, then the count.
  SILVER's genesis views that revert once the genesis is reset are
  `['SILVER::.*::genesis', 'claimable\(.*\)', '.*', 'reverted GenesisIsNotEnded\(\)', 46],`:
  single quotes take each backslash as written. The
  first matching rule takes a change; the count is compared, and the changes each rule took are listed in the check
  folder's `ruled.tsv`. A fact that needs logic (an amount computed, values related to each other) is asserted by a
  forge test in the check, which the rule's note names. The
  first run writes the approved file with nothing approved, so its diff is every change. A difference fails the
  command, prints the diff, and leaves `<...>.received.toml` beside the approved file, which git ignores (`yarn
  doctor` reports one it does not); the command prints the `git difftool` line that opens both in the reviewer's diff
  tool, where approving is saving the received lines, with their notes, into the approved file. A file the command
  cannot read is refused: one that is not TOML with the line and column where the parser stopped, a line in the wrong
  form quoted, with how its entry is written.
- forge runs tests only from its test directory: a filter outside it finds nothing and exits 0. Each command points
  forge's test directory at this folder, and fails unless a test ran.
- Each builds into `out/_verify` and `cache/_verify`. forge starts its cache afresh when the test directory changes,
  so one shared build would be recompiled in full each time a test run and a check run follow each other.
- Each writes the listing of the node's state files, forge's results and each check's readings in
  `tmp/verify/<check>/`, or the folder `--out` names.
- Its output goes to the terminal. To keep it, add `2>&1 | tee <file>`.

GOLD's and SILVER's emptying have them: [gold-silver-emptying/](gold-silver-emptying/README.md). So do MCAP's restore,
[mcap-restore/](mcap-restore/), and the 1.4 upgrade of MCAP, USD, BTC, ETH and EUR:
[upgrade-to-v4/](upgrade-to-v4/README.md).

## A batch on a local node, step by step

Each step is one command. The optional checks between them show what a step did. A step's output names the file the
next step takes.

### 0. Before the node: the in-memory tests (optional)

```
yarn test --match-path 'test/upgrade/*'
```

harbor's permanent tests of the upgrade, at a pinned block, as CI runs them. Each builds the batch with the builder in
`script/src/` that the script calls, then executes it as the multisig on a fork held in memory. No node is needed.

### 1. Start the node

In a terminal of its own, from harbor's folder, the one the other commands run from:

```
lib/bao-base/run anvil --network mainnet --block latest --state copy
```

- It forks mainnet at its head and impersonates every account.
- `--state copy` makes `deployments/local/mainnet/` a copy of `deployments/mainnet/`'s state files, and empties its
  batch folder. It acts on the folder of the project it runs in, and prints that folder's full path.
- The `--local` commands below refuse a `deployments/local/mainnet/` that records a contract the node holds no code
  at, naming each: a node started from another folder, or with `--state keep`, leaves it describing an earlier node.
- It listens on port 8545. foundry.toml's `local` alias reads `LOCAL_URL`, which must name it: `http://localhost:8545`.
- A wallet or a UI can connect to it there, chain id 1, at any step.
- Ctrl-C stops it, and what it held is gone. The next node starts again at step 1.
- No price feed is updated on it. The first `--local` command has it stamp each new block 12 seconds after the last,
  whatever the wall clock, so a feed goes stale only after its heartbeat's worth of blocks: ETH/USD's is an hour, 300
  blocks, less the feed's age at the fork. A view that reads a stale feed reverts `StaleFeedData`; a new node starts
  afresh.
- A second node beside it, for a trial: `anvil --fork-url mainnet --auto-impersonate --port <p>`, with
  `LOCAL_URL=http://127.0.0.1:<p>`. A fork of a local node does not overwrite forge's cached mainnet state:
  each cache entry records the host it came from.

### 2. Deploy and save the batch

Optional, a dry run first: the same command without `--broadcast`.

```
lib/bao-base/run run-script <Script> --salt harbor_v1 --network mainnet --local
```

- forge simulates the run on the node and deploys nothing.
- It saves the batch in `deployments/local/mainnet/batch/`, for review only: its calls can target contracts that were
  never deployed.
- It still prepares the node, as every local run does: it has the node stamp each new block 12 seconds after the
  last, sends BaoFactory's owner 1 ETH, and makes anvil's first account a BaoFactory operator.

Then the deploy:

```
lib/bao-base/run run-script <Script> --salt harbor_v1 --network mainnet --local --broadcast
```

- It deploys what the batch needs and saves the batch. It executes nothing.
- It writes `deployments/local/mainnet/harbor_v1.state.json`, which names each contract it deployed.
- forge records the deploy's transactions in `broadcast/<Script>.s.sol/1/run-latest.json`, and the run prints them.
- It ends by naming each batch file it saved, in the `run-batch` command that executes them.

Where the script has checks, the deploy's:

```
lib/bao-base/run verify-script <Script> --salt harbor_v1 --network mainnet --local -vv
```

Optional, what it deployed:
- The state file's new entries give each contract's address and type.
- `cast code <address> --rpc-url local` shows the code at an address.
- The batch file is what the signers load in the Safe app: each call's `to`, `value` and `data`.

### 3. Execute the batch

```
lib/bao-base/run run-batch <the batch file step 2 names> --network mainnet --local
```

- It sends each call as the multisig, then mines them all into one block. The batch lands whole or not at all.
- It prints the block, the batch's transactions, and the `verify-batch` command that checks the batch at that block.

Optional: the node now holds the state after the batch. Read it with `cast call <address> <signature> --rpc-url local`,
or through a UI.

### 4. Check the batch where it ran

Where the script has checks, at the block step 3 printed:

```
lib/bao-base/run verify-batch <the batch file step 2 names> --network mainnet --local --block <n> -vv
```

### Steps 2 to 4 in one command

```
lib/bao-base/run run-and-verify <Script> --salt harbor_v1 --network mainnet --local --broadcast -vv
```

- It runs the deploy, its check at the deploy's block, then each batch the deploy saved and its check at the block the
  batch landed in.
- Each step's section opens with the command that does that step alone, its block included.
- `-vv`, and any other forge argument, goes to both checks.
- Without `--broadcast` nothing is sent: the deploy is a dry run, and the command stops after it.
- A failed deploy or batch stops it. A failed check does not: the batch still runs, so one run leaves both received
  files to review.
- What the node holds already is not run again: the deploy, when the node holds each transaction of one of forge's
  records of the script's broadcasts; a batch, when a block after the deploy holds it. So, after approving the received
  files, the same command runs the checks alone. A deploy that sends no transaction (MCAP's restore) leaves forge no
  record: it is found by its newest save of batches, at the block stamped with the time they were built at.
- It ends with each step's result, and fails when any step did. Its last line is the command that does the same on
  mainnet.

### 5. The next batch

Run steps 2 to 4 for each batch, on the same node, in the order the batches run on mainnet:

| Batch | Script | Step 2's check | Step 4's check |
|---|---|---|---|
| SILVER's emptying | `EmptyMarkets_SILVER_mainnet` | `verify-script` | `verify-batch` |
| GOLD's emptying | `EmptyMarkets_GOLD_mainnet` | `verify-script` | `verify-batch` |
| MCAP's restore | `RestoreMarkets_MCAP_mainnet` | `verify-script` | `verify-batch` |
| GOLD's 1.4 upgrade | `UpgradeMarketsToV4_GOLD_mainnet` | none | none |
| SILVER's 1.4 upgrade | `UpgradeMarketsToV4_SILVER_mainnet` | none | none |
| MCAP's 1.4 upgrade | `UpgradeMarketsToV4_MCAP_mainnet` | `verify-script` | `verify-batch` |
| USD's 1.4 upgrade | `UpgradeMarketsToV4_USD_mainnet` | `verify-script` | `verify-batch` |

- The two emptyings and MCAP's restore touch different contracts, and run in any order. Each leaves its markets on
  release 1.2, none paused. The 1.4 upgrades come after them, in a project of their own.
- GOLD's and SILVER's 1.4 batches have no checks yet: each check compares the node with a block of mainnet before its
  activity, and theirs is a block after their emptying has executed on mainnet, which is registered then. CI tests
  their upgrade in memory (`test/upgrade/`).
- A 1.4 upgrade's build refuses an anchor that holds anything off release 1.3. So GOLD's and SILVER's need their
  emptying on the node first.

## A batch on mainnet

The same steps, without `--local`, with the signers in place of step 3.

1. Optional: step 0's in-memory tests, and a dry run on mainnet, `run-script <Script> --salt harbor_v1 --network
   mainnet`. A mainnet dry run saves its batch in `deployments/mainnet/batch/`, which git tracks: delete the file after
   review.
2. Deploy and save the batch:
   ```
   lib/bao-base/run run-script <Script> --salt harbor_v1 --network mainnet --broadcast --account <name>
   ```
   It writes `deployments/mainnet/harbor_v1.state.json` and saves the batch in `deployments/mainnet/batch/`.
   `git diff deployments/mainnet/` shows what the state file gained. Where the script has checks, the deploy's:
   `lib/bao-base/run verify-script <Script> --salt harbor_v1 --network mainnet -vv`. Run it again just before the
   signers execute the batch: it reads the chain as the batch will meet it.
3. The signers execute the batch file in the Safe app: one transaction.
4. Where the script has checks, the batch's, at the block of the Safe's execution:
   ```
   lib/bao-base/run verify-batch <the batch file> --network mainnet --block <n> -vv
   ```

### Steps 2 to 4 in one command, on mainnet

```
lib/bao-base/run run-and-verify <Script> --salt harbor_v1 --network mainnet --broadcast --account <name> -vv
```

- The first run deploys, checks the deploy at its block, then stops at the first batch: it names the batch file for the
  Safe app, and the command to run again once the signers have executed it.
- The next run finds the deploy and each batch the Safe executed, and checks each at its block. It stops again at the
  next batch the Safe has not executed.
- It finds the deploy in forge's records, `broadcast/<Script>.s.sol/1/`, which a local run of the script writes to as
  well: the deploy is the newest record whose every transaction mainnet holds.
- It finds a batch by the multisig's Safe nonce, which each execution raises by one: about 16 reads of the nonce per
  execution after the deploy.
- Without `--broadcast` the deploy is a dry run, which saves its batch in `deployments/mainnet/batch/`, which git
  tracks: delete the file after review.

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

## Checks

### [gold-silver-emptying/](gold-silver-emptying/)

The emptying of GOLD's and SILVER's paused markets for a second genesis, one Safe batch per anchor, by
`script/EmptyMarkets_SILVER_mainnet.s.sol` and `script/EmptyMarkets_GOLD_mainnet.s.sol`: the checks of each script's
deploy and of its batch, read on the node they ran on. What they check and how to run them:
[gold-silver-emptying/README.md](gold-silver-emptying/README.md).

### [mcap-restore/](mcap-restore/)

The restore of MCAP's two paused markets to the implementations they ran before the pause, one Safe batch, by
`script/RestoreMarkets_MCAP_mainnet.s.sol`, which deploys nothing: the checks of its deploy and of its batch, read on
the node they ran on (`RestoreMarketsChecks.sol`). The batch check runs the end state CI runs
(`test/upgrade/RestorePausedMarkets.t.sol`) just after the batch's execution: each minter, pool and manager on the
implementation it ran before the pause, and a retail mint and a rebalance refused (`EmptyRelease12MarketChecks.sol`, in
this folder's parent). Both checks compare the node with mainnet at `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE`, the markets paused, as the
deploy and the batch find them: the batch's approved file holds each implementation the batch puts back, and each view
the pauser hid answering again. Run them as the steps above give, with `RestoreMarkets_MCAP_mainnet` as the script.

### [upgrade-to-v4/](upgrade-to-v4/)

The upgrade of an anchor's markets to release 1.4, one Safe batch per anchor, by
`script/UpgradeMarketsToV4_<PEG>_mainnet.s.sol`: the checks of each script's deploy and of its batch, read on the node
they ran on, for MCAP and USD, whose markets are empty, and for BTC, ETH and EUR, whose markets are live. What they
check and how to run them: [upgrade-to-v4/README.md](upgrade-to-v4/README.md).

## Retired campaigns

The campaigns of operations already carried out are kept, no longer compiled, under `deprecated/script/verify/`:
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
