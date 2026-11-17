// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {IToken} from "@bao/interfaces/IToken.sol";
import {IWrappedPriceOracle} from "@bao/interfaces/IWrappedPriceOracle.sol";

import {IMinter_v4} from "@harbor/interfaces/IMinter_v4.sol";
import {MinterValuationLib} from "@harbor/minter/library/MinterValuationLib.sol";

/// @title The Minter's changes to its record of the backing that no trade makes
/// @notice A donation, which credits the record with the collateral it brings, and the recognition of an impairment,
///         which writes the record down to what is held.
/// @dev An external library, reached by `DELEGATECALL`, so it runs as the Minter: `address(this)` is the Minter and
///      `msg.sender` the Minter's caller. It cannot read the Minter's immutables or its storage struct, so it takes the
///      record and the addresses it needs, and returns the new record for the Minter to write. Each function is
///      called once in a transaction.
// solhint-disable-next-line contract-name-capwords
library MinterBacking_v1 {
    using SafeERC20 for IERC20;

    /// @notice Take `wrappedAmount` of wrapped collateral from the caller and credit the record with its value at the
    ///         min rate, rounded down.
    /// @param wrappedCollateralToken The Minter's wrapped collateral token.
    /// @param priceOracle The Minter's price oracle.
    /// @param wrappedAmount The wrapped collateral donated.
    /// @param backing The record of the backing before the donation.
    /// @return backingAfter The record of the backing after it.
    function donate(
        address wrappedCollateralToken,
        address priceOracle,
        uint256 wrappedAmount,
        uint256 backing
    ) external returns (uint256 backingAfter) {
        if (wrappedAmount == 0) {
            revert IToken.ZeroInputBalance(wrappedCollateralToken);
        }
        // The collateral is valued at the min rate for the same reason the record is: the conservative edge
        // never credits more backing than the donation stands up.
        // slither-disable-next-line unused-return only the min rate values a donation
        (, , uint256 rate, ) = IWrappedPriceOracle(priceOracle).latestAnswer();
        uint256 collateralAdded = MinterValuationLib.wrappedAsCollateral(wrappedAmount, rate);
        // A donation worth no collateral at that rate - the rate at zero, or an amount below a wei of collateral -
        // would be taken and add nothing to the backing, so it is refused before any token moves.
        // slither-disable-next-line incorrect-equality
        if (collateralAdded == 0) {
            revert IMinter_v4.DonationAddsNoCollateral(wrappedAmount, rate);
        }

        IERC20(wrappedCollateralToken).safeTransferFrom(msg.sender, address(this), wrappedAmount);

        backingAfter = backing + collateralAdded;
        emit IMinter_v4.DonateWrappedCollateral(msg.sender, wrappedAmount, collateralAdded, backingAfter);
    }

    /// @notice Write the record down to what the holding stands up at the min rate. Reverts `NothingToRecognise`
    ///         unless the record exceeds it.
    /// @param wrappedCollateralToken The Minter's wrapped collateral token.
    /// @param priceOracle The Minter's price oracle.
    /// @param backing The record of the backing before the recognition.
    /// @return held The record after it: the holding at the min rate.
    function recogniseImpairment(
        address wrappedCollateralToken,
        address priceOracle,
        uint256 backing
    ) external returns (uint256 held) {
        // slither-disable-next-line unused-return the holding is measured at the min rate, as the halt measures it
        (, , uint256 minRate, ) = IWrappedPriceOracle(priceOracle).latestAnswer();
        held = MinterValuationLib.heldAsCollateral(wrappedCollateralToken, minRate);
        if (held >= backing) {
            revert IMinter_v4.NothingToRecognise(backing);
        }
        emit IMinter_v4.RecogniseImpairment(backing, held);
    }
}
