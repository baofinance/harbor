# What needs to be done to do a second genesis on GOLD and SILVER

As of 2026-12-02.

GOLD's and SILVER's four markets are paused. They hold a few dollars of users' tokens, and records that a new
genesis cannot start on. Two pieces of work open them again:

1. **The zeroing, now.** One multisig batch per anchor pays every holder and empties every record. Every
   contract ends on the implementation it ran before the pause, none paused: release 1.2, as the USD markets
   run it. MCAP's two markets, paused too and never opened, are restored to their own the same way, by a batch
   of their own.
2. **The upgrade and the second genesis, later.** The markets move to the latest implementations, and a new
   genesis contract opens each one.

No question is open. The last one, about one wallet's GOLD::fxUSD sail, was decided on 2026-11-18 (below).

## Where the markets stand

- The four markets are GOLD::fxUSD, GOLD::stETH, SILVER::fxUSD and SILVER::stETH. The multisig
  (`0x9bAB…64a2`) owns every contract in them.
- Their Minters, stability pools and managers run `BaoPauser_v1`, since 2026-10-21 and 2026-10-22. Before that
  they ran `Minter_v2`, `StabilityPool_v2` and `StabilityPoolManager_v1`. The other markets have since moved to
  v3.
- Their genesis contracts run `Genesis_v1`. Each ended on 2026-02-23, and `Genesis_v1` cannot run again.
- GOLD::stETH stands below the peg, at a collateral ratio of 0.990. Each fxUSD Minter records 1 wei of backing
  against nothing held.

What is outstanding, at block 26,439,981:

| Holding | Whose | Why it is there |
| --- | --- | --- |
| GOLD in both GOLD genesis contracts, and their sail | `0xae7d…c31e` | its genesis allocations, not claimed |
| SILVER and sail in the SILVER::stETH genesis | `0xae7d…c31e` | its genesis allocation, not claimed |
| GOLD in the two GOLD::fxUSD pools | `0x1a91…6913`, `0xf1e7…8060` | each pool's floor: `StabilityPool_v2` keeps a minimum supply, which its last depositor cannot withdraw |
| SILVER in the SILVER::fxUSD collateral pool and the SILVER::stETH leveraged pool | `0x1a91…6913`, `0xb9ab…0e7f` | each pool's floor |
| GOLD::fxUSD sail, 8.45e10 wei | `0xf1e7…8060`, in its wallet | claimed from the genesis on 2026-03-06 |
| wstETH and fxSAVE in pools that never had a depositor | the multisig | its own top-ups |
| wstETH in the stETH Minters beyond what they owe | the multisig | the markets' excess collateral |

At that block's prices, the holders are owed $5.34 in wstETH, and the multisig $10.37.

| Holder | Paid (wstETH) | About (USD) |
| --- | --- | --- |
| `0xae7d…c31e` | 0.0012848 | $2.91 |
| `0x1a91…6913` | 0.0005359 | $1.21 |
| `0xf1e7…8060` | 0.0003317 | $0.75 |
| `0xb9ab…0e7f` | 0.0002042 | $0.46 |

## What a second genesis needs

