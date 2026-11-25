// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {DeploymentCheckLib} from "@bao-test/snap/DeploymentCheckLib.sol";
import {DeploymentSnapLib} from "@bao-test/snap/DeploymentSnapLib.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {DecrementalFloatingPoint} from "@harbor/math/DecrementalFloatingPoint.sol";

import {EmptyMarketsForSecondGenesis} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";

import {
    AnchorEmptiedChecks,
    GoldEmptiedChecks,
    SilverEmptiedChecks
} from "@harbor-test/harness/EmptyMarketsForSecondGenesisChecks.sol";

/// @title AnchorEmptyingClaims
/// @notice Every change an anchor's emptying makes to its deployment, claimed with the value it ends with: checked by
///         DeploymentCheckLib around the batch's execution, or its replay where it already ran.
/// @dev The claims are built from the read the batch is built from (each market's implementations, the genesis
///      depositors and the pool holders it lists) and from the code of the one-shot emptiers that make each change.
///      A claim names each contract by its own key, so a contract that misses its change fails it. Where whether a
///      value changes depends on the market's state before the batch, which a paused market's views do not show, the
///      claim names the anchor's contracts of the kind by a pattern instead (`GOLD::*::minter`).
///      The run needs the listing and the folder `run-campaign-test --state` names (README.md).
abstract contract AnchorEmptyingClaims is AnchorEmptiedChecks {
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

    /// @dev The listing of the deployment's contracts `run-campaign-test --state` wrote.
    function _listing() internal view virtual returns (string memory) {
        return vm.envString(DeploymentCheckLib.LISTING);
    }

    /// @dev The folder `run-campaign-test` names for the checks' files.
    function _checksFolder() internal view virtual returns (string memory) {
        return vm.envString(DeploymentCheckLib.FOLDER);
    }

    // Every change the anchor's batch makes to its deployment is claimed with the value it ends with, and every claim
    // claims a change.
    function test_claimsEveryChange() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read(_anchor());
        DeploymentCheckLib.Claim[] memory claims = _claims(input);
        DeploymentSnapLib.Implementation[] memory deployed = _buildTheBatch(input);
        uint256 before = DeploymentCheckLib.begin();
        _runTheBatch(input);
        DeploymentCheckLib.end(
            DeploymentCheckLib.Check({
                before: before,
                listing: vm.readFile(_listing()),
                prefix: string.concat(_anchor(), "::"),
                known: new address[](0),
                implementations: deployed,
                claims: claims,
                folder: string.concat(_checksFolder(), "/", _anchor())
            })
        );
    }

    /// @dev The claims of `input`'s batch.
    function _claims(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input
    ) internal returns (DeploymentCheckLib.Claim[] memory) {
        Claims memory claims = Claims(new DeploymentCheckLib.Claim[](64), 0);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            EmptyMarketsForSecondGenesis.MarketEmptyingInput memory market = input.markets[i];

            // The genesis: left on the pauser, its records those of a genesis before its first deposit
            // (Genesis_v1_Emptier), so `claimable` refuses, as an unended genesis does.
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
                    string.concat(vm.toString(market.genesisImplementation), " (Genesis_v1), paused by the batch")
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

            // Each pool: its supply recorded empty at the batch's time, in its history too, each listed holder's record
            // and the reward stream records deleted (StabilityPool_v2_Emptier).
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
                    DeploymentCheckLib.becomes(
                        pool,
                        "bao.storage.StabilityPool.totalAssetSupplyHistory[*].product",
                        uint256(DecrementalFloatingPoint.init())
                    )
                );
                _add(
                    claims,
                    DeploymentCheckLib.becomesTheBlockTime(
                        pool,
                        "bao.storage.StabilityPool.totalAssetSupplyHistory[*].updatedAt"
                    )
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
        // asked of its own Minter_v2, the minter put back on it in a snapshot, as the oracle stands now
        uint256 snapshot = vm.snapshotState();
        address redeemingMinter = run.marketAddresses(input.markets[0].market).minter;
        _backOn(redeemingMinter, input.markets[0].minterImplementation);
        uint256 peggedPriceBefore = IMinter(redeemingMinter).peggedTokenPrice();
        vm.revertToState(snapshot);
        if (peggedPriceBefore < 1 ether) {
            _add(claims, DeploymentCheckLib.becomes(redeeming, "peggedTokenPrice()", 1 ether));
        }

        // The changes whose presence depends on the market's state before the batch, by the anchor's contracts of the
        // kind. `stabilityPool*` also matches the managers, which have neither label.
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
        _add(claims, DeploymentCheckLib.changes(minters, "mintPeggedTokenIncentiveRatio()", INCENTIVE_RATIO_REASON));
        _add(claims, DeploymentCheckLib.changes(minters, "redeemPeggedTokenIncentiveRatio()", INCENTIVE_RATIO_REASON));
        _add(claims, DeploymentCheckLib.changes(minters, "mintLeveragedTokenIncentiveRatio()", INCENTIVE_RATIO_REASON));
        _add(
            claims,
            DeploymentCheckLib.changes(minters, "redeemLeveragedTokenIncentiveRatio()", INCENTIVE_RATIO_REASON)
        );
        // StabilityPoolManager_v1 answers `collateralRatio() < rebalanceThreshold`, and each market's threshold is
        // above the 1e18 its minter now reads: a manager whose minter was above its threshold
        _add(claims, DeploymentCheckLib.becomes(managers, "rebalanceable()", true));

        DeploymentCheckLib.Claim[] memory built = new DeploymentCheckLib.Claim[](claims.count);
        for (uint256 c = 0; c < claims.count; ++c) {
            built[c] = claims.items[c];
        }
        return built;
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
}

/// @title GoldEmptyingClaims
/// @notice Every change GOLD's emptying makes, claimed.
abstract contract GoldEmptyingClaims is GoldEmptiedChecks, AnchorEmptyingClaims {}

/// @title SilverEmptyingClaims
/// @notice Every change SILVER's emptying makes, claimed.
abstract contract SilverEmptyingClaims is SilverEmptiedChecks, AnchorEmptyingClaims {}
