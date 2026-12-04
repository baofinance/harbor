// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {
    RestoreMarketsBatchChecks,
    RestoreMarketsDeployChecks
} from "@harbor-script/verify/mcap-restore/RestoreMarketsChecks.sol";

/// @title RestoreMarkets_MCAP_mainnet_Deploy
/// @notice MCAP's restore saved, read on the node as the deploy left it: `verify-script RestoreMarkets_MCAP_mainnet`
///         (../README.md).
contract RestoreMarkets_MCAP_mainnet_Deploy is RestoreMarketsDeployChecks {
    function _anchor() internal pure override returns (string memory) {
        return "MCAP";
    }
}

/// @title RestoreMarkets_MCAP_mainnet_Batch
/// @notice MCAP's restore executed, read at its block on the node: `verify-batch <batch file>` (../README.md).
contract RestoreMarkets_MCAP_mainnet_Batch is RestoreMarketsBatchChecks {
    function _anchor() internal pure override returns (string memory) {
        return "MCAP";
    }
}
