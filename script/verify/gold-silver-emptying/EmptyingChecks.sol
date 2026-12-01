// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IHarborFixedOwnable} from "@bao/interfaces/IHarborFixedOwnable.sol";
import {DeployedCodeLib} from "@bao-script/snap/DeployedCodeLib.sol";
import {DeploymentCheckLib} from "@bao-script/snap/DeploymentCheckLib.sol";
import {DeploymentSnapLib} from "@bao-script/snap/DeploymentSnapLib.sol";
import {NodeCheck} from "@bao-script/snap/NodeCheck.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";

import {EmptyMarketsForSecondGenesis} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {
    AnchorEmptiedChecks,
    EmptyMarketsForSecondGenesisChecks
} from "@harbor-script/verify/gold-silver-emptying/EmptyMarketsForSecondGenesisChecks.sol";

/// @title AnchorEmptyingNodeChecks
/// @notice What the checks of an anchor's emptying read on a node share: the anchor's contracts, and the addresses
///         their entries are read at.
/// @dev Each check compares the node with `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, read on mainnet. The anchor's contracts are paused from
///      `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE` on, so what they hold and record there is what they hold and record until the batch, on
///      mainnet and on a node forked after it. The read the batch is built from is made again where a check starts
///      (`_read`), as the script made it.
abstract contract AnchorEmptyingNodeChecks is EmptyMarketsForSecondGenesisChecks, NodeCheck {
    /// @dev The check of the proxies under the anchor's key with `claims` and `transfers`, read at `_known`'s addresses,
    ///      the multisig's transfers checked with theirs, its readings in a folder named after the anchor.
    function _pointCheck(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input,
        DeploymentCheckLib.Claim[] memory claims,
        DeploymentCheckLib.Transfer[] memory transfers
    ) internal returns (DeploymentCheckLib.PointCheck memory) {
        address[] memory accounts = new address[](1);
        accounts[0] = run.owner();
        return
            DeploymentCheckLib.PointCheck({
                listing: _listing(),
                prefix: string.concat(_anchor(), "::"),
                known: _known(input),
                claims: claims,
                accounts: accounts,
                transfers: transfers,
                // the emptiers grant and remove no role
                roleUpdates: new DeploymentCheckLib.RoleUpdate[](0),
                folder: string.concat(_checksFolder(), "/", _anchor())
            });
    }

    /// @dev The addresses the anchor's mapping entries are read at, beside its contracts' own and those their views
    ///      return: the multisig, each genesis's depositors, each pool's holders and reward tokens, and each holder whose
    ///      leveraged token is taken. A check reads an entry only at an address it names.
    function _known(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input
    ) internal returns (address[] memory known) {
        known = new address[](1);
        known[0] = run.owner();
        for (uint256 i = 0; i < input.markets.length; ++i) {
            EmptyMarketsForSecondGenesis.MarketEmptyingInput memory market = input.markets[i];
            MarketAddresses memory a = run.marketAddresses(market.market);
            known = DeploymentSnapLib.union(known, market.genesisDepositors);
            known = DeploymentSnapLib.union(known, market.collateralPoolHolders);
            known = DeploymentSnapLib.union(known, market.leveragedPoolHolders);
            known = DeploymentSnapLib.union(
                known,
                _rewardTokens(a.collateralPool, market.collateralPoolImplementation)
            );
            known = DeploymentSnapLib.union(known, _rewardTokens(a.leveragedPool, market.leveragedPoolImplementation));
            for (uint256 t = 0; t < market.takenSails.length; ++t) {
                address[] memory holder = new address[](1);
                holder[0] = market.takenSails[t].holder;
                known = DeploymentSnapLib.union(known, holder);
            }
        }
    }

    /// @dev The reward tokens `pool` streams, asked of its StabilityPool_v2 `implementation` in a snapshot reverted
    ///      after: a pool on the pauser answers no view.
    function _rewardTokens(address pool, address implementation) internal returns (address[] memory tokens) {
        uint256 snapshot = vm.snapshotState();
        _backOn(pool, implementation);
        tokens = IMultipleRewardDistributor(pool).activeRewardTokens();
        vm.revertToState(snapshot);
    }
}

