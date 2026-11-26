# GOLD and SILVER emptied for a second genesis

The campaign for the batches that empty GOLD's and SILVER's paused markets, built by
`script/EmptyMarkets_SILVER_mainnet.s.sol` and `script/EmptyMarkets_GOLD_mainnet.s.sol` through
`script/src/EmptyMarketsForSecondGenesis.sol`. What the work is for, and what remains after it:
[doc/gold-silver-second-genesis.md](../../../doc/gold-silver-second-genesis.md).

## What the batch does

One Safe batch per anchor, read at the capture's block 26,248,723, the last before the pause, and built at the chain's
head:

1. Each genesis is emptied by `Genesis_v1_Emptier` and paused again: its anchors go to the anchor's redeeming minter
   (the stETH market's) and its leveraged token to its own minter, and its records become those of a genesis before
   its first deposit.
2. The multisig's own holdings of the market's tokens go to the minters.
3. Each leveraged token holding the batch takes is refunded by the multisig, in the market's wrapped collateral. The
   token is then upgraded to `MintableBurnableERC20_v1_Burner`, which burns the holding without the holder's approval
   and restores the token's own implementation. GOLD's batch takes `0xf1e7…8060`'s GOLD::fxUSD leveraged token
   (`script/src/GoldSilverMarkets.sol`). SILVER's takes nothing.
4. Each pool is emptied by `StabilityPool_v2_Emptier` and paused again.
5. Each minter is emptied by `Minter_v2_Emptier` and paused again, the redeeming one first. It pays each beneficiary
   what its own Minter_v2 redeemed for their tokens at the capture's block, and the rest to the multisig.

The build refuses while a token of the market is held outside the market's contracts, the multisig and the holdings
it takes.

## Running it

```
lib/bao-base/run run-verify gold-silver-emptying \
  --state deployments/mainnet/harbor_v1.state.json --state lib/bao-base/deployments/mainnet/state.json \
  --type Minter_v2_Emptier --type StabilityPool_v2_Emptier --type Genesis_v1_Emptier \
  --type MintableBurnableERC20_v1_Burner -vv
```

It forks mainnet at the chain's head, and at the capture's block, so it needs archival access. `-vv` shows each
payment the read finds and the gas each batch's execution takes in the test. Run it before the batches are built and
executed. The output goes to the terminal: to keep it, add `2>&1 | tee <file>`.

`--state` writes the listing the claims name each change by, `tmp/gold-silver-emptying/listing.tsv`, from harbor's and
bao-base's state files. `--type` adds the four emptiers, which the test deploys and no state file names. Each anchor's
reads before and after the batch, its changes and what claims each, are written to
`tmp/gold-silver-emptying/checks/<ANCHOR>/`.

- `EmptyMarketsForSecondGenesisAtHead.t.sol` — the checks in `test/harness/EmptyMarketsForSecondGenesisChecks.sol`, at
  the chain's head, one test contract per anchor: each anchor's batch as the script builds it, executed as the
  multisig, leaves every supply, count and record at zero, each beneficiary paid, the excess with the multisig, each
  holding taken refunded, every pool empty by the v3 upgrade's test, every genesis as one before its first deposit,
  and every contract paused. A third contract checks what GOLD's batch is built from: the build is refused without
  the take while the wallet holds its leveraged token, and the refund is the collateral the GOLD::fxUSD genesis put
  behind the holding.
- `EmptyingClaims.sol` — every change each anchor's batch makes to its deployment, claimed with the value it ends
  with (`test_claimsEveryChange`), checked by bao-base's `DeploymentCheckLib` around the batch's execution: each
  genesis back on the pauser with the records of one before its first deposit, each pool's supply recorded empty and
  its holders' records and reward stream records deleted, each minter's record zero, and the views that follow from
  them. The check fails on any change no claim covers, any claim that covers nothing, any value other than the one
  claimed, and any token that moved other than by its `Transfer` logs. The at-head contracts and the executed ones
  derive from it, so both check the same claims.

The same end-state checks read where the batch already ran - a local node after `run-batch`, or mainnet after the
Safe batch is executed - by [gold-silver-emptying-executed/](../gold-silver-emptying-executed/README.md).

harbor's permanent suite runs the same checks on every change, forked at a pinned block before the emptying
(`test/upgrade/EmptyMarketsForSecondGenesis.t.sol`), and the burner's unit tests
(`test/MintableBurnableERC20_v1_Burner.t.sol`).
