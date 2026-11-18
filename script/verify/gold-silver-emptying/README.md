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
3. Each pool is emptied by `StabilityPool_v2_Emptier` and paused again.
4. Each minter is emptied by `Minter_v2_Emptier` and paused again, the redeeming one first. It pays each beneficiary
   what its own Minter_v2 redeemed for their tokens at the capture's block, and the rest to the multisig.

The build refuses while a token of the market is held outside the market's contracts and the multisig. GOLD::fxUSD's
leveraged token in `0xf1e7…8060`'s wallet holds GOLD's batch until that holding is settled.

## Running it

```
script/verify/run-campaign-test script/verify/gold-silver-emptying tmp/gold-silver-emptying/campaign.log -vv
```

It forks mainnet at the chain's head, and at the capture's block, so it needs archival access. `-vv` shows each
payment the read finds and the gas each batch's execution takes in the test.

- `EmptyMarketsForSecondGenesis.t.sol` — each anchor's batch as the script builds it, executed as the multisig: every
  supply, count and record at zero, every pool empty by the v3 upgrade's test, every genesis as one before its first
  deposit, each beneficiary paid, the excess with the multisig, every contract paused; GOLD's build refused while the wallet holds its leveraged token, and GOLD's
  batch once that holding is with the multisig.
