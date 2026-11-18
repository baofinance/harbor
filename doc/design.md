# Harbor — Design

**Status:** started 2026-11-17. Written: §1, §2 and §8. Sections §3–§7 and §9 are still to be
written. §8, the anchor token and its markets, describes code that is not written yet
(`PeggedToken_v1`, `Minter_v4` and `StabilityPoolManager_v3`), as the matching sections of the
functional specification do.

This document describes **how Harbor does what its [functional specification](functional-spec.md)
says it achieves**: which contract, library and function provides each outcome, how state is stored,
how the contracts are wired together and upgraded, and where each invariant is enforced. It names code
freely. It does not restate the outcomes: it refers to the specification by section number, as in
"spec §5.3".

## Contents

1. How to read this document
2. Contracts and where they are deployed
3. Storage — to be written
4. Libraries — to be written
5. Upgrades, ownership and pausing — to be written
6. Wiring by predicted address — to be written
7. The core flows in code — to be written; spec §5.2 and §5.3 are in §8
8. The anchor token and its markets
9. Where the invariants are enforced — to be written; R1–R6 are in §8

---

## 1. How to read this document

- The specification says what the protocol achieves, and this document says how. Where the two
  disagree, the specification states the intended outcome.
- This document describes the source on its branch. §2 says which version of each contract runs on
  mainnet.
- The code says *pegged* and *leveraged* where the specification says anchor and sail (spec §2.9).
  This document uses the code's words for code and the specification's words for outcomes.

---

## 2. Contracts and where they are deployed

A market is a set of UUPS proxies, at addresses predicted from salts (§6). Each underlying has one
anchor token, a proxy shared by every market of that underlying (spec §1.4).

The mainnet column was read from each proxy's ERC-1967 implementation slot at block 26,434,434.
`deployments/mainnet/harbor_v1.state.json` keeps, for each proxy, the implementation it was deployed
with. The upgrades since are recorded in `deployments/mainnet/batch/`.

| Contract | One per | Newest source | Responsibility | On mainnet |
|---|---|---|---|---|
| Minter | market | `src/minter/Minter_v3.sol`; `Minter_v4.sol` replaces it (§8) | Mints and redeems both tokens against the market's wrapped collateral, prices them from the market's oracle, keeps the backing record, and holds the surplus the manager harvests (spec §5.2–§5.4, §5.7) | `Minter_v3` on BTC::fxUSD, BTC::stETH, ETH::fxUSD, EUR::fxUSD and EUR::stETH; `Minter_v2` on the four USD markets; paused on GOLD, MCAP and SILVER |
| Anchor token | underlying | bao-base `src/MintableBurnableERC20_v2.sol`; `src/minter/PeggedToken_v1.sol` replaces it (§8) | The anchor ERC-20: minted and burned by its markets | `MintableBurnableERC20_v1`, on all seven |
| Sail token | market | bao-base `src/MintableBurnableERC20_v2.sol` | The sail ERC-20: minted and burned by its market alone | `MintableBurnableERC20_v1`, on all fifteen |
| StabilityPoolManager | market | `src/minter/StabilityPoolManager_v2.sol`; `StabilityPoolManager_v3.sol` replaces it (§8) | Rebalances and harvests: draws on the pools, redeems at the Minter, credits the proceeds, and calls the yield vaults (spec §5.6, §5.7, §6.4) | `StabilityPoolManager_v2` on the five markets above; `StabilityPoolManager_v1` on USD; paused on GOLD, MCAP and SILVER |
| StabilityPool | market, two of them | `src/minter/StabilityPool_v3.sol` | The collateral pool and the leveraged pool: deposits, the withdrawal window, rewards (spec §2.6, §5.5, §5.8) | `StabilityPool_v3` on the five markets above; `StabilityPool_v2` on USD; paused on GOLD, MCAP and SILVER |
| Genesis | market | `src/minter/Genesis_v2.sol` | Pools collateral before a market opens, and mints both tokens once (spec §5.1) | `Genesis_v1`, on all fifteen |
| ReservePool | market | `src/minter/ReservePool_v2.sol` | Funds subsidies (spec §2.8) | `ReservePool_v1`, on all fifteen |
| TokenDistributor | fee destination | `src/minter/TokenDistributor_v1.sol` | The fee receivers of the Minters and of the managers | `TokenDistributor_v1`, five of each |
| BaoPauser_v1 | — | bao-base | The stub a paused proxy points to (spec §10.9) | Behind the GOLD, MCAP and SILVER Minters, managers and pools |

