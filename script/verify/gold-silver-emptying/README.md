# GOLD and SILVER emptied for a second genesis

The checks of the batches that empty GOLD's and SILVER's paused markets, built by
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

## What the checks read

Each check reads the node the deploy or the batch ran on, and compares it with mainnet at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`. It
deploys, builds and executes nothing. The anchor's contracts are paused from `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE` on, so what they
hold and record at that block is what they hold and record until the batch. Each check first reads the emptying as
the script reads it, at the capture's block on mainnet, so `mainnet` needs archival access, for a local node too.

`EmptyMarkets_<ANCHOR>_mainnet_Deploy`, at the node's head after the deploy:
- nothing of the anchor's contracts differs from `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, storage and account facts, and each
  implementation the batch installs is the build's code of its type;
- the batch installs the three emptiers, and the burner where it takes a holding, each owned by the multisig;
- each minter, pool and manager is on the pauser, each genesis on its Genesis_v1, and the read the batch is built from
  passes there: each genesis and pool holds what it held at the capture, every token of the anchor is held by its
  contracts or the multisig, and each holder whose leveraged token is taken holds some.

`EmptyMarkets_<ANCHOR>_mainnet_Batch`, at the block the batch ran in:
- each implementation the batch installs is the build's code of its type, as the deploy check finds it, and the
  batch grants and removes no role on the anchor's contracts (their `RolesUpdated` logs);
- the end state of `EmptyMarketsForSecondGenesisChecks.sol` (`AnchorEmptiedChecks`), in this folder: every supply, count
  and record at zero, each holding taken gone from its holder, every pool empty by the v3 upgrade's test, every
  genesis as one before its first deposit, and every contract paused;
- every change to the anchor's contracts claimed with the value it ends with (`EmptyingChecks.sol`): each genesis on
  the pauser with the records of one before its first deposit, each pool's supply recorded empty and its holders'
  records and reward stream records deleted, each minter's record zero, every balance and supply of the anchor's
  tokens zero, and the views that follow from them;
- every transfer of the anchor's tokens, and into or out of its contracts and the multisig, in the batch's execution
  expected, each amount read at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`: all each contract held, to its receiver; each payment, what
  its minter's own Minter_v2 redeems at the capture's block; each refund, from the multisig's list.

A view also reads the block's time and other contracts, such as an oracle: its change between the two blocks needs no
claim. A claim on a view is checked as any other.

The checks write each anchor's readings at both blocks, its changes and what claims each, to
`tmp/verify/<check>/checks/<ANCHOR>/`, beside the listing and, for a batch, the transfers and role updates its
execution logged.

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
