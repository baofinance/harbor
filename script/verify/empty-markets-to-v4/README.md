# The markets not live, upgraded to release 1.4

The campaign for the 1.4 upgrade of the ten markets that are not live, built by
`script/src/UpgradeMarketToV4.sol`'s entry point for an anchor whose markets hold nothing: GOLD's and SILVER's, once
emptied (`script/verify/gold-silver-emptying/`), and MCAP's and USD's, which never opened. None of them goes live on
anything earlier than 1.4. What the work is for: [doc/gold-silver-second-genesis.md](../../../doc/gold-silver-second-genesis.md).

## What the upgrade does

One Safe batch per anchor:

1. The anchor token upgrades to `PeggedToken_v1`, counting no market, and each market is listed on it. `Minter_v4`
   reads its market's minted count from it, so it goes first.
2. Each market's leveraged token, reserve pool, minter, two pools, manager and genesis upgrade to their 1.4
   implementations, each built by the deploy's own function, then take the settings a deploy writes, queued through
   the deploy's own `write*Settings`. A pool registers only the reward tokens it does not already have.

The build refuses an anchor or a market that holds anything - a token outstanding, a record or a count, a pool's
deposit or reward stream - and a genesis that has ended. A paused contract is read on the implementation it ran
before its pause.

## Running it

```
script/verify/run-campaign-test script/verify/empty-markets-to-v4 tmp/empty-markets-to-v4/campaign.log -vv
```

It forks mainnet at the chain's head, and at the capture's block, so it needs archival access. It also runs the
emptying campaign's tests, whose harness it uses.

- `EmptyMarketsOpenOnV4.t.sol` — for each anchor, its markets emptied first where they hold anything, then upgraded:
  each refuses retail before its genesis ends, opens through its genesis, then mints and redeems both its tokens.
  GOLD's emptying runs once its wallet's leveraged token is with the multisig.
