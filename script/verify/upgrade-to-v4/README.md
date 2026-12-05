# The upgrade of the anchors' markets to release 1.4

The checks of the batches that upgrade an anchor's markets to release 1.4, built by
`script/UpgradeMarketsToV4_<PEG>_mainnet.s.sol` through `script/src/UpgradeMarketToV4.sol`: MCAP's two markets and
USD's four, which never opened, and BTC's, ETH's and EUR's, live on release 1.3. What the upgrade is for, and GOLD's and
SILVER's part in it: [doc/gold-silver-second-genesis.md](../../../doc/gold-silver-second-genesis.md).

## What the batch does

One Safe batch per anchor, read and built at the chain's head. The read takes an anchor that holds nothing, each genesis
not ended, as MCAP's and USD's markets are; or one that holds something, each minter and manager on release 1.3, as
BTC's, ETH's and EUR's are. It refuses any other.

1. The anchor token is upgraded to `PeggedToken_v1`, listing each market by its minter, in the peg's order, counted at
   the minter's count when the batch executes: zero on an empty market, its anchors outstanding on a live one.
2. Each market's leveraged token, reserve pool, minter, two pools, manager and genesis are upgraded to their 1.4
   implementations: `MintableBurnableERC20_v2`, `ReservePool_v2`, `Minter_v4`, `StabilityPool_v3`,
   `StabilityPoolManager_v3` and `Genesis_v2`; from release 1.2 (GOLD's and SILVER's once emptied, MCAP's once
   restored, USD's), or from release 1.3 (BTC's, ETH's and EUR's).
3. Each contract then takes the settings a deploy writes, through the deploy's own functions: the minter's incentive
   config, reserve pool, fee receiver and oracle; each pool's fee receiver and early-withdrawal fee; the manager's
   rebalance threshold, its rebalance and harvest terms and its fee receiver; and every role.

## What the checks read

Each check reads the node the deploy or the batch ran on. It neither deploys the upgrade nor executes the batch: what
it does, it does on a fork of the node. Each check first makes the read the batch is built from, as the script makes it,
at the capture's block on mainnet, so `mainnet` needs archival access, for a local node too.

### An empty anchor's: MCAP's and USD's

Each check compares the node with mainnet at `BEFORE_RELEASE_1_4` (`script/HarborForkBlocks.sol`), a block before the
upgrade at which MCAP's and USD's contracts read as they do until the batch.

`UpgradeMarketsToV4_<PEG>_mainnet_Deploy`, on the node as the deploy left it:
- the changes to the anchor's contracts between `BEFORE_RELEASE_1_4` and that block, as the approved file
  holds them: the deploy writes none of them. Each implementation the batch installs is the build's code of its
  type, with each library it links;
- the batch upgrades each of the anchor's contracts once, in the order the builder queues them, to an implementation
  the listing names by the contract's 1.4 type;
- the read the batch is built from passes there: the anchor holds nothing, and each genesis has not ended.

`UpgradeMarketsToV4_<PEG>_mainnet_Batch`, just after the batch's execution:
- each implementation the batch installs is the build's code of its type, with each library it links, as the deploy
  check finds it;
- the end state CI checks on a fork (`EmptyMarketsOpenOnV4Checks.sol`, `UpgradedMarketsMatchANativeDeployChecks.sol`,
  in this folder): each market refuses retail before its genesis ends,
  opens through its genesis, mints and redeems both its tokens, harvests at its config's terms, and holds the settings
  a native 1.4 deploy holds;
- the changes to the anchor's contracts, as the approved file holds them (`UpgradeToV4Checks.sol`), each slot the
  execution wrote among them, and the execution's transfers, role updates and ether. A holder's roles are kept
  where no storage layout names them, so the approved file holds them as the `RolesUpdated` logs give them.

### A live anchor's: BTC's, ETH's and EUR's

Users act on a live anchor's contracts between any two blocks, so no registered block holds them as the deploy or the
batch found them.

