// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {
    AnchorEmptyingBatchChecks,
    AnchorEmptyingDeployChecks
} from "@harbor-script/verify/gold-silver-emptying/EmptyingChecks.sol";

/// @title EmptyMarkets_GOLD_mainnet_Deploy
/// @notice GOLD's emptying deployed, read on the node as the deploy left it: `verify-script EmptyMarkets_GOLD_mainnet`
///         (README.md).
contract EmptyMarkets_GOLD_mainnet_Deploy is AnchorEmptyingDeployChecks {
    function _anchor() internal pure override returns (string memory) {
        return "GOLD";
    }
}

/// @title EmptyMarkets_GOLD_mainnet_Batch
/// @notice GOLD's batch executed, read at its block on the node: `verify-batch <batch file>` (README.md). It pays the
///         genesis depositor and the two floor holders on GOLD::stETH's minter, and takes the GOLD::fxUSD leveraged
///         token held in a wallet against a refund.
contract EmptyMarkets_GOLD_mainnet_Batch is AnchorEmptyingBatchChecks {
    function _anchor() internal pure override returns (string memory) {
        return "GOLD";
    }
}
