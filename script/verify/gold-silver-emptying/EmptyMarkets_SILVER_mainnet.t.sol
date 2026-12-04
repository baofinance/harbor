// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {
    AnchorEmptyingBatchChecks,
    AnchorEmptyingDeployChecks
} from "@harbor-script/verify/gold-silver-emptying/EmptyingChecks.sol";

/// @title EmptyMarkets_SILVER_mainnet_Deploy
/// @notice SILVER's emptying deployed, read on the node as the deploy left it: `verify-script
///         EmptyMarkets_SILVER_mainnet` (README.md).
contract EmptyMarkets_SILVER_mainnet_Deploy is AnchorEmptyingDeployChecks {
    function _anchor() internal pure override returns (string memory) {
        return "SILVER";
    }
}

/// @title EmptyMarkets_SILVER_mainnet_Batch
/// @notice SILVER's batch executed, read at its block on the node: `verify-batch <batch file>` (README.md). It pays
///         the genesis depositor and the two floor holders on SILVER::stETH's minter, and takes nothing.
contract EmptyMarkets_SILVER_mainnet_Batch is AnchorEmptyingBatchChecks {
    function _anchor() internal pure override returns (string memory) {
        return "SILVER";
    }
}
