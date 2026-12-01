// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {EmptyMarketsOpenOnV4Checks} from "@harbor-script/verify/upgrade-to-v4/EmptyMarketsOpenOnV4Checks.sol";

/// @title EmptyMarketsOpenOnV4GoldTest
/// @notice GOLD's markets, emptied then upgraded to release 1.4, checked open and working on a fork of mainnet at
///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`.
contract EmptyMarketsOpenOnV4GoldTest is EmptyMarketsOpenOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "GOLD";
    }
}

/// @title EmptyMarketsOpenOnV4SilverTest
/// @notice SILVER's markets, emptied then upgraded to release 1.4, checked open and working on a fork of mainnet at
///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`.
contract EmptyMarketsOpenOnV4SilverTest is EmptyMarketsOpenOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "SILVER";
    }
}

/// @title EmptyMarketsOpenOnV4McapTest
/// @notice MCAP's markets, upgraded to release 1.4, checked open and working on a fork of mainnet at
///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`.
contract EmptyMarketsOpenOnV4McapTest is EmptyMarketsOpenOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "MCAP";
    }
}

/// @title EmptyMarketsOpenOnV4UsdTest
/// @notice USD's markets, upgraded to release 1.4, checked open and working on a fork of mainnet at
///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`.
contract EmptyMarketsOpenOnV4UsdTest is EmptyMarketsOpenOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "USD";
    }
}
