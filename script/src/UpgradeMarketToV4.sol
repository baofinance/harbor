// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {LibString} from "@solady/utils/LibString.sol";

import {DeploymentState} from "@bao-script/deployment/DeploymentState.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IStabilityPool} from "@harbor/interfaces/IStabilityPool.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {Genesis} from "@harbor-script/src/contracts/Genesis.sol";
import {LeveragedToken} from "@harbor-script/src/contracts/LeveragedToken.sol";
import {Minter} from "@harbor-script/src/contracts/Minter.sol";
import {PeggedToken} from "@harbor-script/src/contracts/PeggedToken.sol";
import {StabilityPool} from "@harbor-script/src/contracts/StabilityPool.sol";
import {StabilityPoolManager} from "@harbor-script/src/contracts/StabilityPoolManager.sol";

/// @notice The upgrade of an anchor's markets to release 1.4 - PeggedToken_v1, MintableBurnableERC20_v2, ReservePool_v2,
///         Minter_v4, StabilityPool_v3, StabilityPoolManager_v3 and Genesis_v2 - as one Safe batch per anchor.
/// @dev Each contract's upgrade is the same on every market: the implementation built by the deploy's own function, the
///      proxy upgraded to it, then the settings the deploy writes, queued through the deploy's own `write*Settings` with
///      `Write.Queued`, so an upgraded contract holds what a fresh deploy's holds. The anchor token goes first: it lists
///      each market and counts it from its minter, and Minter_v4 reads its market's count from it.
///
///      The upgrade takes two kinds of anchor, told apart by what they hold:
///      - an anchor that holds nothing - none of its tokens outstanding, no minter recording backing, no pool holding a
///        deposit or a reward stream - each genesis not ended, so each market opens through it: GOLD and SILVER once
///        emptied, MCAP once restored, and USD, which never opened, each on release 1.2;
///      - an anchor that holds something, each minter and manager on release 1.3, which carried its holders across:
///        BTC, ETH and EUR.
///      Any other anchor is refused: the batch carries none of release 1.3's migrations of what holders hold.
abstract contract UpgradeMarketToV4 is
    Minter,
    StabilityPool,
    StabilityPoolManager,
    LeveragedToken,
    PeggedToken,
    Genesis
{
    string private constant _WHAT = "upgrade to release 1.4";

    /// @notice What one market's upgrade needs from it: the reward tokens each of its pools has registered.
    struct MarketUpgradeInput {
        Config_MinterMarket market;
        address[] collateralPoolRewardTokens;
        address[] leveragedPoolRewardTokens;
    }

    /// @notice What an anchor's upgrade needs: each market's input, in the peg's order.
    struct AnchorUpgradeInput {
        string peg;
        MarketUpgradeInput[] markets;
    }

    /// @dev The first thing an anchor holds, as the read finds it: the contract named `key` reads `value` for `what`.
    ///      `value` is zero while the read has found nothing held.
    struct Holding {
        string key;
        string what;
        uint256 value;
    }

    /// @notice The contract named `heldBy` reads `value` for `what`, and the contract named `offRelease13`, a minter or
    ///         manager of the anchor, does not report its release 1.3 interface: an anchor that holds anything is
    ///         upgraded only from release 1.3.
    error HeldOffRelease13(string heldBy, string what, uint256 value, string offRelease13);

    /// @notice The genesis named `key` has ended, so it cannot open its market.
    error GenesisHasEnded(string key);

    /// @notice The `given` markets for `peg` are not the peg's `ofThePeg` markets, one for one.
    error MarketsGivenAreNotThePegs(string peg, uint256 given, uint256 ofThePeg);

    // ─── Read ──────────────────────────────────────────────────────────────────

    /// @notice Read what upgrading the anchor `peg`, whose markets are `markets`, needs, at the fork selected, and
    ///         refuse unless `markets` are the peg's markets, one for one, and the anchor is one the upgrade takes:
    ///         holding nothing, each genesis not ended; or holding something, each minter and manager on release 1.3.
    ///         The markets are read in the peg's own order, which the upgrade lists them in.
    function readAnchorUpgrade(
        string memory peg,
        Config_MinterMarket[] memory markets
    ) internal returns (AnchorUpgradeInput memory input) {
        Holding memory held;
        _hold(held, peggedTokenKey(peg), "supply", IERC20(peggedTokenAddress(peg)).totalSupply());
        input.peg = peg;
        // In the peg's own order, the order a deploy lists its markets on the anchor token in: a redemption takes one
        // minimum per market, in that order.
        (, Config_MinterMarket[] memory ofThePeg) = pegNamed(peg);
        if (ofThePeg.length != markets.length) {
            revert MarketsGivenAreNotThePegs(peg, markets.length, ofThePeg.length);
        }
        input.markets = new MarketUpgradeInput[](markets.length);
        for (uint256 i = 0; i < ofThePeg.length; ++i) {
            input.markets[i] = _readMarket(markets[_indexOf(markets, minterAddress(ofThePeg[i]), peg)], held);
        }
        for (uint256 i = 0; i < input.markets.length; ++i) {
            Config_MinterMarket config = input.markets[i].market;
            if (held.value == 0) {
                if (IGenesis(genesisAddress(config)).genesisIsEnded()) {
                    revert GenesisHasEnded(genesisKey(config));
                }
            } else {
                _requireRelease13(minterKey(config), minterAddress(config), type(IMinter_v3).interfaceId, held);
                _requireRelease13(
                    stabilityPoolManagerKey(config),
                    stabilityPoolManagerAddress(config),
                    type(IStabilityPoolManager_v2).interfaceId,
                    held
                );
            }
        }
    }

    /// @dev The index in `markets` of the one whose minter is `minter`, refusing when none is.
    function _indexOf(
        Config_MinterMarket[] memory markets,
        address minter,
        string memory peg
    ) private returns (uint256) {
        for (uint256 i = 0; i < markets.length; ++i) {
            if (minterAddress(markets[i]) == minter) {
                return i;
            }
        }
        revert MarketsGivenAreNotThePegs(peg, markets.length, markets.length);
    }

    /// @dev `config`'s market's input, with what it holds recorded in `held`: its minter's count, backing record and
    ///      wrapped collateral held, its leveraged token's supply, then each pool's supply and reward stream records.
    function _readMarket(
        Config_MinterMarket config,
        Holding memory held
    ) private returns (MarketUpgradeInput memory input) {
        MarketAddresses memory addresses = marketAddresses(config);
        string memory minter = minterKey(config);
        _hold(held, minter, "pegged count", IMinter(addresses.minter).peggedTokenBalance());
        _hold(held, minter, "backing record", IMinter(addresses.minter).collateralTokenBalance());
        _hold(held, minter, "wrapped collateral held", IERC20(addresses.wrappedCollateral).balanceOf(addresses.minter));
        _hold(held, leveragedTokenKey(config), "supply", IERC20(addresses.leveraged).totalSupply());
        input.market = config;
        input.collateralPoolRewardTokens = _readPool(
            stabilityPoolKey(config, StabilityPoolType.Collateral),
            addresses.collateralPool,
            held
        );
        input.leveragedPoolRewardTokens = _readPool(
            stabilityPoolKey(config, StabilityPoolType.Leveraged),
            addresses.leveragedPool,
            held
        );
    }

    /// @dev The reward tokens the pool named `key` at `pool` has registered, with its supply and each reward stream
    ///      record recorded in `held`.
    function _readPool(
        string memory key,
        address pool,
        Holding memory held
    ) private view returns (address[] memory tokens) {
        _hold(held, key, "supply", IStabilityPool(pool).totalAssetSupply());
        tokens = IMultipleRewardDistributor(pool).activeRewardTokens();
        for (uint256 t = 0; t < tokens.length; ++t) {
            (uint256 lastUpdate, uint256 finishAt, uint256 rate, uint256 queued) = IMultipleRewardDistributor(pool)
                .rewardData(tokens[t]);
            _hold(held, key, "reward stream record", lastUpdate | finishAt | rate | queued);
        }
    }

    /// @dev Record in `held` that the contract named `key` reads `value` for `what`, unless `held` already records
    ///      something held: `held` keeps the first.
    function _hold(Holding memory held, string memory key, string memory what, uint256 value) private pure {
        if (held.value == 0) {
            (held.key, held.what, held.value) = (key, what, value);
        }
    }

    /// @dev Refuse, naming the holding `held`, unless the contract named `key` at `target` reports `interfaceId`, its
    ///      release 1.3 interface.
    function _requireRelease13(
        string memory key,
        address target,
        bytes4 interfaceId,
        Holding memory held
    ) private view {
        if (!IERC165(target).supportsInterface(interfaceId)) {
            revert HeldOffRelease13(held.key, held.what, held.value, key);
        }
    }

    // ─── Queue ─────────────────────────────────────────────────────────────────

    /// @notice Queue the upgrade `input` describes as one Safe batch for the multisig, named after its anchor: the
    ///         anchor token to PeggedToken_v1, listing each market by its minter, in the peg's order, counted at the
    ///         minter's count; then each market's contracts, each to its 1.4 implementation with the settings a deploy
    ///         writes: the leveraged token, the reserve pool, the minter, the two pools - registering only the reward
    ///         tokens of their type not registered already - the manager and the genesis. Every implementation is
    ///         recorded in the state returned and saved.
    /// @dev The deployment state is made as every deploy run makes it: the state file when the run persists, a fresh
    ///      state when it does not.
    function upgradeAnchorToV4(
        AnchorUpgradeInput memory input,
        string memory network
    ) internal returns (DeploymentTypes.State memory state) {
        state = _shouldPersistState()
            ? DeploymentState.load(_stateFileRead(), saltPrefix(), network)
            : DeploymentState.fresh(saltPrefix(), network);
        state.baoFactory = baoFactory();
        _reportRun(_WHAT, saltPrefix(), network);

        address[] memory minters = new address[](input.markets.length);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            minters[i] = minterAddress(input.markets[i].market);
        }
        string memory key = peggedTokenKey(input.peg);
        queue(
            key,
            abi.encodeCall(
                UUPSUpgradeable.upgradeToAndCall,
                (
                    deployPeggedTokenImplementation(state, key),
                    abi.encodeCall(IPeggedToken_v1.initializeMarkets, (minters))
                )
            ),
            string.concat(
                "upgrade to PeggedToken_v1, counting ",
                LibString.toString(minters.length),
                " markets by their minters' counts"
            )
        );

        for (uint256 i = 0; i < input.markets.length; ++i) {
            Config_MinterMarket config = input.markets[i].market;
            MarketAddresses memory addresses = marketAddresses(config);

            key = leveragedTokenKey(config);
            address implementation = deployLeveragedTokenImplementation(state, key);
            _queueUpgrade(key, implementation, "MintableBurnableERC20_v2");
            writeLeveragedTokenSettings(config, implementation, Write.Queued);

            key = reservePoolKey(config);
            implementation = deployReservePoolImplementation(state, key);
            _queueUpgrade(key, implementation, "ReservePool_v2");
            writeReservePoolSettings(config, implementation, Write.Queued);

            key = minterKey(config);
            implementation = deployMinterImplementation(state, key, addresses);
            _queueUpgrade(key, implementation, "Minter_v4");
            writeMinterSettings(config, implementation, Write.Queued);

            _queuePoolUpgrade(
                state,
                config,
                StabilityPoolType.Collateral,
                addresses,
                input.markets[i].collateralPoolRewardTokens
            );
            _queuePoolUpgrade(
                state,
                config,
                StabilityPoolType.Leveraged,
                addresses,
                input.markets[i].leveragedPoolRewardTokens
            );

            key = stabilityPoolManagerKey(config);
            implementation = deployStabilityPoolManagerImplementation(state, key, addresses);
            _queueUpgrade(key, implementation, "StabilityPoolManager_v3");
            writeStabilityPoolManagerSettings(config, Write.Queued);

            key = genesisKey(config);
            _queueUpgrade(key, deployGenesisImplementation(state, key, addresses), "Genesis_v2");
        }
        flush(input.peg, string.concat(input.peg, ": ", _WHAT));

        _saveState(state);
        _reportRunComplete(_WHAT);
    }

    /// @dev Queue the pool of `poolType` of `config`'s market upgraded to StabilityPool_v3, then its settings,
    ///      registering only the reward tokens of its type not among `registered`.
    function _queuePoolUpgrade(
        DeploymentTypes.State memory state,
        Config_MinterMarket config,
        StabilityPoolType poolType,
        MarketAddresses memory addresses,
        address[] memory registered
    ) private {
        string memory key = stabilityPoolKey(config, poolType);
        address implementation = deployStabilityPoolImplementation(state, key, poolType, config, addresses);
        _queueUpgrade(key, implementation, "StabilityPool_v3");
        writeStabilityPoolSettings(poolType, config, implementation, registered, Write.Queued);
    }

    /// @dev Queue the proxy keyed `key` upgraded to `implementation`, a `contractType`.
    function _queueUpgrade(string memory key, address implementation, string memory contractType) private {
        queue(
            key,
            abi.encodeCall(UUPSUpgradeable.upgradeToAndCall, (implementation, "")),
            string.concat("upgrade to ", contractType)
        );
    }
}
