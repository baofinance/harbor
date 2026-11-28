# The upgrade of MCAP's and USD's markets to release 1.4

The checks of the batches that upgrade MCAP's two markets and USD's four to release 1.4, built by
`script/UpgradeMarketsToV4_MCAP_mainnet.s.sol` and `script/UpgradeMarketsToV4_USD_mainnet.s.sol` through
`script/src/UpgradeMarketToV4.sol`. None of these markets ever opened. What the upgrade is for, and GOLD's and SILVER's
part in it: [doc/gold-silver-second-genesis.md](../../../doc/gold-silver-second-genesis.md).

## What the batch does

One Safe batch per anchor, read and built at the chain's head. The read refuses a market that holds anything, or whose
genesis has ended.

1. The anchor token is upgraded to `PeggedToken_v1`, counting no market, and each market is listed on it.
2. Each market's leveraged token, reserve pool, minter, two pools, manager and genesis are upgraded to their 1.4
   implementations: `MintableBurnableERC20_v2`, `ReservePool_v2`, `Minter_v4`, `StabilityPool_v3`,
   `StabilityPoolManager_v3` and `Genesis_v2`. Those on the pauser come off it.
3. Each contract then takes the settings a deploy writes, through the deploy's own functions: the minter's incentive
   config, reserve pool, fee receiver and oracle; each pool's fee receiver and early-withdrawal fee; the manager's
   rebalance threshold, its rebalance and harvest terms and its fee receiver; and every role.

## What the checks read

Each check reads the node the deploy or the batch ran on, and compares it with mainnet at `MCAP_USD_BEFORE_RELEASE_1_4`
(`script/HarborForkBlocks.sol`), a block before the upgrade at which MCAP's and USD's contracts read as they do until
the batch. It deploys, builds and executes nothing. Each check first makes the read the batch is built from, as the
script makes it, at the capture's block on mainnet, so `mainnet` needs archival access, for a local node too.

`UpgradeMarketsToV4_<PEG>_mainnet_Deploy`, at the node's head after the deploy:
- nothing of the anchor's contracts differs from `MCAP_USD_BEFORE_RELEASE_1_4`, storage and account facts, and each
  implementation the batch installs is the build's code of its type, with each library it links;
- the batch upgrades each of the anchor's contracts once, in the order the builder queues them, to an implementation
  the listing names by the contract's 1.4 type;
- the read the batch is built from passes there: each market holds nothing, and its genesis has not ended.

`UpgradeMarketsToV4_<PEG>_mainnet_Batch`, at the block the batch ran in:
- each implementation the batch installs is the build's code of its type, with each library it links, as the deploy
  check finds it;
- the end state CI checks on a fork (`test/harness/EmptyMarketsOpenOnV4Checks.sol`,
  `test/harness/UpgradedMarketsMatchANativeDeployChecks.sol`): each market refuses retail before its genesis ends,
  opens through its genesis, mints and redeems both its tokens, harvests at its config's terms, and holds the settings
  a native 1.4 deploy holds;
- every change to the anchor's contracts claimed with the value it ends with (`UpgradeToV4Checks.sol`): each contract
  on the implementation the batch installs in it, of its 1.4 type, and off the pauser where it was on it; the anchor
  token listing each market, allowed to mint; and each setting the deploy's functions write, from the market's config,
  the minter's incentive config as its own loader stores it. The batch writes each setting whatever the contract holds,
  and a write of the value already held changes nothing: a setting is claimed where `MCAP_USD_BEFORE_RELEASE_1_4` holds
  another value;
- every role the batch's execution grants on the anchor's contracts is one the deploy's write functions grant, and
  each of those is granted, by the `RolesUpdated` logs: per market, the leveraged token's MINTER | BURNER to the
  minter, the reserve pool's REQUESTER to the minter, the minter's HARVESTER | ZERO_FEE to the manager and ZERO_FEE to
  the genesis, and each pool's REBALANCER | REWARD_DEPOSITOR to the manager. A log gives the roles the holder has
  after the grant, so a holder with other roles besides fails, as a fresh deploy's holds only those;
- no transfer of the anchor's tokens, and none into or out of its contracts and the multisig, in the batch's
  execution.

A view also reads the block's time and other contracts, such as an oracle: its change between the two blocks needs no
claim. A holder's roles are kept where no storage layout names them, so they are checked by their logs.

Each code is asked of the node (`eth_getCode`). The deploy places each library the minter links at the address
forge's deterministic deployer (`0x4e59…`, salt zero) gives it, and forge places the build's copy of each library at
that same address in the check's own environment; a fork holds that copy there, whatever the node holds.

The checks write each anchor's readings at both blocks, its changes and what claims each, to
`tmp/verify/<check>/checks/<PEG>/`, beside the listing and, for a batch, the transfers and role updates its
execution logged.

## Running them

The steps of a batch, on a local node and on mainnet, are in [../README.md](../README.md). After MCAP's deploy on a
local node:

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

harbor's permanent suite runs the end-state checks for all four anchors on every change, forked at a pinned block before
the emptying (`test/upgrade/EmptyMarketsOpenOnV4.t.sol`, `test/upgrade/UpgradedMarketsMatchANativeDeploy.t.sol`).
