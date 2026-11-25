# incidents (parked)

The figures and the compensation tests of the 2026-10-16 rebalance dilution exploits
([the incident](../../../../doc/incidents/2026-10-16-rebalance-dilution/README.md)). They ran from
`script/verify/incidents/`. forge builds nothing under `deprecated/`, so they do not run from here.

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
