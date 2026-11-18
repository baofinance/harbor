// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Vm} from "forge-std/Vm.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {LibString} from "@solady/utils/LibString.sol";

import {DeploymentState} from "@bao-script/deployment/DeploymentState.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IStabilityPool} from "@harbor/interfaces/IStabilityPool.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {HolderCaptureLib} from "@harbor-script/holders/HolderCaptureLib.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {pausedAnswer} from "@harbor-script/src/Pausers.sol";
import {Genesis} from "@harbor-script/src/contracts/Genesis.sol";
import {LeveragedToken} from "@harbor-script/src/contracts/LeveragedToken.sol";
import {Minter} from "@harbor-script/src/contracts/Minter.sol";
import {PeggedToken} from "@harbor-script/src/contracts/PeggedToken.sol";
import {StabilityPool} from "@harbor-script/src/contracts/StabilityPool.sol";
import {StabilityPoolManager} from "@harbor-script/src/contracts/StabilityPoolManager.sol";

/// @notice The upgrade of live markets to release 1.4 - PeggedToken_v1, MintableBurnableERC20_v2, ReservePool_v2,
///         Minter_v4, StabilityPool_v3, StabilityPoolManager_v3 and Genesis_v2 - as one Safe batch per anchor.
/// @dev Each contract's upgrade is one step here, which any market's upgrade takes: the implementation built by the
///      deploy's own function, the proxy upgraded to it, then the settings the deploy writes, queued through the
///      deploy's own `write*Settings` with `Write.Queued`, so an upgraded contract holds what a fresh deploy's holds.
///      The anchor token goes first: Minter_v4 reads its market's minted count from it.
///
///      This file's entry point upgrades an anchor whose markets hold nothing - none of its tokens outstanding, no
///      minter recording backing, no pool holding a deposit or a reward stream - so nothing is migrated: GOLD and
///      SILVER once emptied, and MCAP and USD, which never opened. Such a market's state is read where it answers:
///      a paused contract back on the implementation it ran before its pause, read from its ERC-1967 slot at the
///      capture's block, in a snapshot reverted afterwards.
abstract contract UpgradeMarketToV4 is
    Minter,
    StabilityPool,
    StabilityPoolManager,
    LeveragedToken,
    PeggedToken,
    Genesis
{
    Vm private constant _vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    string private constant _WHAT = "upgrade to release 1.4";

    /// @notice What one empty market's upgrade needs from it: the reward tokens each of its pools has registered.
    struct EmptyMarketUpgradeInput {
        Config_MinterMarket market;
        address[] collateralPoolRewardTokens;
        address[] leveragedPoolRewardTokens;
    }

    /// @notice What the upgrade of an anchor whose markets hold nothing needs: each market's input.
    struct EmptyAnchorUpgradeInput {
        string peg;
        EmptyMarketUpgradeInput[] markets;
    }

    /// @notice The contract named `key` reads `value` for `what`, where an empty market reads zero.
    error MarketNotEmpty(string key, string what, uint256 value);

    /// @notice The genesis named `key` has ended, so it cannot open its market.
    error GenesisHasEnded(string key);

    /// @notice The `given` markets for `peg` are not the peg's `ofThePeg` markets, one for one.
    error MarketsGivenAreNotThePegs(string peg, uint256 given, uint256 ofThePeg);

    // ─── Read: an anchor whose markets hold nothing ────────────────────────────

    /// @notice Read what upgrading the anchor `peg`, whose markets are `markets`, needs, at the fork selected, and
    ///         refuse unless `markets` are the peg's markets, one for one, the anchor and each market hold nothing, and
    ///         each genesis has not ended. The markets are read in the peg's own order, which the upgrade lists them
    ///         in. A paused contract is read on the implementation it ran at the capture's block of `capture`, on
    ///         `network`.
    /// @dev This deployer must be persistent across forks. A script is; a test that holds a deployer makes it so.
    function readEmptyAnchorUpgrade(
        string memory peg,
        Config_MinterMarket[] memory markets,
        string memory capture,
        string memory network
    ) internal returns (EmptyAnchorUpgradeInput memory input) {
        address[] memory paused = _pausedContracts(markets);
        address[] memory before = _implementationsAtTheCapture(paused, markets, capture, network);

        uint256 snapshot = _vm.snapshotState();
        _vm.startPrank(owner());
        for (uint256 i = 0; i < paused.length; ++i) {
            UUPSUpgradeable(paused[i]).upgradeToAndCall(before[i], "");
        }
        _vm.stopPrank();

        _requireZero(peggedTokenKey(peg), "supply", IERC20(peggedTokenAddress(peg)).totalSupply());
        input.peg = peg;
        // In the peg's own order, the order a deploy lists its markets on the anchor token in: a redemption takes one
        // minimum per market, in that order.
        (, Config_MinterMarket[] memory ofThePeg) = pegNamed(peg);
        if (ofThePeg.length != markets.length) {
            revert MarketsGivenAreNotThePegs(peg, markets.length, ofThePeg.length);
        }
        input.markets = new EmptyMarketUpgradeInput[](markets.length);
        for (uint256 i = 0; i < ofThePeg.length; ++i) {
            input.markets[i] = _readEmptyMarket(markets[_indexOf(markets, minterAddress(ofThePeg[i]), peg)]);
        }
        _vm.revertToState(snapshot);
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

    /// @dev The minters, pools and genesis contracts of `markets` that the pausers refuse calls to, at the fork
    ///      selected.
    function _pausedContracts(Config_MinterMarket[] memory markets) private returns (address[] memory paused) {
        address[] memory all = new address[](4 * markets.length);
        uint256 count;
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory addresses = marketAddresses(markets[i]);
            count = _addIfPaused(all, count, addresses.minter, abi.encodeCall(IMinter.config, ()));
            count = _addIfPaused(
                all,
                count,
                addresses.collateralPool,
                abi.encodeCall(IStabilityPool.totalAssetSupply, ())
            );
            count = _addIfPaused(
                all,
                count,
                addresses.leveragedPool,
                abi.encodeCall(IStabilityPool.totalAssetSupply, ())
            );
            count = _addIfPaused(all, count, genesisAddress(markets[i]), abi.encodeCall(IGenesis.genesisIsEnded, ()));
        }
        paused = new address[](count);
        for (uint256 i = 0; i < count; ++i) {
            paused[i] = all[i];
        }
    }

    function _addIfPaused(
        address[] memory list,
        uint256 count,
        address proxy,
        bytes memory call
    ) private view returns (uint256) {
        (, bool paused) = pausedAnswer(proxy, call);
        if (paused) {
            list[count] = proxy;
            return count + 1;
        }
        return count;
    }

    /// @dev The implementation each of `proxies` ran at the capture's block, from its ERC-1967 slot. The fork selected
    ///      before is selected again after.
    function _implementationsAtTheCapture(
        address[] memory proxies,
        Config_MinterMarket[] memory markets,
        string memory capture,
        string memory network
    ) private returns (address[] memory implementations) {
        implementations = new address[](proxies.length);
        if (proxies.length == 0) {
            return implementations;
        }
        uint256 head = _vm.activeFork();
        // A contract made on one fork is absent from another unless persistent: the market configs.
        for (uint256 i = 0; i < markets.length; ++i) {
            _vm.makePersistent(address(markets[i]));
        }
        _vm.createSelectFork(network, HolderCaptureLib.captureBlock(capture));
        for (uint256 i = 0; i < proxies.length; ++i) {
            implementations[i] = address(uint160(uint256(_vm.load(proxies[i], ERC1967Utils.IMPLEMENTATION_SLOT))));
        }
        _vm.selectFork(head);
    }

    /// @dev `config`'s market's input, refusing unless it holds nothing and its genesis has not ended.
    function _readEmptyMarket(Config_MinterMarket config) private returns (EmptyMarketUpgradeInput memory input) {
        MarketAddresses memory addresses = marketAddresses(config);
        string memory minter = minterKey(config);
        _requireZero(minter, "pegged count", IMinter(addresses.minter).peggedTokenBalance());
        _requireZero(minter, "backing record", IMinter(addresses.minter).collateralTokenBalance());
        _requireZero(
            minter,
            "wrapped collateral held",
            IERC20(addresses.wrappedCollateral).balanceOf(addresses.minter)
        );
        _requireZero(leveragedTokenKey(config), "supply", IERC20(addresses.leveraged).totalSupply());
        input.market = config;
        input.collateralPoolRewardTokens = _readEmptyPool(
            stabilityPoolKey(config, StabilityPoolType.Collateral),
            addresses.collateralPool
        );
        input.leveragedPoolRewardTokens = _readEmptyPool(
            stabilityPoolKey(config, StabilityPoolType.Leveraged),
            addresses.leveragedPool
        );
        if (IGenesis(genesisAddress(config)).genesisIsEnded()) {
            revert GenesisHasEnded(genesisKey(config));
        }
    }

    /// @dev The reward tokens the pool named `key` at `pool` has registered, refusing unless it has no supply and every
    ///      reward stream record is zero.
    function _readEmptyPool(string memory key, address pool) private view returns (address[] memory tokens) {
        _requireZero(key, "supply", IStabilityPool(pool).totalAssetSupply());
        tokens = IMultipleRewardDistributor(pool).activeRewardTokens();
        for (uint256 t = 0; t < tokens.length; ++t) {
            (uint256 lastUpdate, uint256 finishAt, uint256 rate, uint256 queued) = IMultipleRewardDistributor(pool)
                .rewardData(tokens[t]);
            _requireZero(key, "reward stream record", lastUpdate | finishAt | rate | queued);
        }
    }

    function _requireZero(string memory key, string memory what, uint256 value) private pure {
        if (value != 0) {
            revert MarketNotEmpty(key, what, value);
        }
    }

    // ─── Queue ─────────────────────────────────────────────────────────────────

    /// @notice Queue the upgrade `input` describes as one Safe batch for the multisig, named after its anchor: the
    ///         anchor token to PeggedToken_v1, with no market counted, then each market listed on it; then each
    ///         market's contracts, each to its 1.4 implementation with the settings a deploy writes. Every
    ///         implementation is recorded in the state returned and saved.
    /// @dev The deployment state is made as every deploy run makes it: the state file when the run persists, a fresh
    ///      state when it does not.
    function upgradeEmptyAnchorToV4(
        EmptyAnchorUpgradeInput memory input,
        string memory network
    ) internal returns (DeploymentTypes.State memory state) {
        state = _shouldPersistState()
            ? DeploymentState.load(_stateFileRead(), saltPrefix(), network)
            : DeploymentState.fresh(saltPrefix(), network);
        state.baoFactory = baoFactory();
        _reportRun(_WHAT, saltPrefix(), network);

        queuePeggedTokenUpgrade(state, input.peg, new address[](0));
        for (uint256 i = 0; i < input.markets.length; ++i) {
            writePeggedTokenMarket(input.markets[i].market, Write.Queued);
        }
        for (uint256 i = 0; i < input.markets.length; ++i) {
            queueMarketContractsUpgrade(
                state,
                input.markets[i].market,
                input.markets[i].collateralPoolRewardTokens,
                input.markets[i].leveragedPoolRewardTokens
            );
        }
        flush(input.peg, string.concat(input.peg, ": ", _WHAT));

        _saveState(state);
        _reportRunComplete(_WHAT);
    }

    // ─── The steps any market's upgrade takes ──────────────────────────────────

    /// @notice Queue the anchor token of `peg` upgraded to PeggedToken_v1, counting the markets of `countedMinters`
    ///         from their minters' counts, which must sum to its supply.
    function queuePeggedTokenUpgrade(
        DeploymentTypes.State memory state,
        string memory peg,
        address[] memory countedMinters
    ) internal {
        string memory key = peggedTokenKey(peg);
        address implementation = deployPeggedTokenImplementation(state, key);
        queue(
            key,
            abi.encodeCall(
                UUPSUpgradeable.upgradeToAndCall,
                (implementation, abi.encodeCall(IPeggedToken_v1.initializeMarkets, (countedMinters)))
            ),
            string.concat(
                "upgrade to PeggedToken_v1, counting ",
                LibString.toString(countedMinters.length),
                " markets by their minters' counts"
            )
        );
    }

    /// @notice Queue each contract of `config`'s market upgraded to its 1.4 implementation, then its settings: the
    ///         leveraged token, the reserve pool, the minter, the two pools - registering only the reward tokens of their
    ///         type not among `collateralPoolRewardTokens` and `leveragedPoolRewardTokens` - the manager and the genesis.
    function queueMarketContractsUpgrade(
        DeploymentTypes.State memory state,
        Config_MinterMarket config,
        address[] memory collateralPoolRewardTokens,
        address[] memory leveragedPoolRewardTokens
    ) internal {
        MarketAddresses memory addresses = marketAddresses(config);

        string memory key = leveragedTokenKey(config);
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

        _queuePoolUpgrade(state, config, StabilityPoolType.Collateral, addresses, collateralPoolRewardTokens);
        _queuePoolUpgrade(state, config, StabilityPoolType.Leveraged, addresses, leveragedPoolRewardTokens);

        key = stabilityPoolManagerKey(config);
        implementation = deployStabilityPoolManagerImplementation(state, key, addresses);
        _queueUpgrade(key, implementation, "StabilityPoolManager_v3");
        writeStabilityPoolManagerSettings(config, Write.Queued);

        key = genesisKey(config);
        _queueUpgrade(key, deployGenesisImplementation(state, key, addresses), "Genesis_v2");
    }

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
