// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {LiveMarketsCarryOnV4Checks} from "@harbor-script/verify/upgrade-to-v4/LiveMarketsCarryOnV4Checks.sol";

/// @title LiveMarketsCarryOnV4BtcTest
/// @notice BTC's markets, live on release 1.3, upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         their holders, settings, redemptions, withdrawals and harvests carry on.
contract LiveMarketsCarryOnV4BtcTest is LiveMarketsCarryOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "BTC";
    }
}

/// @title LiveMarketsCarryOnV4EthTest
/// @notice ETH's market, live on release 1.3, upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         its holders, settings, redemptions, withdrawals and harvests carry on.
contract LiveMarketsCarryOnV4EthTest is LiveMarketsCarryOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "ETH";
    }
}

/// @title LiveMarketsCarryOnV4EurTest
/// @notice EUR's markets, live on release 1.3, upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         their holders, settings, redemptions, withdrawals and harvests carry on.
contract LiveMarketsCarryOnV4EurTest is LiveMarketsCarryOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "EUR";
    }
}
