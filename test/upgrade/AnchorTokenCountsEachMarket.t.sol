// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {
    AnchorTokenCountsEachMarketChecks
} from "@harbor-script/verify/upgrade-to-v4/AnchorTokenCountsEachMarketChecks.sol";

/// @title AnchorTokenCountsEachMarketBtcTest
/// @notice BTC's markets, live on release 1.3, upgraded to release 1.4 on a fork of mainnet at
///         `BEFORE_RELEASE_1_4`: its token counts each market by its minter.
contract AnchorTokenCountsEachMarketBtcTest is AnchorTokenCountsEachMarketChecks {
    function _peg() internal pure override returns (string memory) {
        return "BTC";
    }
}

/// @title AnchorTokenCountsEachMarketEthTest
/// @notice ETH's market, live on release 1.3, upgraded to release 1.4 on a fork of mainnet at
///         `BEFORE_RELEASE_1_4`: its token counts the market by its minter.
contract AnchorTokenCountsEachMarketEthTest is AnchorTokenCountsEachMarketChecks {
    function _peg() internal pure override returns (string memory) {
        return "ETH";
    }
}

/// @title AnchorTokenCountsEachMarketEurTest
/// @notice EUR's markets, live on release 1.3, upgraded to release 1.4 on a fork of mainnet at
///         `BEFORE_RELEASE_1_4`: its token counts each market by its minter.
contract AnchorTokenCountsEachMarketEurTest is AnchorTokenCountsEachMarketChecks {
    function _peg() internal pure override returns (string memory) {
        return "EUR";
    }
}

/// @title AnchorTokenCountsEachMarketGoldTest
/// @notice GOLD's markets, emptied then upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         its token counts each market by its minter.
contract AnchorTokenCountsEachMarketGoldTest is AnchorTokenCountsEachMarketChecks {
    function _peg() internal pure override returns (string memory) {
        return "GOLD";
    }
}

/// @title AnchorTokenCountsEachMarketSilverTest
/// @notice SILVER's markets, emptied then upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         its token counts each market by its minter.
contract AnchorTokenCountsEachMarketSilverTest is AnchorTokenCountsEachMarketChecks {
    function _peg() internal pure override returns (string memory) {
        return "SILVER";
    }
}

/// @title AnchorTokenCountsEachMarketMcapTest
/// @notice MCAP's markets, restored then upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         its token counts each market by its minter.
contract AnchorTokenCountsEachMarketMcapTest is AnchorTokenCountsEachMarketChecks {
    function _peg() internal pure override returns (string memory) {
        return "MCAP";
    }
}

/// @title AnchorTokenCountsEachMarketUsdTest
/// @notice USD's markets, never opened, upgraded to release 1.4 on a fork of mainnet at `BEFORE_RELEASE_1_4`:
///         its token counts each market by its minter.
contract AnchorTokenCountsEachMarketUsdTest is AnchorTokenCountsEachMarketChecks {
    function _peg() internal pure override returns (string memory) {
        return "USD";
    }
}
