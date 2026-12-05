# GOLD and SILVER emptied for a second genesis

The checks of the batches that empty GOLD's and SILVER's paused markets, built by
`script/EmptyMarkets_SILVER_mainnet.s.sol` and `script/EmptyMarkets_GOLD_mainnet.s.sol` through
`script/src/EmptyMarketsForSecondGenesis.sol`. What the work is for, and what remains after it:
[doc/gold-silver-second-genesis.md](../../../doc/gold-silver-second-genesis.md).

## What the batch does

One Safe batch per anchor, read at the capture's block 26,248,723, the last before the pause, and built at the chain's
head:

1. Each genesis is emptied by `Genesis_v1_Emptier` and put back on its `Genesis_v1`: its anchors go to the anchor's
   redeeming minter (the stETH market's) and its leveraged token to its own minter, and its records become those of a
   genesis before its first deposit.
2. The multisig's own holdings of the market's tokens go to the minters.
3. Each leveraged token holding the batch takes is refunded by the multisig, in the market's wrapped collateral. The
   token is then upgraded to `MintableBurnableERC20_v1_Burner`, which burns the holding without the holder's approval
   and restores the token's own implementation. GOLD's batch takes `0xf1e7…8060`'s GOLD::fxUSD leveraged token
   (`script/src/GoldSilverMarkets.sol`). SILVER's takes nothing.
4. Each pool is emptied by `StabilityPool_v2_Emptier` and put back on its `StabilityPool_v2`.
5. Each minter is emptied by `Minter_v2_Emptier` and put back on its `Minter_v2`, the redeeming one first. It pays
   each beneficiary what its own Minter_v2 redeemed for their tokens at the capture's block, and the rest to the
   multisig.
6. Each manager is upgraded back to its `StabilityPoolManager_v1`, read at `MANAGERS_BEFORE_THEIR_PAUSE`, the last
   block before the managers' pause.

Every contract ends on the implementation it ran before the pause, none paused.

The build refuses while a token of the market is held outside the market's contracts, the multisig and the holdings
it takes.

## What the checks read

Each check reads the node the deploy or the batch ran on, and a block of mainnet. It deploys, builds and executes
nothing. The deploy's check reads `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE`, where every minter, pool and manager is on the
pauser, as the deploy finds them. The batch's reads `MANAGERS_BEFORE_THEIR_PAUSE`, where every minter, pool and
manager runs its release 1.2 implementation and answers. At the capture's block, 26,248,723, the anchor's contracts
differ from that block only in each manager's implementation, the pauser (read 2026-12-03). The minters and pools are
paused from `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE` on, so what they hold and record at the capture is what they hold and
record until the batch. Each check first reads the emptying as the script reads it, at the capture's block on mainnet,
so `mainnet` needs archival access, for a local node too.

`EmptyMarkets_<ANCHOR>_mainnet_Deploy`, on the node as the deploy left it:
- the changes to the anchor's contracts since `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE`, as the approved file holds them:
  the deploy writes none of them, so the file holds only what has moved since the pause, a holder moving a token,
  say (SILVER's: none, 2026-12-03). Each implementation the batch
  installs is the build's code of its type, but each manager's restore, which is the implementation the manager ran
  at `MANAGERS_BEFORE_THEIR_PAUSE`;
- the batch installs the three emptiers, and the burner where it takes a holding, each owned by the multisig;
- each minter, pool and manager is on the pauser, each genesis on its Genesis_v1, and the read the batch is built from
  passes there: each genesis and pool holds what it held at the capture, every token of the anchor is held by its
  contracts or the multisig, and each holder whose leveraged token is taken holds some.

`EmptyMarkets_<ANCHOR>_mainnet_Batch`, just after the batch's execution:
- each implementation the batch installs is the build's code of its type, or a manager's restore, as the deploy check
  finds it, and the execution, replayed, leaves each slot it wrote as the node holds it;
- the end state of `EmptyMarketsForSecondGenesisChecks.sol` (`AnchorEmptiedChecks`), in this folder: every supply, count
  and record at zero, each holding taken gone from its holder, every pool empty by the v3 upgrade's test, every
  genesis as one before its first deposit, every contract on the implementation it ran before the pause, and a retail
  mint of either token and a rebalance refused (`../EmptyRelease12MarketChecks.sol`);
- the changes to the anchor's contracts since `MANAGERS_BEFORE_THEIR_PAUSE`, as the approved file holds them
  (`EmptyingChecks.sol` names what is read), each slot the execution wrote among them, and the execution's
  transfers, role updates and ether: all each contract held, to its receiver; each payment, what its minter's own
  Minter_v2 redeems at the capture's block; each refund, from the multisig's list.

The checks write each anchor's readings at both blocks to `tmp/verify/<check>/checks/<ANCHOR>/`, beside the listing
and, for a batch, the transfers and role updates its execution logged. The approved files are
`EmptyMarkets_<ANCHOR>_mainnet_{Deploy,Batch}.<ANCHOR>.approved.toml` in this folder.

## Running them

The steps of a batch, on a local node and on mainnet, are in [../README.md](../README.md). After SILVER's deploy on a
local node:

```
lib/bao-base/run verify-script EmptyMarkets_SILVER_mainnet --salt harbor_v1 --network mainnet --local -vv
```

After its batch, at the block `run-batch` prints:

```
lib/bao-base/run verify-batch <the batch file> --network mainnet --local --block <n> -vv
```

On mainnet, the same commands without `--local`, and `--block` the block of the Safe's execution. The output goes to
the terminal: to keep it, add `2>&1 | tee <file>`.

harbor's permanent suite runs the end-state checks, and what each batch pays by the balances it changes, on every
change, forked at a pinned block before the emptying (`test/upgrade/EmptyMarketsForSecondGenesis.t.sol`), and the
burner's unit tests (`test/MintableBurnableERC20_v1_Burner.t.sol`).
