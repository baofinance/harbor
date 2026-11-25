# Verification Scripts

One-shot verification tests for deployments, upgrades, and remediations.
These are NOT regression tests — they validate specific operations and are run
manually before executing the corresponding deployment/upgrade scripts.

Each subdirectory corresponds to a campaign (deployment or upgrade operation).
Documentation that was previously in `doc/fixes/` lives alongside the
verification scripts it relates to.

The campaigns sit outside forge's test directory, where `forge test --match-path` finds nothing and still exits 0. The
campaigns run through bao-base's `lib/bao-base/run run-campaign-test <campaign> <log> <forge arguments>`, which points
forge at the campaign, builds into `out/_campaign` and `cache/_campaign` so the main build's artifacts stay the main
build's, and fails unless at least one test ran.

A campaign whose name ends `-executed` checks a batch's end state on the chain where the batch already ran, a local
node or mainnet, by the same command: `run-campaign-test <campaign> <log> --network <net> [--local] --transactions
<NAME>=<hash>[,<hash>...]... <forge arguments>`. Its checks fork at the batch's first transaction, the state before it,
and replay the batch's transactions (`WhereTheBatchRan.sol`). On a local node `lib/bao-base/run run-batch` prints a
batch's transactions; on mainnet the batch is the Safe's one transaction.

[rehearse-batch](rehearse-batch) runs one batch on the local node by the three commands that run it on mainnet:
`run-script --local --broadcast`, `run-batch`, then its executed campaign with the batch's transactions, each handing
the next the file it wrote. Each executed campaign's `rehearse --peg <PEG>` names its script, its check and its filter
for an anchor. [rehearse-second-genesis](rehearse-second-genesis) starts a node forked from mainnet, runs GOLD's and
SILVER's emptying and the 1.4 upgrade's four anchors through them in mainnet order, and stops the node.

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
`script/EmptyMarkets_SILVER_mainnet.s.sol` and `script/EmptyMarkets_GOLD_mainnet.s.sol`. What it checks and how to run
it: [gold-silver-emptying/README.md](gold-silver-emptying/README.md).

### [gold-silver-emptying-executed/](gold-silver-emptying-executed/)

The same emptying's end state, read where the batch already ran: a local node after `run-batch`, or mainnet after
the Safe batch is executed. The three steps, on each: [gold-silver-emptying-executed/README.md](gold-silver-emptying-executed/README.md).
