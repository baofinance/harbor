// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IMintable} from "@bao/interfaces/IMintable.sol";

/// @notice A Minter as a pegged token's upgrade reads it: a market that mints the pegged token and reports, as
///         `Minter_v3` does, how many it has minted.
/// @dev Its count moves with each of its mints, as `Minter_v3`'s does.
contract MockMinter_v3 {
    address public immutable PEGGED_TOKEN;

    uint256 public peggedTokenBalance;

    constructor(address peggedToken_) {
        PEGGED_TOKEN = peggedToken_;
    }

    /// @notice Mint `amount` pegged tokens to `to`, as this market.
    function mintPegged(address to, uint256 amount) external {
        peggedTokenBalance += amount;
        IMintable(PEGGED_TOKEN).mint(to, amount);
    }
}
