# What needs to be done to do a second genesis on GOLD and SILVER

As of 2026-11-18.

GOLD's and SILVER's four markets are paused. They hold a few dollars of users' tokens, and records that a new
genesis cannot start on. Two pieces of work open them again:

1. **The zeroing, now.** One multisig batch per anchor pays every holder and empties every record. The markets
   stay paused.
2. **The upgrade and the second genesis, later.** The markets move to the latest implementations, and a new
   genesis contract opens each one.

One question is open, and holds up GOLD's batch only: what to do about one wallet's GOLD::fxUSD sail (below).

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
- **Each market listed on its anchor token**, with `addMarket`, once the token runs the fair-value
  implementation.

## The zeroing (now)

One multisig batch per anchor. In order:

1. Each genesis is upgraded to `Genesis_v1_Emptier` with a call that sends its unclaimed tokens to the Minters,
   deletes its unclaimed depositor's shares, its totals and its ended flag, and upgrades it to the pauser.
2. Each pool is upgraded to `StabilityPool_v2_Emptier` with a call that empties it. The call sends the pool's
   anchors to the anchor's stETH Minter and its other tokens to the multisig. It sets the pool's supply, its
   holders' records and its reward stream records to zero, and upgrades the pool back to the pauser.
3. Each Minter is upgraded to `Minter_v2_Emptier` with a call that empties it. The call burns every token the
   Minter holds, and pays each holder what that market's own `Minter_v2` gives them at the block the batch is
   read from. It sends the rest to the multisig and sets the Minter's count and record to zero. It refuses
   unless both the Minter's tokens then have a supply of zero, and upgrades the Minter back to the pauser. The
   stETH Minter goes first: it burns the anchors both markets' contracts held.

The two one-off contracts are in `script/EmptyMarket_v2/`. The batches are built by
`script/EmptyMarkets_SILVER_mainnet.s.sol` and `script/EmptyMarkets_GOLD_mainnet.s.sol`, and tested against mainnet
state by the campaign in [script/verify/gold-silver-emptying/](../script/verify/gold-silver-emptying/README.md).

Decided (2026-11-18):

- The markets stay paused until the later upgrade. No v3 implementation is deployed for them.
- Each holder is paid what they are owed, and the multisig takes the excess.
- GOLD is paid at 0.990, its share of the backing. Paying par would subsidize a redemption below the peg, which
  the Minter's own config rules refuse.
- The pool floors are bought out: their holders are paid, and the pools are emptied.
- Each genesis contract's records are reset in the batch, and it is paused. Its depositor's shares are paid in the
  batch, so nothing is lost by deleting them. The same contract runs the second genesis.
- Each proxy goes back to the pauser in the same call. Going back costs no more gas than leaving the one-off
  contract in place, and the upgrade tools recognize a paused proxy by the pauser's `Paused` revert.

## Open question: `0xf1e7`'s GOLD::fxUSD sail

`0xf1e7…8060` holds 8.45e10 wei of GOLD::fxUSD sail in its wallet. It is worth nothing measurable: the market
holds no collateral, and its records show 1 wei of fxUSD behind the whole sail supply. While any of it exists,
GOLD::fxUSD cannot reopen through a genesis that mints anchors first. The protocol cannot burn it alone: burning
a token in a wallet needs the holder's approval.

| Option | What happens | Extra work | GOLD::fxUSD afterwards |
| --- | --- | --- | --- |
| A. Take it and compensate (proposed) | A one-off upgrade of the sail token removes the balance in the batch, then restores the token's own code | One more one-off contract, with its tests | Can reopen through a genesis |
| B. Ask the holder | The holder sends it to the multisig before the batch, and the batch burns it | None in code; the holder must be reached, and act | Can reopen, once they do |
| C. Leave it | It stays in the wallet | None | Cannot reopen through a genesis that mints anchors first |

The holder is paid 0.0003317 wstETH (about $0.75) in the same batch, for its pool floor. A compensation can be
added to that payment, with no extra transfer.

This waits on the team's agreement. `Minter_v2_Emptier` refuses while the sail is outstanding, so GOLD's batch
waits on it. SILVER's batch does not.

## The upgrade and the second genesis (later)

The 1.4 upgrade is built by `script/src/UpgradeMarketToV4.sol`, one Safe batch per anchor:

- The anchor token upgrades to `PeggedToken_v1`, counting no market, since its supply is zero, and each market is
  listed on it with `addMarket`. `Minter_v4` reads its market's count from the token, so this comes first.
- Each market's leveraged token, reserve pool, Minter, pools, manager and genesis upgrade to their 1.4
  implementations, from the pauser. Emptied, they need no data migration. Each then takes the settings a deploy
  writes - the Minter's config loaded through the new loader, the manager's terms, every role - through the
  deploy's own functions, so an upgraded market holds what a fresh deploy's holds.
- Each genesis contract upgrades to `Genesis_v2`. Its records are already those of a genesis before its first
  deposit.

The campaign in [script/verify/empty-markets-to-v4/](../script/verify/empty-markets-to-v4/README.md) runs it on a
fork of mainnet: each market refuses retail before its genesis ends, opens through its genesis, then mints and
redeems both its tokens. GOLD's and SILVER's configs pass the new loader.

The same upgrade serves MCAP's two markets and USD's four, which never opened: their storage already reads as a
fresh deploy's, and none of them goes live on anything earlier than 1.4.
