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

Campaigns whose operation has been carried out - the Minter v1→v2 and StabilityPool v1→v2 upgrades, the ETH::fxUSD SPL
remediation, the live markets' upgrade to Minter_v3, StabilityPool_v3 and StabilityPoolManager_v2 - are kept, no longer
compiled, under `deprecated/script/verify/`, and so is the StabilityPool v3 accumulator force-migration
(`sp-v3-migration`, with its script `deprecated/script/Remediate_Accumulators.s.sol`). The v3 upgrade's rehearsal tests
are kept under `deprecated/tests/toolchain/`.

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

### [sp-v3-reward-divisor-migration/](sp-v3-reward-divisor-migration/)

StabilityPool v2→v3 pre-flight: whether every deployed pool can migrate through `StabilityPool_v3_Upgrader` with a
holder capture.

- `StabilityPoolMigrationPreflight.t.sol` — measures each pool's ledger gap against a holder capture, which must be
  within rounding either side of zero (the rule the upgrade applies), and its supply against the ceiling v3 enforces
- `run-migration-preflight --holders-dir <capture>` — runs it (needs `MAINNET_RPC_URL`, archival at the capture's block)

Holder captures, which the v3 pre-flight, the v3 upgrade and the incident reports read, are taken with
[`script/holders/capture-holders`](../holders/capture-holders) and read with
[`HolderCaptureLib.sol`](../holders/HolderCaptureLib.sol) beside it.

### [incidents/](incidents/)

The figures of an incident report, generated from the chain so none is copied by hand.

- `RebalanceDilutionReport.t.sol` — one report per exploited market (BTC::stETH, EUR::stETH), each on a fork at its
  2026-10-16 exploit: reads every holder from the capture at the exploit's block
  (`doc/incidents/2026-10-16-rebalance-dilution/holders-<block>/`, written by `script/holders/capture-holders`), replays the
  exploit, values every party before and after, decodes the transaction, runs the mitigations with the exploit's own
  mints and loan, and writes `<PEG>-<collateral>-figures.md` and every account's change, in wei, to
  `<PEG>-<collateral>-accounts.csv` beside the capture. It checks that the holders found hold the whole token supplies
  and that each pool's ledger gap is rounding or negative, that every party's change sums to zero and that the caller's
  flows sum to what it paid out, each to within rounding, before writing either. A second test upgrades the market
  just before its exploit by the upgrade script's own function (`script/src/UpgradeMarketToV3.sol`, through
  `IncidentMarketUpgrade.sol`, whose pools keep StabilityPool_v2's claim functions for the replay); checks the upgrade
  moved no token; replays the exploit on it, which must change nothing; runs the rebuilt attacker without a flash loan;
  and writes `<PEG>-<collateral>-new-contracts.md`, `-new-contracts-accounts.csv` and `-corrections.csv`
- `run-rebalance-dilution-report` — runs it (needs `MAINNET_RPC_URL`, archival; makes no log queries)
- `CompensateRebalanceDilution.t.sol` — phase 1 of the repayment, which rides the v3 upgrade
  (`script/src/CompensateRebalanceDilution.sol`): the compensation files read as the report wrote them, the deductions
  and the payout sized from them by the minter's own arithmetic at the capture block's reading, and the compensated
  upgrade of both exploited markets run on a fork at the block after the pause, each market's batch executed as the
  multisig - the gainers' cuts taken back in the pool migration, the minter pointed at that reading held still, the
  multisig's fee-free redemptions, and each loser's fee-free mint, every amount checked exact against the batch and
  the minter's events. `CompensationRun.sol` holds the upgrade for it.
- `run-compensation-test` — runs it (needs `MAINNET_RPC_URL`, archival at the capture's block; lifts the block gas
  limit, the two markets' upgrade running in one test call)

### [roles/](roles/)

Post-deployment role verification. Run after any deployment to verify roles are correct.

- `MainnetRoles.t.sol` — checks all deployed contracts have expected roles

```bash
forge test --mp script/verify/roles/MainnetRoles.t.sol --fork-url mainnet -vv
```
