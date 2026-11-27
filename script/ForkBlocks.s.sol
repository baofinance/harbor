// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {ForkBlockListing} from "@bao-script/ForkBlockListing.sol";

import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";

/// @title HarborForkBlockListing
/// @notice harbor's fork-block registry, printed for `run anvil`: `forge script script/ForkBlocks.s.sol`.
contract HarborForkBlockListing is ForkBlockListing, HarborForkBlocks {}