/// @title AnchorEmptyingDeployChecks
/// @notice An anchor's emptying deployed, read at the node's head: what the batch installs is in place, and the markets
///         are as the batch expects them.
/// @dev verify-script runs `EmptyMarkets_<ANCHOR>_mainnet_Deploy` (README.md).
abstract contract AnchorEmptyingDeployChecks is AnchorEmptyingNodeChecks {
    function _fork() internal override {
        selectTheNodeHead();
    }

    // Nothing of the anchor's contracts differs from `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`: the deploy writes none of them. Each
    // implementation the batch installs is the build's code of its type.
    function test_changesNothingOfTheAnchorsContracts() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read(_anchor());
        checkTheDeploy(
            _pointCheck(input, new DeploymentCheckLib.Claim[](0), new DeploymentCheckLib.Transfer[](0)),
            GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS
        );
    }

    // The batch installs the three emptiers, and the burner where it takes a holding, in the order its calls first
    // install them. Each is owned by the multisig, which executes the batch: an emptier refuses any other caller.
    function test_installsTheEmptiersOwnedByTheMultisig() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read(_anchor());
        bool takes;
        for (uint256 i = 0; i < input.markets.length; ++i) {
            takes = takes || input.markets[i].takenSails.length != 0;
        }
        string[] memory expected = new string[](takes ? 4 : 3);
        uint256 count;
        expected[count++] = "Genesis_v1_Emptier";
        if (takes) {
            expected[count++] = "MintableBurnableERC20_v1_Burner";
        }
        expected[count++] = "StabilityPool_v2_Emptier";
        expected[count++] = "Minter_v2_Emptier";

        DeploymentSnapLib.Listing memory listing = DeploymentSnapLib.parse(_listing());
        address[] memory installed = DeployedCodeLib.installed(_batch());
        assertEq(installed.length, expected.length, "the implementations the batch installs");
        for (uint256 i = 0; i < installed.length; ++i) {
            (bool named, string memory contractType) = DeploymentSnapLib.typeOf(listing, installed[i]);
            assertTrue(named, "the listing names it");
            assertEq(contractType, expected[i], "its type");
            assertEq(IHarborFixedOwnable(installed[i]).owner(), run.owner(), "its owner");
        }
    }

    // The anchor's markets are as the batch expects them at the head. Each minter, pool and manager is on the pauser,
    // and each genesis on the Genesis_v1 the read names. The read the batch is built from passes there: each genesis
    // and pool holds what it held at the capture, every token of the anchor is held by its contracts or the multisig,
    // and each holder whose leveraged token is taken holds some.
    function test_findsTheMarketsAsTheBatchExpects() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read(_anchor());

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            _assertPaused(a.minter);
            _assertPaused(a.collateralPool);
            _assertPaused(a.leveragedPool);
            _assertPaused(a.manager);
            assertEq(
                Upgrades.getImplementationAddress(run.genesisAddress(input.markets[i].market)),
                input.markets[i].genesisImplementation,
                "the genesis runs its Genesis_v1"
            );
        }
    }
}