- **No sail outstanding.** A genesis that mints anchors first (`Genesis_v2`'s order) cannot open a market with
  any sail outstanding. Anchors outstanding do not stop it, but they would carry GOLD::stETH's shortfall into
  the new market.
- **Each Minter empty:** holding nothing, with its pegged count and its backing record at zero.
- **Each pool empty:** no supply, no holder record, and every reward stream record zero. This is the state the
  v3 upgrade tool upgrades directly, with no migration (`UpgradeMarketToV3._readPoolUpgradeInput`).
- **The latest implementations**, deployed for these markets.
- **Each genesis contract as one before its first deposit**: not ended, no shares, no totals. `Genesis_v2` reads
  `Genesis_v1`'s storage, so the same contract, upgraded, runs the second genesis, and the Minter's zero-fee grant to
  its address stands.
- **Each market listed on its anchor token**, by its minter, counted at zero, as the token moves to the fair-value
  implementation.

## The zeroing (now)

One multisig batch per anchor. In order:

1. Each genesis is upgraded to `Genesis_v1_Emptier` with a call that sends its unclaimed tokens to the Minters,
   deletes its unclaimed depositor's shares, its totals and its ended flag, and upgrades it back to its
   `Genesis_v1`.
2. In GOLD's batch only, the multisig refunds `0xf1e7…8060` in fxSAVE for its GOLD::fxUSD sail. The sail token is
   then upgraded to `MintableBurnableERC20_v1_Burner` with a call that burns the wallet's sail without its
   approval, and upgrades the token back to its own implementation.
3. Each pool is upgraded to `StabilityPool_v2_Emptier` with a call that empties it. The call sends the pool's
   anchors to the anchor's stETH Minter and its other tokens to the multisig. It sets the pool's supply, its
   holders' records and its reward stream records to zero, and upgrades the pool back to its `StabilityPool_v2`.
4. Each Minter is upgraded to `Minter_v2_Emptier` with a call that empties it. The call burns every token the
   Minter holds, and pays each holder what that market's own `Minter_v2` gives them at the block the batch is
   read from. It sends the rest to the multisig and sets the Minter's count and record to zero. It refuses
   unless both the Minter's tokens then have a supply of zero, and upgrades the Minter back to its `Minter_v2`.
   The stETH Minter goes first: it burns the anchors both markets' contracts held.
5. Each manager is upgraded back to its `StabilityPoolManager_v1`, which it ran until the managers' pause on
   2026-10-21.

The one-off contracts are in `script/EmptyMarket_v2/`. The batches are built by
`script/EmptyMarkets_SILVER_mainnet.s.sol` and `script/EmptyMarkets_GOLD_mainnet.s.sol`. They are tested against mainnet
state on every change, forked at a block before the emptying (`test/upgrade/EmptyMarketsForSecondGenesis.t.sol`).
Each script's deploy and each batch is checked on the node it ran on, a local node or mainnet, by the checks in
[script/verify/gold-silver-emptying/](../script/verify/gold-silver-emptying/README.md).

Decided (2026-12-02): every contract ends on the implementation it ran before the pause, and nothing stays paused.
On an emptied market a retail mint of either token is refused, and so is a rebalance, which finds nothing in the
pools to liquidate (tested). Each genesis runs `Genesis_v1`, not ended: it takes a deposit, which its depositor can
withdraw, until the owner ends it, as the USD markets' genesis contracts do.

Decided (2026-11-18):

- No v3 implementation is deployed for these markets.
- Each holder is paid what they are owed, and the multisig takes the excess.
- GOLD is paid at 0.990, its share of the backing. Paying par would subsidize a redemption below the peg, which
  the Minter's own config rules refuse.
- The pool floors are bought out: their holders are paid, and the pools are emptied.
- Each genesis contract's records are reset in the batch. Its depositor's shares are paid in the batch, so nothing
  is lost by deleting them. The same contract runs the second genesis.
- Each proxy leaves its one-off contract in the same call, for the implementation the one-off contract read its
  tokens from.

## MCAP's restore (now)

MCAP's two markets never opened and hold nothing; their Minters, pools and managers run `BaoPauser_v1`. One multisig
batch upgrades each of them back to the implementation it ran before the pause, which leaves MCAP on release 1.2 like
GOLD, SILVER and USD. It deploys nothing. The batch is built by `script/RestoreMarkets_MCAP_mainnet.s.sol`, tested on
every change (`test/upgrade/RestorePausedMarkets.t.sol`), and checked on the node it ran on by the checks in
`script/verify/mcap-restore/`.

## Decided: `0xf1e7`'s GOLD::fxUSD sail is taken against a refund

`0xf1e7…8060` holds 84,515,474,161 wei of GOLD::fxUSD sail in its wallet. While any of it exists, GOLD::fxUSD
cannot reopen through a genesis that mints anchors first. The protocol cannot burn it through the token's own
code: burning a token in a wallet needs the holder's approval.

Decided (2026-11-18): GOLD's batch takes the sail and refunds the collateral the wallet paid for it.

- **The refund** is the fxSAVE the GOLD::fxUSD genesis put behind the wallet's sail. The genesis minted its sail
  with the half of its 872.85 fxSAVE left after minting the anchors, and minted 90,325,368,488,827,673 wei of sail.
  The wallet's share of that half is 408,355,390,700,371 wei of fxSAVE: 0.000457 fxUSD, about $0.0005.
- **The multisig pays the refund** from its own fxSAVE, in the batch.
- **The take** is a one-off upgrade of the sail token to `MintableBurnableERC20_v1_Burner`. It burns the wallet's
  balance, lowers the supply by it, and upgrades the token back to its own implementation, in one call.
- **The wallet is still paid for its pool floor**, 0.0003317 wstETH (about $0.75), like the other floor holders.

`Minter_v2_Emptier` refuses while any sail is outstanding. With the take, GOLD's batch empties both GOLD markets.

## The upgrade and the second genesis (later)

The 1.4 upgrade is built by `script/src/UpgradeMarketToV4.sol`, one Safe batch per anchor, saved by the anchor's script:
`script/UpgradeMarketsToV4_<PEG>_mainnet.s.sol`, one per anchor, each naming its peg (`UpgradeAnchorToV4Script`). GOLD's and SILVER's run once their
emptying has executed, and MCAP's once its restore has; the read refuses an anchor that holds anything off release 1.3.
Each runs with
`lib/bao-base/run run-script UpgradeMarketsToV4_<PEG>_mainnet --salt harbor_v1 --network mainnet`, which saves the
batch and executes nothing; the signers execute it in the Safe app. With `--local` the same command runs on a local
node, where `lib/bao-base/run run-batch` executes the batch as the multisig. All six scripts, the two emptyings and the four upgrades, were
rehearsed on a local fork of mainnet on 2026-11-18, each batch executed as the multisig.

- The anchor token upgrades to `PeggedToken_v1` with `initializeMarkets`, listing each market by its minter, counted
  at the minter's count: zero, the token's supply zero. `Minter_v4` reads its market's count from the token, so this
  comes first.
- Each market's leveraged token, reserve pool, Minter, pools, manager and genesis upgrade to their 1.4
  implementations, from release 1.2. Emptied, they need no data migration. Each then takes the settings a deploy
  writes - the Minter's config loaded through the new loader, the manager's terms, every role - through the
  deploy's own functions, so an upgraded market holds what a fresh deploy's holds.
- Each genesis contract upgrades to `Genesis_v2`. Its records are already those of a genesis before its first
  deposit.

harbor's permanent suite runs it on every change, on a fork of mainnet at a block before the emptying
(`test/upgrade/`): each market refuses retail before its genesis ends, opens through its genesis, mints and redeems
both its tokens, harvests at its config's terms, and holds the settings a native 1.4 deploy holds. GOLD's and
SILVER's configs pass the new loader. [script/verify/README.md](../script/verify/README.md) gives the steps that run
each batch on a local node forked from mainnet, in mainnet order: its script, its batch executed by `run-batch`, and
the checks of each where it ran.

MCAP's and USD's deploy and batch are checked on the node they ran on by
[script/verify/upgrade-to-v4/](../script/verify/upgrade-to-v4/README.md), compared with mainnet at
`BEFORE_RELEASE_1_4`: the batch check runs the end-state tests above at the batch's block, and its readings
of the anchor's contracts must be as the reviewer approved them. Both were rehearsed with their checks on a local fork of mainnet on 2026-11-27. GOLD's
and SILVER's get theirs once their emptying has executed on mainnet, against a block registered after it.

The same upgrade serves MCAP's two markets and USD's four, which never opened: their storage already reads as a
fresh deploy's, and none of them goes live on anything earlier than 1.4.
