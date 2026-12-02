// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {HarborFixedOwnable} from "@bao/HarborFixedOwnable.sol";
import {IBurnable} from "@bao/interfaces/IBurnable.sol";

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {Minter_v2} from "@harbor/minter/Minter_v2.sol";

import {IMinter_v2_Emptier} from "@harbor-script/EmptyMarket_v2/IMinter_v2_Emptier.sol";

/// @title Minter_v2_Emptier
/// @notice One-shot throwaway implementation that empties a paused Minter_v2 for a second genesis, run atomically as a
///         TEMPORARY proxy implementation between the pauser and the minter's own Minter_v2. `emptyAndRestore`, in one
///         transaction:
///           1. burns all the minter holds of its pegged and its leveraged token, and refuses unless each supply is then
///              zero, so no token of the market is left outstanding;
///           2. pays each payment in wrapped collateral, and the rest of the wrapped collateral to the owner;
///           3. sets the recorded pegged count and backing to zero, what an empty minter records;
///           4. upgrades the proxy back to the Minter_v2 implementation the minter ran.
///         The tokens are read from that implementation, so the caller does not name them. It reads no price: the
///         payments are fixed by the caller.
/// @dev Owner-gated and single-shot by construction: it upgrades away from itself in the same transaction, so
///      `emptyAndRestore` can never run twice. Storage safety: it reaches the minter's namespace through Minter_v2's own
///      struct type at the namespace's ERC-7201 slot, which storage-successor verifies against its canonical hash; the
///      bao-upgrades-from below makes storage-successor compare that struct against Minter_v2's same namespace. OZ sees
///      only @custom:oz-upgrades and validates it in isolation.
/// @custom:oz-upgrades
/// @custom:bao-upgrades-from src/minter/Minter_v2.sol:Minter_v2
// solhint-disable-next-line contract-name-capwords
contract Minter_v2_Emptier is Initializable, UUPSUpgradeable, HarborFixedOwnable, IMinter_v2_Emptier {
    using SafeERC20 for IERC20;

    /// @dev The minter's ERC-7201 slot, reached through the canonical `MinterStorage` type below, so only the slot is
    ///      copied and the layout cannot drift.
    bytes32 private constant _MINTER_STORAGE = 0x92e73fe9557052b4a0b810a38eb7ef595ff750f166ca39d63b3f4c74937fef00;

    /// @param owner_ The account authorised to run the emptying - the same account that owns the proxy (the Harbor
    ///        multisig in production).
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor(address owner_) HarborFixedOwnable(address(0), owner_, 0) {
        _disableInitializers();
    }

    /// @inheritdoc IMinter_v2_Emptier
    function emptyAndRestore(address minterV2, Payment[] calldata payments) external onlyOwner {
        _burnAllHeld(IMinter(minterV2).PEGGED_TOKEN());
        _burnAllHeld(IMinter(minterV2).LEVERAGED_TOKEN());

        IERC20 wrappedCollateral = IERC20(IMinter(minterV2).WRAPPED_COLLATERAL_TOKEN());
        for (uint256 i = 0; i < payments.length; ++i) {
            wrappedCollateral.safeTransfer(payments[i].receiver, payments[i].amount);
        }
        uint256 excess = wrappedCollateral.balanceOf(address(this));
        wrappedCollateral.safeTransfer(owner(), excess);

        Minter_v2.MinterStorage storage $ = _minterStorage();
        emit MinterEmptied($.peggedTokenBalance, $.underlyingCollateral, excess);
        $.peggedTokenBalance = 0;
        $.underlyingCollateral = 0;

        upgradeToAndCall(minterV2, "");
    }

    /// @inheritdoc UUPSUpgradeable
    function _authorizeUpgrade(address) internal override onlyOwner {} // solhint-disable-line no-empty-blocks

    /// @dev Burn all the minter holds of `token`, refusing unless its supply is then zero.
    function _burnAllHeld(address token) private {
        IBurnable(token).burn(IERC20(token).balanceOf(address(this)));
        uint256 supply = IERC20(token).totalSupply();
        if (supply != 0) {
            revert SupplyRemains(token, supply);
        }
    }

    /// @dev The minter's namespaced storage, referenced through its canonical struct type at its fixed slot.
    function _minterStorage() private pure returns (Minter_v2.MinterStorage storage $) {
        // solhint-disable-next-line no-inline-assembly
        assembly {
            $.slot := _MINTER_STORAGE
        }
    }
}