/// @title AnchorEmptyingBatchChecks
/// @notice An anchor's emptying executed, read at the batch's block on the node: the end state (`AnchorEmptiedChecks`),
///         every change to the anchor's contracts claimed with the value it ends with, and every transfer of them and of
///         the multisig expected.
/// @dev verify-batch runs `EmptyMarkets_<ANCHOR>_mainnet_Batch` (README.md). Each check starts at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`,
///      where it reads the emptying and states what it expects, then selects the batch's block.
///      The claims are built from the read the batch is built from (each market's implementations, the genesis
///      depositors and the pool holders it lists) and from the code of the one-shot emptiers that make each change. A
///      claim names each contract by its own key, so a contract that misses its change fails it. Where whether a value
///      changes depends on the market's state before the batch, which a paused market's views do not show, the claim
///      names the anchor's contracts of the kind by a pattern instead (`GOLD::*::minter`). A pool's supply history is
///      keyed by its index, which no reading names: its length is claimed, its new record is not.
///      The transfers are built the same way: each contract the batch empties sends all it holds of a token, zero
///      included, as a send of zero logs a transfer too.
abstract contract AnchorEmptyingBatchChecks is AnchorEmptiedChecks, AnchorEmptyingNodeChecks {
    /// @dev Minter_v2's leverage ratio when nothing is minted: its `_LEVERAGE_RATIO_CAP`, which is private.
    uint256 internal constant MINTER_V2_LEVERAGE_RATIO_CAP = 20 ether;

    /// @dev Why the four incentive ratios change, their values not stated.
    string internal constant INCENTIVE_RATIO_REASON =
        "the band of a collateral ratio of 1e18 in the minter's incentive config, which the batch does not write";

    /// @dev A list of claims, grown as it is built.
    struct Claims {
        DeploymentCheckLib.Claim[] items;
        uint256 count;
    }

    /// @dev The transfers of an emptying as they are built: the list, grown as it is built; the multisig; the anchor and
    ///      its redeeming minter; and what each minter holds of the anchor and of its leveraged token when it burns
    ///      them, its own and what the batch sends it before.
    struct Transfers {
        DeploymentCheckLib.Transfer[] items;
        uint256 count;
        address owner;
        address pegged;
        address redeemingMinter;
        uint256[] peggedBurned;
        uint256[] leveragedBurned;
    }

    /// @dev The state after the batch: the node at the block the batch ran in.
    function _afterTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory) internal override {
        selectTheBatchBlock();
    }

    // Every change the batch makes to the anchor's contracts is claimed with the value it ends with, and every claim
    // claims a change. Every transfer of the anchor's tokens, and into or out of its contracts and the multisig, in the
    // batch's execution is one the emptying makes, its amount read at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`.
    function test_claimsEveryChangeAndEveryTransfer() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read(_anchor());
        DeploymentCheckLib.PointCheck memory check = _pointCheck(input, _claims(input), _transfers(input));
        checkTheBatch(check, GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS);
    }

    /// @dev The claims of `input`'s batch, the state before it read on the active fork.
    function _claims(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input
    ) internal returns (DeploymentCheckLib.Claim[] memory) {
        Claims memory claims = Claims(new DeploymentCheckLib.Claim[](64), 0);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            EmptyMarketsForSecondGenesis.MarketEmptyingInput memory market = input.markets[i];

            // The genesis: left on the pauser at the batch's block, its records those of a genesis before its first
            // deposit (Genesis_v1_Emptier), so `claimable` refuses, as an unended genesis does.
            string memory genesis = run.genesisKey(market.market);
            _add(
                claims,
                DeploymentCheckLib.becomes(
                    genesis,
                    "ERC-1967 implementation",
                    string.concat(vm.toString(pauser), " (", PAUSER_TYPE, ")")
                )
            );
            _add(
                claims,
                DeploymentCheckLib.becomes(
                    genesis,
                    "ERC-1967 implementation before the pause",
                    string.concat(
                        vm.toString(market.genesisImplementation),
                        " (Genesis_v1), paused at block ",
                        vm.toString(_batchBlock())
                    )
                )
            );
            _add(claims, DeploymentCheckLib.becomes(genesis, "bao.storage.Genesis.genesisEnded", false));
            _add(claims, DeploymentCheckLib.becomes(genesis, "genesisIsEnded()", false));
            _add(claims, DeploymentCheckLib.becomes(genesis, "bao.storage.Genesis.totalSharesAtGenesisEnd", 0));
            _add(claims, DeploymentCheckLib.becomes(genesis, "bao.storage.Genesis.totalPeggedAtGenesisEnd", 0));
            _add(claims, DeploymentCheckLib.becomes(genesis, "bao.storage.Genesis.totalLeveragedAtGenesisEnd", 0));
            for (uint256 d = 0; d < market.genesisDepositors.length; ++d) {
                string memory depositor = vm.toString(market.genesisDepositors[d]);
                _add(
                    claims,
                    DeploymentCheckLib.becomes(genesis, string.concat("bao.storage.Genesis.shares[", depositor, "]"), 0)
                );
                _add(claims, DeploymentCheckLib.becomes(genesis, string.concat("balanceOf(", depositor, ")"), 0));
            }
            _add(
                claims,
                DeploymentCheckLib.reverts(
                    genesis,
                    "claimable(*)",
                    abi.encodeWithSelector(IGenesis.GenesisIsNotEnded.selector)
                )
            );

            // Each pool: its supply recorded empty at the batch's time, its history a record longer, each listed
            // holder's record and the reward stream records deleted (StabilityPool_v2_Emptier).
            for (uint256 p = 0; p < 2; ++p) {
                HarborDeployer.StabilityPoolType poolType = p == 0
                    ? HarborDeployer.StabilityPoolType.Collateral
                    : HarborDeployer.StabilityPoolType.Leveraged;
                string memory pool = run.stabilityPoolKey(market.market, poolType);
                address[] memory holders = p == 0 ? market.collateralPoolHolders : market.leveragedPoolHolders;
                _add(
                    claims,
                    DeploymentCheckLib.becomesTheBlockTime(pool, "bao.storage.StabilityPool.totalAssetSupply.updatedAt")
                );
                _add(
                    claims,
                    DeploymentCheckLib.increasesBy(pool, "bao.storage.StabilityPool.totalAssetSupplyHistoryLength", 1)
                );
                _add(
                    claims,
                    DeploymentCheckLib.becomes(pool, "bao.storage.LinearMultipleRewardDistributor.rewardData[*].*", 0)
                );
                _add(claims, DeploymentCheckLib.becomes(pool, "rewardData(*)", "(0, 0, 0, 0)"));
                // the listed holders hold the whole supply: the emptier refuses otherwise
                if (holders.length != 0) {
                    _add(
                        claims,
                        DeploymentCheckLib.becomes(pool, "bao.storage.StabilityPool.totalAssetSupply.amount", 0)
                    );
                    _add(claims, DeploymentCheckLib.becomes(pool, "totalAssetSupply()", 0));
                }
                for (uint256 h = 0; h < holders.length; ++h) {
                    string memory holder = vm.toString(holders[h]);
                    _add(
                        claims,
                        DeploymentCheckLib.becomes(
                            pool,
                            string.concat("bao.storage.StabilityPool.assetBalances[", holder, "].*"),
                            0
                        )
                    );
                    _add(claims, DeploymentCheckLib.becomes(pool, string.concat("assetBalanceOf(", holder, ")"), 0));
                }
            }

            // Each minter: its record set to zero and its leveraged token burned (Minter_v2_Emptier), so Minter_v2 reads
            // the ratio it defines for 0/0 and the price of a leveraged token with no supply.
            string memory minter = run.minterKey(market.market);
            _add(claims, DeploymentCheckLib.becomes(minter, "bao.storage.Minter.underlyingCollateral", 0));
            _add(claims, DeploymentCheckLib.becomes(minter, "collateralTokenBalance()", 0));
            _add(claims, DeploymentCheckLib.becomes(minter, "leveragedTokenBalance()", 0));
            _add(claims, DeploymentCheckLib.becomes(minter, "collateralRatio()", 1 ether));
            _add(claims, DeploymentCheckLib.becomes(minter, "leveragedTokenPrice()", 1 ether));
        }

        // The redeeming minter, the only one that counted any anchor: its count set to zero.
        string memory redeeming = run.minterKey(input.markets[0].market);
        _add(claims, DeploymentCheckLib.becomes(redeeming, "bao.storage.Minter.peggedTokenBalance", 0));
        _add(claims, DeploymentCheckLib.becomes(redeeming, "peggedTokenBalance()", 0));
        // Minter_v2's price with no anchor counted, where the minter priced the anchor below its peg before the batch:
        // asked of its own Minter_v2, the minter put back on it in a snapshot, as the oracle stands at the reference.
        // Each block of what follows keeps its locals to itself, which the stack holds no more of.
        {
            uint256 snapshot = vm.snapshotState();
            address redeemingMinter = run.marketAddresses(input.markets[0].market).minter;
            _backOn(redeemingMinter, input.markets[0].minterImplementation);
            uint256 peggedPriceBefore = IMinter(redeemingMinter).peggedTokenPrice();
            vm.revertToState(snapshot);
            if (peggedPriceBefore < 1 ether) {
                _add(claims, DeploymentCheckLib.becomes(redeeming, "peggedTokenPrice()", 1 ether));
            }
        }

        // The changes whose presence depends on the market's state before the batch, by the anchor's contracts of the
        // kind. `stabilityPool*` also matches the managers, which have neither label.
        {
            string memory minters = string.concat(_anchor(), "::*::minter");
            string memory managers = string.concat(_anchor(), "::*::stabilityPoolManager");
            string memory pools = string.concat(_anchor(), "::*::stabilityPool*");
            // a holder's withdrawal request, where it had one
            _add(claims, DeploymentCheckLib.becomes(pools, "bao.storage.StabilityPool.withdrawalRequests[*].*", 0));
            _add(claims, DeploymentCheckLib.becomes(pools, "getWithdrawalRequest(*)", "(0, 0)"));
            // the reward tokens a pool held, sent to the multisig
            _add(claims, DeploymentCheckLib.becomes(pools, "pendingRewards(*)", "(0, 0)"));
            // a minter not already at the cap: GOLD::stETH's, below its peg, was
            _add(claims, DeploymentCheckLib.becomes(minters, "leverageRatio()", MINTER_V2_LEVERAGE_RATIO_CAP));
            // nothing held, nothing recorded: only the minters that held collateral had anything to harvest
            _add(claims, DeploymentCheckLib.becomes(minters, "harvestable()", 0));
            _add(claims, DeploymentCheckLib.becomes(managers, "harvestable()", 0));
            _add(
                claims,
                DeploymentCheckLib.changes(minters, "mintPeggedTokenIncentiveRatio()", INCENTIVE_RATIO_REASON)
            );
            _add(
                claims,
                DeploymentCheckLib.changes(minters, "redeemPeggedTokenIncentiveRatio()", INCENTIVE_RATIO_REASON)
            );
            _add(
                claims,
                DeploymentCheckLib.changes(minters, "mintLeveragedTokenIncentiveRatio()", INCENTIVE_RATIO_REASON)
            );
            _add(
                claims,
                DeploymentCheckLib.changes(minters, "redeemLeveragedTokenIncentiveRatio()", INCENTIVE_RATIO_REASON)
            );
            // StabilityPoolManager_v1 answers `collateralRatio() < rebalanceThreshold`, and each market's threshold is
            // above the 1e18 its minter now reads: a manager whose minter was above its threshold
            _add(claims, DeploymentCheckLib.becomes(managers, "rebalanceable()", true));
        }

        // The anchor's tokens: every one the anchor's contracts and the multisig held burned, and each holding taken,
        // so every balance and supply is zero (Minter_v2_Emptier, MintableBurnableERC20_v1_Burner).
        _addTokenEmptied(
            claims,
            run.peggedTokenKey(input.markets[0].market),
            run.marketAddresses(input.markets[0].market).pegged
        );
        for (uint256 i = 0; i < input.markets.length; ++i) {
            _addTokenEmptied(
                claims,
                run.leveragedTokenKey(input.markets[i].market),
                run.marketAddresses(input.markets[i].market).leveraged
            );
        }

        DeploymentCheckLib.Claim[] memory built = new DeploymentCheckLib.Claim[](claims.count);
        for (uint256 c = 0; c < claims.count; ++c) {
            built[c] = claims.items[c];
        }
        return built;
    }

    /// @dev Claim the supply and every balance of `token`, named `key`, zero, where it has a supply: a token with none
    ///      has nothing to change.
    function _addTokenEmptied(Claims memory claims, string memory key, address token) private view {
        if (IERC20(token).totalSupply() == 0) {
            return;
        }
        _add(claims, DeploymentCheckLib.becomes(key, "openzeppelin.storage.ERC20._totalSupply", 0));
        _add(claims, DeploymentCheckLib.becomes(key, "openzeppelin.storage.ERC20._balances[*]", 0));
        _add(claims, DeploymentCheckLib.becomes(key, "totalSupply()", 0));
        _add(claims, DeploymentCheckLib.becomes(key, "balanceOf(*)", 0));
    }

    /// @dev The transfers `input`'s batch makes, in the order it makes them, each amount read on the active fork.
    function _transfers(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input
    ) internal returns (DeploymentCheckLib.Transfer[] memory built) {
        MarketAddresses memory redeeming = run.marketAddresses(input.markets[0].market);
        Transfers memory transfers = Transfers({
            items: new DeploymentCheckLib.Transfer[](64),
            count: 0,
            owner: run.owner(),
            pegged: redeeming.pegged,
            redeemingMinter: redeeming.minter,
            peggedBurned: new uint256[](input.markets.length),
            leveragedBurned: new uint256[](input.markets.length)
        });
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            transfers.peggedBurned[i] = IERC20(transfers.pegged).balanceOf(a.minter);
            transfers.leveragedBurned[i] = IERC20(a.leveraged).balanceOf(a.minter);
        }

        // each genesis: all it holds of the anchor to the redeeming minter, of its leveraged token to its minter, and of
        // its wrapped collateral to the multisig
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            address genesis = run.genesisAddress(input.markets[i].market);
            uint256 anchors = IERC20(transfers.pegged).balanceOf(genesis);
            _add(transfers, transfers.pegged, genesis, transfers.redeemingMinter, anchors);
            transfers.peggedBurned[0] += anchors;
            uint256 leveraged = IERC20(a.leveraged).balanceOf(genesis);
            _add(transfers, a.leveraged, genesis, a.minter, leveraged);
            transfers.leveragedBurned[i] += leveraged;
            _add(
                transfers,
                a.wrappedCollateral,
                genesis,
                transfers.owner,
                IERC20(a.wrappedCollateral).balanceOf(genesis)
            );
        }

        // the multisig's own anchors and leveraged tokens to the minters, where it holds any
        if (input.markets[0].ownerPegged != 0) {
            _add(transfers, transfers.pegged, transfers.owner, transfers.redeemingMinter, input.markets[0].ownerPegged);
            transfers.peggedBurned[0] += input.markets[0].ownerPegged;
        }
        for (uint256 i = 0; i < input.markets.length; ++i) {
            if (input.markets[i].ownerLeveraged != 0) {
                MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
                _add(transfers, a.leveraged, transfers.owner, a.minter, input.markets[i].ownerLeveraged);
                transfers.leveragedBurned[i] += input.markets[i].ownerLeveraged;
            }
        }

        // each holding taken: its refund from the multisig in the market's wrapped collateral, then the holding burned
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            for (uint256 t = 0; t < input.markets[i].takenSails.length; ++t) {
                address holder = input.markets[i].takenSails[t].holder;
                _add(transfers, a.wrappedCollateral, transfers.owner, holder, input.markets[i].takenSails[t].refund);
                _add(transfers, a.leveraged, holder, address(0), input.markets[i].takenAmounts[t]);
            }
        }

        // each pool: all it holds of the anchor to the redeeming minter, and of each reward token to the multisig
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            _addPoolEmptied(transfers, a.collateralPool, input.markets[i].collateralPoolImplementation);
            _addPoolEmptied(transfers, a.leveragedPool, input.markets[i].leveragedPoolImplementation);
        }

        // each minter, the redeeming one first: what it holds of the anchor and of its leveraged token burned, each
        // payment in its wrapped collateral, and the rest of that to the multisig
        for (uint256 i = 0; i < input.markets.length; ++i) {
            EmptyMarketsForSecondGenesis.MarketEmptyingInput memory market = input.markets[i];
            MarketAddresses memory a = run.marketAddresses(market.market);
            _add(transfers, transfers.pegged, a.minter, address(0), transfers.peggedBurned[i]);
            _add(transfers, a.leveraged, a.minter, address(0), transfers.leveragedBurned[i]);
            uint256 wrapped = IERC20(a.wrappedCollateral).balanceOf(a.minter);
            for (uint256 p = 0; p < market.payments.length; ++p) {
                _add(transfers, a.wrappedCollateral, a.minter, market.payments[p].receiver, market.payments[p].amount);
                wrapped -= market.payments[p].amount;
            }
            _add(transfers, a.wrappedCollateral, a.minter, transfers.owner, wrapped);
        }

        built = new DeploymentCheckLib.Transfer[](transfers.count);
        for (uint256 c = 0; c < transfers.count; ++c) {
            built[c] = transfers.items[c];
        }
    }

    /// @dev Add the transfers of `pool` emptied, its StabilityPool_v2 `implementation` naming its reward tokens: all it
    ///      holds of the anchor to the redeeming minter, which burns it, and of each reward token to the multisig.
    function _addPoolEmptied(Transfers memory transfers, address pool, address implementation) private {
        uint256 anchors = IERC20(transfers.pegged).balanceOf(pool);
        _add(transfers, transfers.pegged, pool, transfers.redeemingMinter, anchors);
        transfers.peggedBurned[0] += anchors;
        address[] memory rewardTokens = _rewardTokens(pool, implementation);
        for (uint256 r = 0; r < rewardTokens.length; ++r) {
            _add(transfers, rewardTokens[r], pool, transfers.owner, IERC20(rewardTokens[r]).balanceOf(pool));
        }
    }

    /// @dev Add `claim` to `claims`, growing the list where it is full.
    function _add(Claims memory claims, DeploymentCheckLib.Claim memory claim) private pure {
        if (claims.count == claims.items.length) {
            DeploymentCheckLib.Claim[] memory larger = new DeploymentCheckLib.Claim[](claims.items.length * 2);
            for (uint256 c = 0; c < claims.count; ++c) {
                larger[c] = claims.items[c];
            }
            claims.items = larger;
        }
        claims.items[claims.count++] = claim;
    }

    /// @dev Add a transfer to `transfers`, growing the list where it is full.
    function _add(Transfers memory transfers, address token, address from, address to, uint256 amount) private pure {
        if (transfers.count == transfers.items.length) {
            DeploymentCheckLib.Transfer[] memory larger = new DeploymentCheckLib.Transfer[](transfers.items.length * 2);
            for (uint256 c = 0; c < transfers.count; ++c) {
                larger[c] = transfers.items[c];
            }
            transfers.items = larger;
        }
        transfers.items[transfers.count++] = DeploymentCheckLib.Transfer(token, from, to, amount);
    }
}