`UpgradeMarketsToV4_<PEG>_mainnet_Deploy`, on the node as the deploy left it:
- the deploy's own transactions, replayed, write no slot of the anchor's contracts nor of any other proxy the listing
  names. Each implementation the batch installs is the build's code of its type, with each library it links. The check
  writes no readings, so it has no approved file;
- the batch upgrades each of the anchor's contracts once, in the order the builder queues them, to an implementation
  the listing names by the contract's 1.4 type;
- the read the batch is built from passes there: each minter and manager is on release 1.3.

`UpgradeMarketsToV4_<PEG>_mainnet_Batch`, on the node just before the batch's execution and just after it:
- each implementation the batch installs is the build's code of its type, with each library it links, as the deploy
  check finds it;
- the end state CI checks on a fork too (`LiveMarketsCarryOnV4Checks.sol`, in this folder): each holder holds what it
  held; each setting is as before but the minter's config, which becomes its market config's; each market harvests at
  its config's terms; and anchors minted after the batch are counted as their market's and redeem through the anchor
  token;
- the anchor token counts each market at what its minter counted just before the execution
  (`AnchorTokenCountsEachMarketChecks.sol`);
- the changes to the anchor's contracts between the node just before the execution and just after it, as the approved
  file holds them, each slot the execution wrote among them, and the execution's transfers, role updates and ether.
  Each market's count on the anchor token is a live value: the approved file takes it by a rule, whose note names the
  check above.

### Both

Each code is asked of the node (`eth_getCode`). The deploy places each library the minter links at the address
forge's deterministic deployer (`0x4e59…`, salt zero) gives it, and forge places the build's copy of each library at
that same address in the check's own environment; a fork holds that copy there, whatever the node holds.

The checks write each anchor's readings at both points to `tmp/verify/<check>/checks/<PEG>/`, beside the listing
and, for a batch, the transfers and role updates its execution logged. The approved files are
`UpgradeMarketsToV4_<PEG>_mainnet_{Deploy,Batch}.<PEG>.approved.toml` in this folder; a live anchor's deploy check has
none.

## Running them

The steps of a batch, on a local node and on mainnet, are in [../README.md](../README.md). `run-and-verify` runs the
four in one command:

```
lib/bao-base/run run-and-verify UpgradeMarketsToV4_BTC_mainnet --salt harbor_v1 --network mainnet --local --broadcast -vv
```

After MCAP's deploy on a local node, its check alone:

```
lib/bao-base/run verify-script UpgradeMarketsToV4_MCAP_mainnet --salt harbor_v1 --network mainnet --local -vv
```

After its batch, at the block `run-batch` prints:

```
lib/bao-base/run verify-batch <the batch file> --network mainnet --local --block <n> -vv
```

On mainnet, the same commands without `--local`, and `--block` the block of the Safe's execution. The output goes to
the terminal: to keep it, add `2>&1 | tee <file>`.

GOLD's and SILVER's 1.4 batches have no checks yet: their reference block is one after their emptying has executed on
mainnet, which is registered then.

harbor's permanent suite runs the upgrade of every anchor on every change, forked at `BEFORE_RELEASE_1_4`:
- the end-state checks for the four anchors not live (`test/upgrade/EmptyMarketsOpenOnV4.t.sol`,
  `test/upgrade/UpgradedMarketsMatchANativeDeploy.t.sol`);
- for BTC, ETH and EUR, live on release 1.3 (`test/upgrade/LiveMarketsCarryOnV4.t.sol`, with
  `LiveMarketsCarryOnV4Checks.sol` in this folder, which their batch checks share): each holder keeps what it held; each
  setting is as before but the minter's config, which becomes its market config's, and as a native deploy's; anchors
  minted before the batch, and after it, redeem through the anchor token; a deposit made before it is withdrawn; and
  each market harvests at its config's terms;
- for every anchor, the anchor token counting each market by its minter (`test/upgrade/AnchorTokenCountsEachMarket.t.sol`).
