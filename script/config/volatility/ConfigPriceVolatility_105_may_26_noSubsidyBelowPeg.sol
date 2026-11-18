// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {ConfigPriceVolatility_105_may_26} from "@harbor-script/config/volatility/ConfigPriceVolatility_105_may_26.sol";

/// @notice The schedule EUR::fxUSD runs once its anchor's `Minter_v4` upgrade batch has set it: the deployed schedule,
/// `ConfigPriceVolatility_105_may_26`, with redeeming pegged free below the peg.
/// @dev `Minter_v4` refuses a subsidy for redeeming pegged below the peg, which the deployed schedule pays. Until the
/// batch executes, the chain holds `ConfigPriceVolatility_105_may_26`.
contract ConfigPriceVolatility_105_may_26_noSubsidyBelowPeg is ConfigPriceVolatility_105_may_26 {
    function minterConfig() public view virtual override returns (IMinter.Config memory) {
        return _withPeggedRedemptionFreeBelowThePeg(super.minterConfig());
    }
}
