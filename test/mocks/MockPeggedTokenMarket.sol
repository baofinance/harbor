// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IMintable} from "@bao/interfaces/IMintable.sol";
import {IBurnableFrom} from "@bao/interfaces/IBurnableFrom.sol";
import {MockERC20} from "@bao-test/mocks/MockERC20.sol";

import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IPeggedTokenMarket_v1} from "@harbor/interfaces/IPeggedTokenMarket_v1.sol";

/// @notice A market as its pegged token calls it, standing at a market's predicted minter address.
/// @dev Redeems as the Minter does, in the order it does: it prices the redemption, refuses one that pays less than
///      the minimum with the Minter's own error, burns the pegged tokens from its caller with `burnFrom`, and pays
///      its wrapped collateral to the receiver. One mode per behavior a test needs:
///      - `Pays`: `peggedIn × wrappedPerPegged / 1e18` of wrapped collateral;
///      - `PaysNothing`: burns the part and pays nothing, as a part worth less than a wei of collateral;
///      - `Reverts`: every priced call reverts, as one on a failed price source does;
///      - `BurnsLess`: burns a wei less than asked, which no Minter does, to test the token's check.
///      It mints through the pegged token with `mintPegged`, as a Minter's mint would. `vm.etch` copies code, not
///      storage, so each test sets the mode, the price and the payout with the setters.
contract MockPeggedTokenMarket is IPeggedTokenMarket_v1 {
    enum Mode {
        Pays,
        PaysNothing,
        Reverts,
        BurnsLess
    }

    /// @notice The mock's priced calls revert, as a market's do when its price source reverts.
    error MockPriceSourceFailed();

    address public immutable PEGGED_TOKEN;
    address public immutable WRAPPED_COLLATERAL_TOKEN;

    Mode public mode;
    uint256 public price;
    uint256 public wrappedPerPegged;

    constructor(address peggedToken_, address wrappedCollateralToken_) {
        PEGGED_TOKEN = peggedToken_;
        WRAPPED_COLLATERAL_TOKEN = wrappedCollateralToken_;
    }

    function setMode(Mode mode_) external {
        mode = mode_;
    }

    function setPrice(uint256 price_) external {
        price = price_;
    }

    function setWrappedPerPegged(uint256 wrappedPerPegged_) external {
        wrappedPerPegged = wrappedPerPegged_;
    }

    /// @notice Mint `amount` pegged tokens to `to`, as this market.
    function mintPegged(address to, uint256 amount) external {
        IMintable(PEGGED_TOKEN).mint(to, amount);
    }

    /// @inheritdoc IPeggedTokenMarket_v1
    function redeemPeggedToken(
        uint256 peggedIn,
        address receiver,
        uint256 minWrappedCollateralOut
    ) external returns (uint256 wrappedCollateralOut) {
        wrappedCollateralOut = _wrappedFor(peggedIn);
        if (wrappedCollateralOut < minWrappedCollateralOut) {
            revert IMinter_v3.ReturnInsufficientAmount(
                WRAPPED_COLLATERAL_TOKEN,
                wrappedCollateralOut,
                minWrappedCollateralOut
            );
        }
        IBurnableFrom(PEGGED_TOKEN).burnFrom(msg.sender, mode == Mode.BurnsLess ? peggedIn - 1 : peggedIn);
        MockERC20(WRAPPED_COLLATERAL_TOKEN).mint(receiver, wrappedCollateralOut);
    }

    /// @inheritdoc IPeggedTokenMarket_v1
    function redeemPeggedTokenDryRun(
        uint256 peggedIn
    )
        external
        view
        returns (
            int256 incentiveRatio,
            uint256 wrappedFee,
            uint256 wrappedSubsidy,
            uint256 peggedRedeemed,
            uint256 wrappedCollateralReturned,
            uint256 price_,
            uint256 rate
        )
    {
        wrappedCollateralReturned = _wrappedFor(peggedIn);
        peggedRedeemed = peggedIn;
        price_ = price;
        rate = 1 ether;
    }

    /// @inheritdoc IPeggedTokenMarket_v1
    function peggedTokenPrice() external view returns (uint256 nav) {
        if (mode == Mode.Reverts) {
            revert MockPriceSourceFailed();
        }
        nav = price;
    }

    function _wrappedFor(uint256 peggedIn) private view returns (uint256 wrapped) {
        if (mode == Mode.Reverts) {
            revert MockPriceSourceFailed();
        }
        wrapped = mode == Mode.PaysNothing ? 0 : (peggedIn * wrappedPerPegged) / 1 ether;
    }
}
