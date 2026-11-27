// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {EmptyMarketsOpenOnV4Checks} from "@harbor-test/harness/EmptyMarketsOpenOnV4Checks.sol";

/// @title EmptyMarketsOpenOnV4GoldTest
/// @notice GOLD's markets, emptied then upgraded to release 1.4, checked open and working on a fork of mainnet at
///         `BEFORE_THE_EMPTYING`.
contract EmptyMarketsOpenOnV4GoldTest is EmptyMarketsOpenOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "GOLD";
    }
}

/// @title EmptyMarketsOpenOnV4SilverTest
/// @notice SILVER's markets, emptied then upgraded to release 1.4, checked open and working on a fork of mainnet at
///         `BEFORE_THE_EMPTYING`.
contract EmptyMarketsOpenOnV4SilverTest is EmptyMarketsOpenOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "SILVER";
    }
}

/// @title EmptyMarketsOpenOnV4McapTest
/// @notice MCAP's markets, upgraded to release 1.4, checked open and working on a fork of mainnet at
///         `BEFORE_THE_EMPTYING`.
contract EmptyMarketsOpenOnV4McapTest is EmptyMarketsOpenOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "MCAP";
    }
}

/// @title EmptyMarketsOpenOnV4UsdTest
/// @notice USD's markets, upgraded to release 1.4, checked open and working on a fork of mainnet at
///         `BEFORE_THE_EMPTYING`.
contract EmptyMarketsOpenOnV4UsdTest is EmptyMarketsOpenOnV4Checks {
    function _peg() internal pure override returns (string memory) {
        return "USD";
    }
}