The price oracles are a separate deployment, from the harbor-price-aggregators repository. Each Minter
holds its oracle's address (spec §2.5, §6.8).

Two kinds of source are not part of a market:

- **Earlier versions** of the market contracts. They stay while a proxy runs them, and as the
  starting point of an upgrade's tests.
- **`src/minter/Repayment_v1.sol`**, which repays a fixed list of debts in one token. It is a
  remediation, not part of a market's deployment.

The libraries are described in §4.

---

## 3. Storage

To be written.

## 4. Libraries

To be written.

## 5. Upgrades, ownership and pausing

To be written.

## 6. Wiring by predicted address

To be written.

## 7. The core flows in code

To be written. Spec §5.2 and §5.3 are described in §8.

---

## 8. The anchor token and its markets

This section is the design of spec §2.4's "The anchor's fair value across its markets", §5.3 and
§8.6. Three contracts change:

- **`PeggedToken_v1`** replaces `MintableBurnableERC20_v1` behind each anchor token's proxy. It keeps
  the list of the anchor's markets and each market's minted count, reports the fair value, and is the
  only caller of each market's fee-paying redeem.
- **`Minter_v4`** replaces the Minter behind each market's proxy. It reads its count from the anchor
  token. Its fee-paying anchor redeem accepts the anchor token as its only caller, and pays a part
  worth nothing without reverting. Its fee-paying anchor mints refuse while the anchor's fair value is
  below 1.
- **`StabilityPoolManager_v3`** replaces the manager behind each market's proxy. It reads the Minter's
  count from the anchor token, since `Minter_v4` does not report it.

Nothing else changes. The pools, genesis contracts and reserve pools call the Minter as before, and
the zero-fee mint and redeem behave as before.

### 8.1 `PeggedToken_v1`

**Where it lives.** `src/minter/PeggedToken_v1.sol`, with its functions, errors and events on
`src/interfaces/IPeggedToken_v1.sol`. That interface extends bao-base's `IToken`, for the errors of the
`Token` library the token uses. The token calls each market through
`src/interfaces/IPeggedTokenMarket_v1.sol`: the three functions it needs, `redeemPeggedToken`,
`redeemPeggedTokenDryRun` and `peggedTokenPrice`, which every Minter declares with the same
signatures.

**What it is made of.** `PeggedToken_v1 is Initializable, UUPSUpgradeable, ERC20PermitUpgradeable,
HarborOwnable, ReentrancyGuardTransient, IPeggedToken_v1, IMintable, IBurnableFrom`. It is composed
directly, as the house rule for UUPS contracts asks, and does not extend bao-base's
`MintableBurnableERC20_v2`: its mints and burns are authorized by its list of markets, not by roles.
Its storage is compatible with the `MintableBurnableERC20_v1` the deployed proxies run:

- Balances, allowances, the supply, the name and the permit nonces are in OpenZeppelin's namespaces,
  `openzeppelin.storage.ERC20`, `.EIP712` and `.Nonces`, as in version 1.
- `HarborOwnable` keeps the owner in the slots `BaoOwnableRoles` used: `BaoCheckOwner`'s
  `_INITIALIZED_SLOT`, and the pending slot `0x9839…`.
- The initialized version is in OpenZeppelin's `Initializable` namespace.
- Version 1's role bits stay in their seeded slots, and nothing reads them.

Solady's ERC-20 keeps its balances in other slots, so it cannot run behind these proxies.

Version 1 is bao-base's, outside the build `yarn validate` checks, so OpenZeppelin's validator cannot
compare the two layouts. `test/upgrade/PeggedTokenUpgrade.t.sol` proves the upgrade instead, on a proxy of
version 1: balances, allowances, permit nonces, the domain separator, the name and the owner survive.

**Storage.** One namespace, `bao.storage.PeggedToken`, the prefix every harbor contract uses:

| Field | What it holds |
|---|---|
| `markets` | The anchor's markets, in the order they were added. It only grows |
| `marketByAddress` | Per address, in one slot: whether it is on `markets`, whether it may mint, and `minted`, the anchor tokens it has minted less those burned through it, in 240 bits, checked whenever it grows |

The token keeps the only count of what each market minted. The Minter reads its own from here.

**Adding a market.** `addMarket(market)` is `onlyOwner`. It reverts `MarketAlreadyListed(market)` for
a market already on the list. It appends the market to `markets` and allows its minting, through the
same internal function `setMarketMinting` uses, then emits `MarketAdded(market)`. It makes no call to
the market, so it works on a Minter's predicted address before the Minter is deployed (§6).

