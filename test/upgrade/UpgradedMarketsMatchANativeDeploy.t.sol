// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UpgradedMarketsMatchANativeDeployChecks} from "@harbor-test/harness/UpgradedMarketsMatchANativeDeployChecks.sol";

/// @title UpgradedMarketsMatchANativeDeployGoldTest
/// @notice GOLD's markets, emptied then upgraded to release 1.4, compared with a native 1.4 deploy on a fork of mainnet
///         at `BEFORE_THE_EMPTYING`.
contract UpgradedMarketsMatchANativeDeployGoldTest is UpgradedMarketsMatchANativeDeployChecks {
    function _peg() internal pure override returns (string memory) {
        return "GOLD";
    }
}

/// @title UpgradedMarketsMatchANativeDeploySilverTest
/// @notice SILVER's markets, emptied then upgraded to release 1.4, compared with a native 1.4 deploy on a fork of
///         mainnet at `BEFORE_THE_EMPTYING`.
contract UpgradedMarketsMatchANativeDeploySilverTest is UpgradedMarketsMatchANativeDeployChecks {
    function _peg() internal pure override returns (string memory) {
        return "SILVER";
    }
}

/// @title UpgradedMarketsMatchANativeDeployMcapTest
/// @notice MCAP's markets, upgraded to release 1.4, compared with a native 1.4 deploy on a fork of mainnet at
///         `BEFORE_THE_EMPTYING`.
contract UpgradedMarketsMatchANativeDeployMcapTest is UpgradedMarketsMatchANativeDeployChecks {
    function _peg() internal pure override returns (string memory) {
        return "MCAP";
    }
}

/// @title UpgradedMarketsMatchANativeDeployUsdTest
/// @notice USD's markets, upgraded to release 1.4, compared with a native 1.4 deploy on a fork of mainnet at
///         `BEFORE_THE_EMPTYING`.
contract UpgradedMarketsMatchANativeDeployUsdTest is UpgradedMarketsMatchANativeDeployChecks {
    function _peg() internal pure override returns (string memory) {
        return "USD";
    }
}
