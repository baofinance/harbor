// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {
    EmptyAnchorUpgradeToV4BatchChecks,
    EmptyAnchorUpgradeToV4DeployChecks
} from "@harbor-script/verify/upgrade-to-v4/UpgradeToV4Checks.sol";

/// @title UpgradeMarketsToV4_MCAP_mainnet_Deploy
/// @notice MCAP's 1.4 upgrade deployed, read on the node as the deploy left it: `verify-script
///         UpgradeMarketsToV4_MCAP_mainnet` (README.md).
contract UpgradeMarketsToV4_MCAP_mainnet_Deploy is EmptyAnchorUpgradeToV4DeployChecks {
    function _peg() internal pure override returns (string memory) {
        return "MCAP";
    }

    function _referenceBlock() internal pure override returns (uint256) {
        return BEFORE_RELEASE_1_4;
    }
}

/// @title UpgradeMarketsToV4_MCAP_mainnet_Batch
/// @notice MCAP's 1.4 batch executed, read at its block on the node: `verify-batch <batch file>` (README.md).
contract UpgradeMarketsToV4_MCAP_mainnet_Batch is EmptyAnchorUpgradeToV4BatchChecks {
    function _peg() internal pure override returns (string memory) {
        return "MCAP";
    }

    function _referenceBlock() internal pure override returns (uint256) {
        return BEFORE_RELEASE_1_4;
    }
}
