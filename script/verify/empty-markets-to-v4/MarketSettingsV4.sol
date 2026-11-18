// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Vm} from "forge-std/Vm.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";

import {IBaoOwnable} from "@bao/interfaces/IBaoOwnable.sol";
import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";
import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";

/// @title MarketSettingsV4 - the settings of a market's 1.4 minter, anchor token and genesis
/// @notice What a deploy writes to a market's minter, its anchor token - a PeggedToken_v1 - and its genesis, as against
///         what holders' actions write. Each value is serialized as a string into the JSON object the caller names, and
///         the object is returned, as `MarketSettings` does for the pools and the manager. The anchor token keeps no
///         roles: a market mints and burns it by being listed on it, which is read here instead.
contract MarketSettingsV4 {
    // The well-known forge cheatcode address, referenced directly: this is not a test contract.
    Vm private constant _vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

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

    /// @notice The genesis's settings: its owner, the minter and the three tokens it names, and whether it has ended.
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
        _vm.serializeString(objectKey, "genesis_leveragedToken", _vm.toString(IGenesis(genesis).LEVERAGED_TOKEN()));
        json = _vm.serializeString(objectKey, "genesis_ended", _vm.toString(IGenesis(genesis).genesisIsEnded()));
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