**The brake.** `setMarketMinting(market, mints)` is `onlyOwner`. It reverts `MarketNotListed(market)`
for an address not on the list, sets whether the market may mint, and emits
`MarketMintingSet(market, mints)`. A market whose minting is stopped stays on the list and still
burns, so it goes on redeeming its part.

**Minting and burning.** These are the token's only mint and burn paths:

- `mint(to, amount)` reverts `MarketNotMinting(msg.sender)` unless the caller is a listed market that
  may mint. It adds `amount` to the caller's `minted`, then mints.
- `burnFrom(from, amount)` reverts `MarketNotListed(msg.sender)` unless the caller is a listed market,
  and `BurnExceedsMinted(market, minted, amount)` if `amount` is more than the caller's `minted`. It
  subtracts `amount` from `minted`, spends `from`'s allowance to the caller, then burns.

There is no `burn(amount)`: no market calls one, and no holder could burn before either. Every mint
and every burn moves exactly one market's count by its amount, so the counts sum to the supply at
every step (R1).

**The redemption.** `redeemForCollateral(amount, receiver, minWrappedCollateralOut)` is
`nonReentrant`. It returns the wrapped collateral each market paid, in the order of `markets`.

1. `amount` of `type(uint256).max` is the caller's balance.
2. The call reverts `MinimumsDoNotMatchMarkets(given, listed)` unless there is one minimum per listed
   market.
3. The token moves `amount` from the caller to itself with `_transfer`, and remembers its own balance
   from before.
4. The parts are computed before any market is called, from the counts and the supply as they stand.
   With $M_i$ the sum of the first $i$ counts and $M$ the supply, market $i$'s part is
   $\lfloor x M_i / M \rfloor - \lfloor x M_{i-1} / M \rfloor$. The parts sum to $x$, each is within a
   wei of its exact share, and none exceeds its market's count while $x \le M$ (R2).
5. For each market:
   - A part of zero calls nothing. If its minimum is not zero, the call reverts
     `MarketPaysLessThanMinimum(market, 0, minimum)`.
   - Otherwise the token approves the market for exactly its part, with `_approve`, and calls
     `redeemPeggedToken(part, receiver, minimum)`. The market burns the part from the token with
     `burnFrom`, which spends the approval and lowers the market's count. It pays its wrapped
     collateral straight to the receiver, and reverts if that is less than the minimum.
6. The call reverts `PartNotBurned(balanceBefore, balanceAfter)` unless the token's own balance is
   back to what it was before step 3, which proves that every part was burned.
7. The call reverts `RedemptionPaysNothing(amount)` if every market paid nothing.
8. It emits `RedeemedForCollateral(caller, receiver, amount, parts, wrappedCollateralOut)`.

A market that cannot price its part reverts inside its redeem, and the revert passes up unchanged.
Nothing is caught, so the redemption is all or nothing (R6).

**The preview.** `previewRedeemForCollateral(amount)` computes the same parts and calls each market's
`redeemPeggedTokenDryRun(part)` for a part above zero. It returns each market's
`wrappedCollateralReturned`. Each dry run is exact for the state at the time of the call (spec US-2).

**The fair value.** `fairValue()` returns $\sum_i p_i\, m_i / \sum_i m_i$ in units of $10^{18}$,
rounded down. It sums only the markets with a count above zero, and $p_i$ is each one's
`peggedTokenPrice()`, read at the middle of its bands. With nothing minted it returns $10^{18}$, as
`peggedTokenPrice()` does. A market that cannot be priced makes it revert (spec §2.4).
`fairValueWithCallerPrice(callerPrice)` returns the same sum with the calling market's $p_i$ taken as
`callerPrice` instead of asked of it, for a market that has just priced itself; every other market is
asked. It refuses a caller not on the list with `MarketNotListed`. A listed market's price is its own
either way: a wrong `callerPrice` is one it could as well report from `peggedTokenPrice()`.

**Other views.** `markets()` returns the list, which callers need to order their minimums.
`mintedBy(market)` returns a market's count, which its Minter and its manager read.
`marketOf(market)` returns whether it is listed, whether it may mint, and its count.

**Listing the markets of a deployed token.** `initializeMarkets(address[] minters)` is a
`reinitializer(2)`, and `onlyOwner`:

- It reverts `MarketsAlreadyListed()` unless the list is empty. A token deployed new lists its markets
  as they are added, so this cannot be run on one that has any.
