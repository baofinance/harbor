// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Vm} from "forge-std/Vm.sol";
import {console} from "forge-std/console.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

import {IBaoOwnable} from "@bao/interfaces/IBaoOwnable.sol";
import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";
import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IStabilityPoolManager} from "@harbor/interfaces/IStabilityPoolManager.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {IYieldVaultManager} from "@harbor/interfaces/IYieldVaultManager.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";

/// @title MarketSettings - the settings of a market's contracts
/// @notice What a deploy writes to a 1.4 market's contracts - their config, owners and roles, the addresses each names,
///         its limits and windows, the reward tokens a pool distributes, the markets the anchor token lists - as against
///         what holders' actions write, its holdings. Each value is serialized as a string into the JSON object the
///         caller names, and the object is returned. The anchor token keeps no roles: a market mints and burns it by
///         being listed on it, which is read instead. A release 1.3 market's minter, pools, manager and genesis read
///         alike; its anchor token lists no markets.
/// @dev Held by `UpgradedMarketsMatchANativeDeploy`, which compares an upgraded market's settings with a native
///      deploy's, and by `LiveMarketsCarryOnV4Checks`, which compares a live market's settings and holdings before and
///      after its upgrade. A market's contracts are found by the deploy's own address functions on `deployment`, the run that
///      deployed or upgraded it, and by what those contracts name.
contract MarketSettings {
    // The well-known forge cheatcode address, referenced directly: this is not a test contract.
    Vm private constant _vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    /// @notice Two records of one contract, each a JSON object of string values, as a serialize function returns them:
    ///         the record `first`, named `firstName` in the log, and `second`, named `secondName`; `label` names the
    ///         contract.
    struct Records {
        string label;
        string firstName;
        string first;
        string secondName;
        string second;
    }

    /// @notice How many entries differ between the two `records`, each logged: an entry only one record holds, or a
    ///         value that differs once each address in `from` is read, in the second record, as the one at the same index
    ///         of `to`.
    function differences(
        Records memory records,
        address[] memory from,
        address[] memory to
    ) external view returns (uint256 count) {
        string[] memory keys = _vm.parseJsonKeys(records.first, "$");
        for (uint256 k = 0; k < keys.length; ++k) {
            string memory path = string.concat(".", keys[k]);
            string memory value = _vm.parseJsonString(records.first, path);
            if (!_vm.keyExistsJson(records.second, path)) {
                console.log(
                    string.concat(
                        records.label,
                        " ",
                        keys[k],
                        ": ",
                        records.firstName,
                        " ",
                        value,
                        ", ",
                        records.secondName,
                        " has none"
                    )
                );
                ++count;
            } else {
                string memory other = _vm.parseJsonString(records.second, path);
                for (uint256 a = 0; a < from.length; ++a) {
                    if (keccak256(bytes(other)) == keccak256(bytes(_vm.toString(from[a])))) {
                        other = _vm.toString(to[a]);
                        break;
                    }
                }
                if (keccak256(bytes(value)) != keccak256(bytes(other))) {
                    console.log(
                        string.concat(
                            records.label,
                            " ",
                            keys[k],
                            ": ",
                            records.firstName,
                            " ",
                            value,
                            ", ",
                            records.secondName,
                            " ",
                            other
                        )
                    );
                    ++count;
                }
            }
        }
        keys = _vm.parseJsonKeys(records.second, "$");
        for (uint256 k = 0; k < keys.length; ++k) {
            string memory path = string.concat(".", keys[k]);
            if (!_vm.keyExistsJson(records.first, path)) {
                console.log(
                    string.concat(
                        records.label,
                        " ",
                        keys[k],
                        ": ",
                        records.secondName,
                        " ",
                        _vm.parseJsonString(records.second, path),
                        ", ",
                        records.firstName,
                        " has none"
                    )
                );
                ++count;
            }
        }
    }

    /// @notice The minter's settings: its owner and config; the wrapped collateral, oracle and fee receiver it names,
    ///         with the implementation the oracle runs from its ERC-1967 slot; the roles the manager and genesis hold on
    ///         it; the reserve pool and the leveraged token it names, with the owner of each and the roles the minter
    ///         holds on it; and the anchor token it names, with its owner.
    function serializeMinter(
        string memory objectKey,
        HarborDeployer deployment,
        Config_MinterMarket market
    ) external returns (string memory json) {
        address minter = deployment.minterAddress(market);
        _vm.serializeString(objectKey, "minter_owner", _vm.toString(IBaoOwnable(minter).owner()));
        _vm.serializeString(objectKey, "minter_config", _vm.toString(abi.encode(IMinter(minter).config())));
        _vm.serializeString(
            objectKey,
            "minter_wrappedCollateralToken",
            _vm.toString(IMinter(minter).WRAPPED_COLLATERAL_TOKEN())
        );
        address oracle = IMinter(minter).priceOracle();
        _vm.serializeString(objectKey, "minter_priceOracle", _vm.toString(oracle));
        _vm.serializeString(
            objectKey,
            "minter_priceOracle_implementation",
            _vm.toString(address(uint160(uint256(_vm.load(oracle, ERC1967Utils.IMPLEMENTATION_SLOT)))))
        );
        _vm.serializeString(objectKey, "minter_feeReceiver", _vm.toString(IMinter(minter).feeReceiver()));
        _vm.serializeString(
            objectKey,
            "minter_rolesOf_manager",
            _vm.toString(IBaoRoles(minter).rolesOf(deployment.stabilityPoolManagerAddress(market)))
        );
        _vm.serializeString(
            objectKey,
            "minter_rolesOf_genesis",
            _vm.toString(IBaoRoles(minter).rolesOf(deployment.genesisAddress(market)))
        );
        _serializeRoleHolding(objectKey, "minter_reservePool", IMinter(minter).reservePool(), minter);
        _serializeRoleHolding(objectKey, "minter_leveragedToken", IMinter(minter).LEVERAGED_TOKEN(), minter);
        address anchor = IMinter(minter).PEGGED_TOKEN();
        _vm.serializeString(objectKey, "minter_peggedToken", _vm.toString(anchor));
        json = _vm.serializeString(objectKey, "minter_peggedToken_owner", _vm.toString(IBaoOwnable(anchor).owner()));
    }

    /// @notice The anchor token's settings: its owner, and each market it lists, in its order, with whether it mints.
    function serializeAnchorToken(
        string memory objectKey,
        HarborDeployer deployment,
        Config_MinterMarket market
    ) external returns (string memory json) {
        address token = deployment.peggedTokenAddress(market);
        json = _vm.serializeString(objectKey, "anchor_owner", _vm.toString(IBaoOwnable(token).owner()));
        address[] memory markets = IPeggedToken_v1(token).markets();
        json = _vm.serializeString(objectKey, "anchor_marketCount", _vm.toString(markets.length));
        for (uint256 i = 0; i < markets.length; ++i) {
            string memory key = string.concat("anchor_market_", _vm.toString(i));
            (bool listed, bool mints, ) = IPeggedToken_v1(token).marketOf(markets[i]);
            _vm.serializeString(objectKey, key, _vm.toString(markets[i]));
            _vm.serializeString(objectKey, string.concat(key, "_listed"), _vm.toString(listed));
            json = _vm.serializeString(objectKey, string.concat(key, "_mints"), _vm.toString(mints));
        }
    }

    /// @notice A stability pool's settings: its owner; its floor and asset; its reward period; the reward tokens it
    ///         distributes and those it no longer does; the roles the manager holds on it; its early-withdrawal fee,
    ///         where the fee goes and its withdrawal window; and the minter it names.
    function serializePool(
        string memory objectKey,
        HarborDeployer deployment,
        Config_MinterMarket market,
        HarborDeployer.StabilityPoolType poolType
    ) external returns (string memory json) {
        address pool = deployment.stabilityPoolAddress(market, poolType);
        _vm.serializeString(objectKey, "state_owner", _vm.toString(IBaoOwnable(pool).owner()));
        _vm.serializeString(
            objectKey,
            "state_minTotalAssetSupply",
            _vm.toString(IStabilityPool_v3(pool).MIN_TOTAL_ASSET_SUPPLY())
        );
        _vm.serializeString(objectKey, "state_assetToken", _vm.toString(IStabilityPool_v3(pool).ASSET_TOKEN()));
        _vm.serializeString(
            objectKey,
            "state_rewardPeriodLength",
            _vm.toString(uint256(IMultipleRewardDistributor(pool).REWARD_PERIOD_LENGTH()))
        );
        {
            address[] memory activeTokens = IMultipleRewardDistributor(pool).activeRewardTokens();
            _vm.serializeString(objectKey, "state_activeRewardTokenCount", _vm.toString(activeTokens.length));
            for (uint256 i = 0; i < activeTokens.length; ++i) {
                _vm.serializeString(
                    objectKey,
                    string.concat("state_reward_", _vm.toString(i), "_token"),
                    _vm.toString(activeTokens[i])
                );
            }
        }
        {
            address[] memory historicalTokens = IMultipleRewardDistributor(pool).historicalRewardTokens();
            _vm.serializeString(objectKey, "state_historicalRewardTokenCount", _vm.toString(historicalTokens.length));
            for (uint256 i = 0; i < historicalTokens.length; ++i) {
                _vm.serializeString(
                    objectKey,
                    string.concat("state_historicalRewardToken_", _vm.toString(i)),
                    _vm.toString(historicalTokens[i])
                );
            }
        }
        _vm.serializeString(
            objectKey,
            "state_rolesOf_manager",
            _vm.toString(IBaoRoles(pool).rolesOf(deployment.stabilityPoolManagerAddress(market)))
        );
        _vm.serializeString(
            objectKey,
            "state_earlyWithdrawalFee",
            _vm.toString(IStabilityPool_v3(pool).earlyWithdrawalFeeRatio())
        );
        _vm.serializeString(objectKey, "state_feeAddress", _vm.toString(IStabilityPool_v3(pool).feeReceiver()));
        {
            (uint64 startDelay, uint64 endWindow) = IStabilityPool_v3(pool).withdrawalWindow();
            _vm.serializeString(objectKey, "state_withdrawalStartDelay", _vm.toString(uint256(startDelay)));
            _vm.serializeString(objectKey, "state_withdrawalEndWindow", _vm.toString(uint256(endWindow)));
        }
        json = _vm.serializeString(objectKey, "state_minter", _vm.toString(IStabilityPool_v3(pool).MINTER()));
    }

    /// @notice The manager's settings: its owner and its pools; its harvest and rebalance ratios, ceilings, cut and
    ///         threshold; whom it pays; the minter and tokens it names; the interface it reports; and how many yield
    ///         vaults it compounds.
    function serializeManager(
        string memory objectKey,
        HarborDeployer deployment,
        Config_MinterMarket market
    ) external returns (string memory json) {
        address manager = deployment.stabilityPoolManagerAddress(market);
        _vm.serializeString(objectKey, "manager_owner", _vm.toString(IBaoOwnable(manager).owner()));
        {
            address[] memory pools = IStabilityPoolManager(manager).stabilityPools();
            for (uint256 i = 0; i < pools.length; ++i) {
                _vm.serializeString(
                    objectKey,
                    string.concat("manager_stabilityPool_", _vm.toString(i)),
                    _vm.toString(pools[i])
                );
            }
        }
        _vm.serializeString(
            objectKey,
            "manager_harvestBountyRatio",
            _vm.toString(IStabilityPoolManager(manager).harvestBountyRatio())
        );
        _vm.serializeString(
            objectKey,
            "manager_harvestCutRatio",
            _vm.toString(IStabilityPoolManager(manager).harvestCutRatio())
        );
        _vm.serializeString(
            objectKey,
            "manager_rebalanceBountyRatio",
            _vm.toString(IStabilityPoolManager(manager).rebalanceBountyRatio())
        );
        _vm.serializeString(
            objectKey,
            "manager_rebalanceThreshold",
            _vm.toString(IStabilityPoolManager(manager).rebalanceThreshold())
        );
        _vm.serializeString(
            objectKey,
            "manager_feeReceiver",
            _vm.toString(IStabilityPoolManager(manager).feeReceiver())
        );
        IStabilityPoolManager_v2 named = IStabilityPoolManager_v2(manager);
        _vm.serializeString(objectKey, "manager_minter", _vm.toString(named.MINTER()));
        _vm.serializeString(
            objectKey,
            "manager_wrappedCollateralToken",
            _vm.toString(named.WRAPPED_COLLATERAL_TOKEN())
        );
        _vm.serializeString(objectKey, "manager_peggedToken", _vm.toString(named.PEGGED_TOKEN()));
        _vm.serializeString(objectKey, "manager_leveragedToken", _vm.toString(named.LEVERAGED_TOKEN()));
        _vm.serializeString(
            objectKey,
            "manager_reportsStabilityPoolManager_v2",
            _vm.toString(IERC165(manager).supportsInterface(type(IStabilityPoolManager_v2).interfaceId))
        );
        _vm.serializeString(objectKey, "manager_harvestBountyCeiling", _vm.toString(named.harvestBountyCeiling()));
        _vm.serializeString(objectKey, "manager_rebalanceBountyCeiling", _vm.toString(named.rebalanceBountyCeiling()));
        _vm.serializeString(objectKey, "manager_rebalanceCutRatio", _vm.toString(named.rebalanceCutRatio()));
        json = _vm.serializeString(
            objectKey,
            "manager_yieldVaultCount",
            _vm.toString(IYieldVaultManager(manager).yieldVaultCount())
        );
    }

    /// @notice The genesis's settings: its owner, the minter and the three tokens it names. Whether it has ended is its
    ///         market's stage, which the owner's `endGenesis` sets, not a setting.
    function serializeGenesis(
        string memory objectKey,
        HarborDeployer deployment,
        Config_MinterMarket market
    ) external returns (string memory json) {
        address genesis = deployment.genesisAddress(market);
        _vm.serializeString(objectKey, "genesis_owner", _vm.toString(IBaoOwnable(genesis).owner()));
        _vm.serializeString(objectKey, "genesis_minter", _vm.toString(IGenesis(genesis).MINTER()));
        _vm.serializeString(
            objectKey,
            "genesis_wrappedCollateralToken",
            _vm.toString(IGenesis(genesis).WRAPPED_COLLATERAL_TOKEN())
        );
        _vm.serializeString(objectKey, "genesis_peggedToken", _vm.toString(IGenesis(genesis).PEGGED_TOKEN()));
        json = _vm.serializeString(
            objectKey,
            "genesis_leveragedToken",
            _vm.toString(IGenesis(genesis).LEVERAGED_TOKEN())
        );
    }

    /// @dev Serialize `key` as `target`, a contract the minter names; `key`_owner as its owner; and `key`_rolesOf_minter
    ///      as the roles `minter` holds on it.
    function _serializeRoleHolding(string memory objectKey, string memory key, address target, address minter) private {
        _vm.serializeString(objectKey, key, _vm.toString(target));
        _vm.serializeString(objectKey, string.concat(key, "_owner"), _vm.toString(IBaoOwnable(target).owner()));
        _vm.serializeString(
            objectKey,
            string.concat(key, "_rolesOf_minter"),
            _vm.toString(IBaoRoles(target).rolesOf(minter))
        );
    }
}
