// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {
    LiveAnchorUpgradeToV4BatchChecks,
    LiveAnchorUpgradeToV4DeployChecks
} from "@harbor-script/verify/upgrade-to-v4/UpgradeToV4Checks.sol";

/// @title UpgradeMarketsToV4_EUR_mainnet_Deploy
/// @notice EUR's 1.4 upgrade deployed, read on the node as the deploy left it: `verify-script
///         UpgradeMarketsToV4_EUR_mainnet` (README.md).
contract UpgradeMarketsToV4_EUR_mainnet_Deploy is LiveAnchorUpgradeToV4DeployChecks {
    function _peg() internal pure override returns (string memory) {
        return "EUR";
    }

    function _referenceBlock() internal pure override returns (uint256) {
        return BEFORE_RELEASE_1_4;
    }
}

/// @title UpgradeMarketsToV4_EUR_mainnet_Batch
/// @notice EUR's 1.4 batch executed, read on the node just before and just after its execution: `verify-batch <batch
///         file>` (README.md).
contract UpgradeMarketsToV4_EUR_mainnet_Batch is LiveAnchorUpgradeToV4BatchChecks {
    function _peg() internal pure override returns (string memory) {
        return "EUR";
    }

    function _referenceBlock() internal pure override returns (uint256) {
        return BEFORE_RELEASE_1_4;
    }
}