- It lists each market with its minting allowed, through the same internal function `addMarket` uses,
  and sets its count to the Minter's `peggedTokenBalance()`. The Minters still run `Minter_v3` or
  `Minter_v2` at that point, and both report it.
- It reverts `MintedCountsDoNotSumToSupply(sum, supply)` unless the counts sum to the total supply.

Minting then depends on the list alone. So a holder of version 1's `MINTER_ROLE` that is not passed in
cannot mint. The supply equals the sum of the Minters' counts, to the wei, on the BTC, ETH and EUR
anchors at block 26,430,025.

**Paused markets.** A paused Minter reverts every call. While it has anchor tokens outstanding it halts
its anchor's redemption (spec §10.9). With nothing minted it halts nothing, because nothing calls it.

### 8.2 `Minter_v4`

`src/minter/Minter_v4.sol` starts from `Minter_v3`. `IMinter_v4` is a new interface, not an extension
of `IMinter_v3`: it has `IMinter_v3`'s functions except `peggedTokenBalance()`, and adds the new
errors. It extends `IPeggedTokenMarket_v1` and does not redeclare that interface's three functions, so
none reaches the contract by two paths.

**Its count.** One internal view reads it: `IPeggedToken_v1(PEGGED_TOKEN).mintedBy(address(this))`.
Each operation reads it once, where `Minter_v3` read `$.peggedTokenBalance`, and writes nothing back,
since the token's `mint` and `burnFrom` move the count. The libraries already take the count as a
parameter, so they do not change. The `bao.storage.Minter` struct keeps its layout, so its
`peggedTokenBalance` field stays, keeping the value it had at the upgrade, which nothing reads.

**The `peggedTokenBalance()` view goes.** Its readers read `mintedBy(minter)` on the anchor token
instead:
- `StabilityPoolManager_v2` reads it in `rebalanceable()` and in the sizing of each leg, so its
  successor reads the token (§8.3);
- the front end (`doc/frontend/display.md`, `doc/frontend/troubleshooting.md`);
- harbor's verify campaigns.

**The fee-paying anchor redeem** changes in two ways:

- It reverts `CallerIsNotPeggedToken(caller)` unless the caller is `PEGGED_TOKEN`.
- A redemption that pays nothing no longer reverts `ReturnZeroAmount`. It burns the part, debits the
  backing record by what left, and pays what the part is worth, possibly nothing (spec §5.3). The
  anchor token's `RedemptionPaysNothing` is the guard for the redemption as a whole.

**Its dry run** reports `peggedRedeemed` as the part even when it pays nothing. Where nothing is paid
it reports the incentive ratio of the band the market is in, as it does today. The ratio's own
formula divides by what the part takes from the backing, which can be zero there.

**The fee-paying anchor mints** read `IPeggedToken_v1(PEGGED_TOKEN).fairValueWithCallerPrice(price)`
after the oracle, before anything moves, with `price` their own pegged token price from the reading
the mint took. Below $10^{18}$ they refuse, in the same shape as their refusal at the leverage
floor:

- The uncapped mint reverts `FairValueBelowPeg(fairValue)`.
- The fee-capped mint returns `(0, 0)` to a caller who asked for no minimum. To one who named a
  minimum, it reverts `MintInsufficientAmount(PEGGED_TOKEN, 0, minimum)`.
- `mintPeggedTokenDryRun` reports nothing minted.

The fair value asks every other market of the anchor with a count for its price, and takes the
minting market's from it, so the minting market's oracle is read once and the Minter is not called
back during its mint. Its price comes from `MinterValuationLib.peggedTokenPrice`, the function its
`peggedTokenPrice()` returns, so the two cannot differ.

**Unchanged:** the zero-fee mint and redeem, with the redeem's refusal to pay nothing; the sail
paths; and every other view, apart from where each reads its count.

**Size.** `Minter_v3` is 24,315 bytes, 261 under the limit (`regression/sizes.txt`). The changes add
calls to the token behind one internal function, and two errors. They remove one revert and the
writes of the count. If `Minter_v4` goes over the limit, the size is a separate step.

### 8.3 `StabilityPoolManager_v3`

`src/minter/StabilityPoolManager_v3.sol` starts from `StabilityPoolManager_v2`. Its two reads of the
Minter's count, in `rebalanceable()` and in `_maxPeggedFrom`, read
`IPeggedToken_v1(PEGGED_TOKEN).mintedBy(MINTER)`. `PEGGED_TOKEN` and `MINTER` are already immutables.
Nothing else changes: the same storage, `bao.storage.StabilityPoolManager`, and the same interface,
`IStabilityPoolManager_v2`. `StabilityPoolManager_v2` is 18,319 bytes, 6,257 under the limit.

