// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Address} from "@openzeppelin/contracts/utils/Address.sol";

import {HarborReporting} from "@harbor-script/src/HarborReporting.sol";
import {SaltString} from "@bao-script/deployment/SaltString.sol";
import {Config_MinterMarket, Market, MinterMarketConfigLib} from "@harbor-script/config/ConfigBase.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {WellKnownAddress} from "@bao-script/deployment/FactoryDeployer.sol";
import {IHarborRoles} from "@bao/interfaces/IHarborRoles.sol";
import {LibString} from "@solady/utils/LibString.sol";

/// @notice Harbor-specific deployment base for scripts and tests.
/// @dev Inherit from this for all Harbor deployment contracts.
///      Provides owner()/treasury(), well-known address labels, Safe batch machinery,
///      and centralized role granting. Add `is Script` at the concrete script level
///      for forge broadcast context.
abstract contract HarborDeployer is HarborReporting {
    address private constant TREASURY_OWNER = 0x9bABfC1A1952a6ed2caC1922BFfE80c0506364a2;

    /// @notice Which of a market's two stability pools is meant.
    /// @dev The single discriminator for the pair. Each market has one pool taking wrapped collateral
    ///      and one taking the leveraged token; every place that differs between them keys off this.
    enum StabilityPoolType {
        Collateral,
        Leveraged
    }

    function treasury() public view virtual override returns (address) {
        return TREASURY_OWNER;
    }

    function owner() public view virtual override returns (address) {
        return TREASURY_OWNER;
    }

    /// @dev The salt prefix the wrapped price oracles were deployed under, when it is not this run's own. They are a
    ///      separate deployment (harbor-price-aggregators), so a run under a new prefix - a trial deploy beside the live
    ///      one - still wires its minters to the live oracles. Identity: set once, before any oracle is predicted.
    string private _oracleSaltPrefixValue;

    /// @notice The salt prefix the wrapped price oracles are predicted under: the one this run was given, or its own.
    function oracleSaltPrefix() public view returns (string memory) {
        return bytes(_oracleSaltPrefixValue).length == 0 ? saltPrefix() : _oracleSaltPrefixValue;
    }

    function _setOracleSaltPrefix(string memory prefix) internal {
        _oracleSaltPrefixValue = prefix;
    }

    function getWellKnownAddresses() public view virtual override returns (WellKnownAddress[] memory addrs) {
        addrs = new WellKnownAddress[](3);
        addrs[0] = WellKnownAddress({addr: TREASURY_OWNER, label: "harbor_multisig"});
        addrs[1] = WellKnownAddress({addr: baoFactory(), label: "baoFactory"});
        addrs[2] = WellKnownAddress({addr: 0xf1674FE69b2920b4de51E909cbf060dd78724CD8, label: "bao_auto"});
    }

    // ─── Salt keys and predicted addresses ─────────────────────────────────────

    // Every contract this deploy stack creates has exactly one key function and one address
    // function here. The key function is the ONLY place its salt sub-key string is written
    // down; the address function is the ONLY way to reach its CREATE3 address. Nothing else
    // in the repo — deploy scripts, the stack, or tests — spells a sub-key out or calls
    // `_predictAddress` with a hand-built key, so changing a key moves the deploy and every
    // test that observes it in the same edit.
    //
    // These are deliberately NOT `virtual`: the deploy CREATE3-deploys each contract *to* the
    // address its resolver returns, so an override would not relocate anything, it would only
    // break the lookup. To substitute a mock, `vm.etch` it at the resolved address.
    //
    // They are `public` rather than `internal` because tests observe them from composed
    // harnesses, not only from inheritors.
    //
    // The address functions are not `view`: `_predictAddress` labels the address for readable
    // traces. The `(peg, collateral)` key functions are `pure`; the config forms are `view`
    // because they read the market config.
    //
    // Every per-market getter comes in two forms: a `Market` primitive, and a `Config_MinterMarket`
    // overload delegating to it. Both populations are real — deploy code and config-driven tests
    // hold a config, while fork verifications against live markets and hand-written Safe batches
    // have only the names (there is no config for a market this repo did not configure). Naming
    // the identity rather than encoding it as an arity difference is also what lets the price
    // oracle share the shape: its key is REVERSED (collateral::peg::wrappedPriceAggregator), so it
    // cannot be derived from a composed market key without splitting the string, which configs
    // exist to avoid.

    /// @notice The salt key of a peg's pegged token.
    /// @param peg The peg name (e.g. "ETH").
    /// @dev The one getter here that takes a peg rather than a Market: a single pegged token is shared by
    ///      every market on that peg, so it genuinely does not depend on the collateral. A caller holding a
    ///      Market passes `market.peg`.
    function peggedTokenKey(string memory peg) public pure returns (string memory) {
        return SaltString.key(peg, "pegged");
    }

    function peggedTokenKey(Config_MinterMarket config) public view returns (string memory) {
        return peggedTokenKey(MinterMarketConfigLib.peg(config));
    }

    /// @notice The predicted address of a peg's pegged token.
    function peggedTokenAddress(string memory peg) public returns (address) {
        return _predictAddress(peggedTokenKey(peg));
    }

    function peggedTokenAddress(Config_MinterMarket config) public returns (address) {
        return peggedTokenAddress(MinterMarketConfigLib.peg(config));
    }

    /// @notice The salt key of a market's leveraged token.
    function leveragedTokenKey(Market memory market) public pure returns (string memory) {
        return SaltString.key(_marketKey(market), "leveraged");
    }

    function leveragedTokenKey(Config_MinterMarket config) public view returns (string memory) {
        return leveragedTokenKey(MinterMarketConfigLib.market(config));
    }

    /// @notice The predicted address of a market's leveraged token.
    function leveragedTokenAddress(Market memory market) public returns (address) {
        return _predictAddress(leveragedTokenKey(market));
    }

    function leveragedTokenAddress(Config_MinterMarket config) public returns (address) {
        return leveragedTokenAddress(MinterMarketConfigLib.market(config));
    }

    /// @notice The salt key of a market's minter.
    function minterKey(Market memory market) public pure returns (string memory) {
        return SaltString.key(_marketKey(market), "minter");
    }

    function minterKey(Config_MinterMarket config) public view returns (string memory) {
        return minterKey(MinterMarketConfigLib.market(config));
    }

    /// @notice The predicted address of a market's minter.
    function minterAddress(Market memory market) public returns (address) {
        return _predictAddress(minterKey(market));
    }

    function minterAddress(Config_MinterMarket config) public returns (address) {
        return minterAddress(MinterMarketConfigLib.market(config));
    }

    /// @notice The salt key of a market's reserve pool.
    function reservePoolKey(Market memory market) public pure returns (string memory) {
        return SaltString.key(_marketKey(market), "reservePool");
    }

    function reservePoolKey(Config_MinterMarket config) public view returns (string memory) {
        return reservePoolKey(MinterMarketConfigLib.market(config));
    }

    /// @notice The predicted address of a market's reserve pool.
    function reservePoolAddress(Market memory market) public returns (address) {
        return _predictAddress(reservePoolKey(market));
    }

    function reservePoolAddress(Config_MinterMarket config) public returns (address) {
        return reservePoolAddress(MinterMarketConfigLib.market(config));
    }

    /// @notice The salt key of one of a market's two stability pools.
    function stabilityPoolKey(Market memory market, StabilityPoolType poolType) public pure returns (string memory) {
        return
            SaltString.key(
                _marketKey(market),
                poolType == StabilityPoolType.Collateral ? "stabilityPoolCollateral" : "stabilityPoolLeveraged"
            );
    }

    function stabilityPoolKey(
        Config_MinterMarket config,
        StabilityPoolType poolType
    ) public view returns (string memory) {
        return stabilityPoolKey(MinterMarketConfigLib.market(config), poolType);
    }

    /// @notice The predicted address of one of a market's two stability pools.
    function stabilityPoolAddress(Market memory market, StabilityPoolType poolType) public returns (address) {
        return _predictAddress(stabilityPoolKey(market, poolType));
    }

    function stabilityPoolAddress(Config_MinterMarket config, StabilityPoolType poolType) public returns (address) {
        return stabilityPoolAddress(MinterMarketConfigLib.market(config), poolType);
    }

    /// @notice The salt key of a market's stability pool manager.
    function stabilityPoolManagerKey(Market memory market) public pure returns (string memory) {
        return SaltString.key(_marketKey(market), "stabilityPoolManager");
    }

    function stabilityPoolManagerKey(Config_MinterMarket config) public view returns (string memory) {
        return stabilityPoolManagerKey(MinterMarketConfigLib.market(config));
    }

    /// @notice The predicted address of a market's stability pool manager.
    function stabilityPoolManagerAddress(Market memory market) public returns (address) {
        return _predictAddress(stabilityPoolManagerKey(market));
    }

    function stabilityPoolManagerAddress(Config_MinterMarket config) public returns (address) {
        return stabilityPoolManagerAddress(MinterMarketConfigLib.market(config));
    }

    /// @notice The salt key of a market's genesis contract.
    function genesisKey(Market memory market) public pure returns (string memory) {
        return SaltString.key(_marketKey(market), "genesis");
    }

    function genesisKey(Config_MinterMarket config) public view returns (string memory) {
        return genesisKey(MinterMarketConfigLib.market(config));
    }

    /// @notice The predicted address of a market's genesis contract.
    function genesisAddress(Market memory market) public returns (address) {
        return _predictAddress(genesisKey(market));
    }

    function genesisAddress(Config_MinterMarket config) public returns (address) {
        return genesisAddress(MinterMarketConfigLib.market(config));
    }

    /// @notice The salt key of a market's wrapped price oracle.
    /// @dev Reversed relative to every other key here — collateral first — matching the naming used by
    ///      harbor-price-aggregators, which deploys this contract. Composed here rather than read off the
    ///      config so that callers without a config resolve the same address.
    function wrappedPriceOracleKey(Market memory market) public pure returns (string memory) {
        return SaltString.key(market.collateral, market.peg, "wrappedPriceAggregator");
    }

    function wrappedPriceOracleKey(Config_MinterMarket config) public view returns (string memory) {
        return wrappedPriceOracleKey(MinterMarketConfigLib.market(config));
    }

    /// @notice The predicted address of a market's wrapped price oracle, under `oracleSaltPrefix()`.
    /// @dev A separate deployment (harbor-price-aggregators), referenced by the deploy while the address is
    ///      still codeless — exactly as production does. To substitute a mock, `vm.etch` it here AFTER the
    ///      deploy has run; do not override this function, or the deploy stops exercising that path.
    function wrappedPriceOracleAddress(Market memory market) public returns (address) {
        string memory prefix = oracleSaltPrefix();
        if (bytes(prefix).length == 0) {
            revert SaltPrefixNotSet();
        }
        return _predictAddressFromFullSalt(SaltString.key(prefix, wrappedPriceOracleKey(market)));
    }

    function wrappedPriceOracleAddress(Config_MinterMarket config) public returns (address) {
        return wrappedPriceOracleAddress(MinterMarketConfigLib.market(config));
    }

    /// @notice Every address of `config`'s market: each contract the deploy puts at a predicted address, the wrapped
    ///         collateral the config names, and the oracle. Resolved here, once, so every contract of the market is
    ///         built from the same addresses; it reads nothing on chain, so it answers whatever the market's state - the
    ///         deploy resolves a market's addresses here before any of its contracts exists.
    function marketAddresses(Config_MinterMarket config) public returns (MarketAddresses memory addresses) {
        addresses.minter = minterAddress(config);
        addresses.collateralPool = stabilityPoolAddress(config, StabilityPoolType.Collateral);
        addresses.leveragedPool = stabilityPoolAddress(config, StabilityPoolType.Leveraged);
        addresses.manager = stabilityPoolManagerAddress(config);
        addresses.pegged = peggedTokenAddress(config);
        addresses.leveraged = leveragedTokenAddress(config);
        addresses.wrappedCollateral = IHarborConfig(address(config)).wrappedCollateralToken();
        addresses.oracle = wrappedPriceOracleAddress(config);
    }

    /// @dev The "peg::collateral" market key every per-market key above is built on. Private: callers name a
    ///      contract, not a market — the composed market key is an implementation detail of these getters.
    function _marketKey(Market memory market) private pure returns (string memory) {
        return SaltString.key(market.peg, market.collateral);
    }

    // ─── Settings ──────────────────────────────────────────────────────────────

    // Harbor's share of the deploy's running commentary lives in `HarborReporting`, inherited above,
    // in its own file so that its permanently-uncovered message bodies do not mask the coverage of the
    // deployment code in this one.

    /// @notice How a contract's settings are written. `Now`: by calling the contract, as a deploy writes the settings
    ///         of the contracts it stands up while it owns them. `Queued`: by queuing the same calls for the multisig,
    ///         as an upgrade writes the settings of live contracts it does not own.
    enum Write {
        Now,
        Queued
    }

    /// @dev Write a setting of the contract keyed `key`, as `mode` says: the call `data`, which `description` says what
    ///      it does. A revert of a call made now is passed on unchanged.
    function _write(Write mode, string memory key, bytes memory data, string memory description) internal {
        if (mode == Write.Now) {
            _reportSetting(key, description);
            Address.functionCall(_predictAddress(key), data);
        } else {
            queue(key, data, description);
        }
    }

    /// @dev Grant, on the contract keyed `key`, `grantee` - named `granteeLabel` - the `roles` that `roleDescription`
    ///      names, as `mode` says.
    function _writeRoleGrant(
        Write mode,
        string memory key,
        address grantee,
        string memory granteeLabel,
        uint256 roles,
        string memory roleDescription
    ) internal {
        _write(
            mode,
            key,
            abi.encodeCall(IHarborRoles.grantRoles, (grantee, roles)),
            string.concat("grant the ", granteeLabel, " ", roleDescription)
        );
    }

    // ─── Batch descriptions ────────────────────────────────────────────────────

    /// @dev An 18-decimal amount as "<whole>.<18 digits>", for a batch's descriptions and reports.
    function _scaled(uint256 amount) internal pure returns (string memory) {
        string memory fraction = LibString.toString(amount % 1 ether);
        bytes memory zeros = new bytes(18 - bytes(fraction).length);
        for (uint256 i = 0; i < zeros.length; ++i) {
            zeros[i] = "0";
        }
        return string.concat(LibString.toString(amount / 1 ether), ".", string(zeros), fraction);
    }
}
