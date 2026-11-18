// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IMinter} from "@harbor/interfaces/IMinter.sol";

/// @notice Base for all volatility configs — the rebalance threshold and the Minter incentive config.
abstract contract ConfigPriceVolatilityBase {
    function rebalanceThreshold() public pure virtual returns (uint256);
    function minterConfig() public view virtual returns (IMinter.Config memory);

    /// @dev `config_` with redeeming pegged free below the peg: the redeem pegged schedule's first band, which ends at
    ///      the peg, neither charges nor subsidizes. `Minter_v4` refuses a subsidy there.
    function _withPeggedRedemptionFreeBelowThePeg(
        IMinter.Config memory config_
    ) internal pure returns (IMinter.Config memory) {
        config_.redeemPeggedIncentiveConfig.incentiveRatios[0] = 0;
        return config_;
    }
}