A market's manager calls its Minter's `peggedTokenBalance()` until it runs `StabilityPoolManager_v3`,
so each market's Minter and manager move together.

### 8.4 How the flows run

- **A redemption** (spec §5.3) is `PeggedToken_v1.redeemForCollateral`, which calls
  `Minter_v4.redeemPeggedToken` once per market with a part. Each of those reads its count from the
  token, calls `burnFrom` back on it, and pays fees, subsidies and collateral as `Minter_v3` does.
- **A fee-paying anchor mint** (spec §5.2) is `Minter_v4.mintPeggedToken`. It calls
  `PeggedToken_v1.fairValueWithCallerPrice` with its own price, which calls `peggedTokenPrice` on each
  other market with a count. Then the Minter mints through `mint` on the token, which adds to its
  count.
- **A rebalance** (spec §5.6) is `StabilityPoolManager_v3.rebalance`. It sizes each leg with the count
  from the token, then calls `freeRedeemPeggedToken`, whose burn lowers that market's count.

### 8.5 Deployment and the upgrade

**A new anchor.** `deployPeggedTokenImplementation` deploys `PeggedToken_v1`, and its proxy is
initialized with `initialize(deployerOwner, pendingOwner, name, symbol)`. The deploy script then calls
`addMarket` for each market's predicted Minter address, where it now grants roles.

**A deployed anchor** moves in one multisig batch, with all its markets:

1. The token's proxy is upgraded with `upgradeToAndCall(PeggedToken_v1, initializeMarkets(minters))`.
   This reads each Minter's count while it still reports one.
2. Each Minter's proxy is upgraded to `Minter_v4`, and each manager's proxy to
   `StabilityPoolManager_v3`. Both read their counts from the token, which is why it goes first.
3. Each market's incentive config is updated, so anchor redemption is neither charged nor subsidized
   below the peg (spec US-5): to its market config's schedule, the deployed one with that band at 0
   (`ConfigPriceVolatility_*_may_26_noSubsidyBelowPeg`). `Minter_v4`'s config loader, `Config_v3`,
   refuses a subsidy there, so the deployed schedule itself cannot be loaded again.

Nothing runs between the steps, since the batch is one transaction. The campaign that tests the batch
checks each count against its Minter, and their sum against the supply, before the batch runs.

**USD** runs `Minter_v2` and `StabilityPoolManager_v1`, with nothing minted. `Minter_v2` reports
`peggedTokenBalance()`, so its anchor moves the same way.

**GOLD and SILVER** are zeroed first, by a remediation of their own. Their Minters are paused, so
their counts cannot be read. Once their supplies are zero, their tokens upgrade with an empty list,
and each market is added with `addMarket` when it opens again on `Minter_v4`.

### 8.6 Where R1–R6 are enforced

| Invariant | Where |
|---|---|
| R1 — the counts sum to the supply | `mint` and `burnFrom`, the only mint and burn paths: only a listed market mints or burns, each moves its own count by the amount, and no burn exceeds a count. `initializeMarkets` checks the starting sum |
| R2 — the parts | The split's cumulative rounding, and the check that the token's balance is back where it was |
| R3 — the fair value never falls by more than a wei | The split by count, and each Minter's pricing in `MinterAdjustments_v1.redeemPeggedAdjustments`, which rounds in the protocol's favor (A5); the wei is the split's rounding (R2) |
| R4 — only the token redeems for a fee | `Minter_v4.redeemPeggedToken`'s check of its caller |
| R5 — no fee-paying mint below the fair value | `Minter_v4`'s anchor mints and their dry run |
| R6 — all or nothing | One transaction with nothing caught; the minimums in each Minter and in the token; `RedemptionPaysNothing` |

### 8.7 Gas

- **A redemption** reads every listed market's count, a storage read per market. Each market with a
  part then costs about one `Minter_v3` redemption, plus an approval and the call to it. The Minter's
  read of its count finds the token already warm.
- **Every other Minter operation, and every Minter view that uses the count**, pays one call to the
  token: about 2,600 gas while the token is cold in the transaction. A mint or burn that follows finds
  it warm.

The figures are measured with `yarn gas` when the code exists.

---

## 9. Where the invariants are enforced

To be written. R1–R6 are in §8.6.
