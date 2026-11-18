// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Test} from "forge-std/Test.sol";
import {UnsafeUpgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {IERC5313} from "@openzeppelin/contracts/interfaces/IERC5313.sol";

import {HarborPauser_v1} from "@bao/HarborPauser_v1.sol";
import {MintableBurnableERC20_v1} from "@bao/MintableBurnableERC20_v1.sol";
import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";
import {MockERC20} from "@bao-test/mocks/MockERC20.sol";

import {Minter_v2} from "@harbor/minter/Minter_v2.sol";
import {MockWrappedPriceOracle} from "@harbor-test/mocks/MockWrappedPriceOracle.sol";

/// @title TestMinter_v2SetUp
/// @notice A hand-built Minter_v2 market, the version the mainnet minters ran before their pause, for the suites that
///         start from one: real `MintableBurnableERC20_v1` tokens, which the minter mints and burns, a mock wrapped
///         collateral and a mock oracle at a price and rate of one. The test contract owns every contract, and the
///         pauser, which the suites pause the market's contracts with, is owned by the multisig it names.
abstract contract TestMinter_v2SetUp is Test {
    address internal pauser;
    address internal multisig;
    address internal wrappedCollateral;
    address internal pegged;
    address internal leveraged;
    /// @dev The Minter_v2 implementation the minter runs.
    address internal minterV2;
    address internal minter;

    function setUp() public virtual {
        pauser = address(new HarborPauser_v1());
        multisig = IERC5313(pauser).owner();

        wrappedCollateral = address(new MockERC20("Wrapped collateral", "WCOL", 18));
        pegged = _newToken("Pegged", "PEG");
        leveraged = _newToken("Leveraged", "LEV");

        minterV2 = address(new Minter_v2(wrappedCollateral, pegged, leveraged, "burnFrom(address,uint256)"));
        minter = UnsafeUpgrades.deployUUPSProxy(minterV2, abi.encodeCall(Minter_v2.initialize, (address(this))));
        address oracle = address(new MockWrappedPriceOracle());
        MockWrappedPriceOracle(oracle).setLatestAnswer(1 ether, 1 ether);
        Minter_v2(minter).updatePriceOracle(oracle);
        _grantMinterAndBurner(pegged, minter);
        _grantMinterAndBurner(leveraged, minter);
    }

    function _newToken(string memory name, string memory symbol) internal returns (address token) {
        token = UnsafeUpgrades.deployUUPSProxy(
            address(new MintableBurnableERC20_v1()),
            abi.encodeCall(MintableBurnableERC20_v1.initialize, (address(this), name, symbol))
        );
    }

    function _grantMinterAndBurner(address token, address account) internal {
        IBaoRoles(token).grantRoles(
            account,
            MintableBurnableERC20_v1(token).MINTER_ROLE() | MintableBurnableERC20_v1(token).BURNER_ROLE()
        );
    }
}
