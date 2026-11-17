// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Minter_v3} from "@harbor/minter/Minter_v3.sol";
import {StabilityPoolManager_v2} from "@harbor/minter/StabilityPoolManager_v2.sol";
import {StabilityPoolManager_v3} from "@harbor/minter/StabilityPoolManager_v3.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

/// @notice A rule under test, as ONE object: what goes behind the minter, which manager the market gets, and the
///         label the run's files carry.
///
/// A rule can have two halves. `MinterLeverageCap` reverts a sale of leverage below its floor, and only a manager
/// that knows so routes a rebalance around the floor instead of reverting with the sale; a run that installed the
/// minter and forgot the manager would measure a rule nobody proposed - which happened, once, before this
/// existed. Holding both halves in one object makes that impossible to do by accident.
///
/// It is an OBJECT rather than a mixin for a reason found the hard way: a mixin beside a market defines the same
/// functions the market's base does, and Solidity then demands an override in every run purely to say which -
/// the diamond, with the meaningless overrides that come with it. An object has one definer. A run names its
/// rule in one line, in its constructor. And every rule has an external surface, so a layer outside Solidity
/// can compose the same runs from the same pieces.
abstract contract MarketRule {
    /// @notice The suffix the run's files carry, after the market's own. Empty for the tree.
    function label() public view virtual returns (string memory);

    /// @notice The minter implementation to put behind the market's minter proxy, built FROM the market's addresses -
    ///         they are handed over, so a rule cannot re-point a market at other tokens. Zero leaves the market on the
    ///         minter it has.
    function buildMinter(MarketAddresses memory addresses) public virtual returns (address);

    /// @notice The manager implementation for the market, built from the market's addresses - the same
    ///         handing-over, for the same reason. This tree's manager unless the rule sizes a rebalance differently.
    function buildManager(MarketAddresses memory addresses) public virtual returns (address) {
        return
            address(
                new StabilityPoolManager_v3(
                    addresses.minter,
                    addresses.wrappedCollateral,
                    addresses.pegged,
                    addresses.leveraged,
                    addresses.collateralPool,
                    addresses.leveragedPool
                )
            );
    }
}

/// @notice The rule as it stands in this tree: the minter the market came with, this tree's manager, no label.
contract TreeRule is MarketRule {
    function label() public pure override returns (string memory) {
        return "";
    }

    function buildMinter(MarketAddresses memory) public pure override returns (address) {
        return address(0);
    }
}

/// @notice `Minter_v3` put behind a market's minter proxy, with `StabilityPoolManager_v2`: the pair the v2 to v3
///         upgrade installed. On the DEPLOYED market, forked before that upgrade, it is the upgrade measured on
///         production state: the label is what keys the deployed market's whole upgrade - minter, both pools and
///         manager together - so a run naming this rule measures the upgrade and nothing less. Files carry `_v3`. A
///         local market runs `TreeRule` alone.
contract V3Rule is MarketRule {
    function label() public pure override returns (string memory) {
        return "_v3";
    }

    function buildMinter(MarketAddresses memory addresses) public override returns (address) {
        return address(new Minter_v3(addresses.wrappedCollateral, addresses.pegged, addresses.leveraged));
    }

    /// @dev The manager the v2 to v3 upgrade installed. It reads the count from the minter, which the pegged token of
    ///      that market does not keep.
    function buildManager(MarketAddresses memory addresses) public override returns (address) {
        return
            address(
                new StabilityPoolManager_v2(
                    addresses.minter,
                    addresses.wrappedCollateral,
                    addresses.pegged,
                    addresses.leveraged,
                    addresses.collateralPool,
                    addresses.leveragedPool
                )
            );
    }
}
