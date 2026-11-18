// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

import {HarborFixedOwnable} from "@bao/HarborFixedOwnable.sol";
import {MintableBurnableERC20_v1} from "@bao/MintableBurnableERC20_v1.sol";

import {IMintableBurnableERC20_v1_Burner} from "@harbor-script/EmptyMarket_v2/IMintableBurnableERC20_v1_Burner.sol";

/// @title MintableBurnableERC20_v1_Burner
/// @notice One-shot throwaway implementation that burns a holder's MintableBurnableERC20_v1 tokens without the holder's
///         approval, run atomically as a TEMPORARY proxy implementation. `burnAndRestore`, in one transaction, burns the
///         amount from the holder - the balance and the supply fall by it, and the burn is announced as ERC-20's
///         transfer to the zero address - then upgrades the proxy back to the token's own implementation. It is how
///         the owner takes a market's leveraged token from a wallet that cannot be asked for it, against a refund
///         paid apart from it.
/// @dev Owner-gated and single-shot by construction: it upgrades away from itself in the same transaction, so
///      `burnAndRestore` can never run twice. Storage safety: it declares no storage of its own. It reaches the
///      token's balances and supply through the token's own `ERC20Storage` type, at the ERC-7201 slot the token keeps
///      them in. The bao-upgrades-from below makes storage-successor compare that struct against
///      MintableBurnableERC20_v1's same namespace. OpenZeppelin's check sees only the oz-upgrades annotation, and
///      validates the contract in isolation.
/// @custom:oz-upgrades
/// @custom:bao-upgrades-from lib/bao-base/src/MintableBurnableERC20_v1.sol:MintableBurnableERC20_v1
// solhint-disable-next-line contract-name-capwords
contract MintableBurnableERC20_v1_Burner is
    Initializable,
    UUPSUpgradeable,
    HarborFixedOwnable,
    IMintableBurnableERC20_v1_Burner
{
    /// @dev The token's ERC-20 ERC-7201 slot, reached through the canonical `ERC20Storage` type below, so only the slot
    ///      is copied and the layout cannot drift.
    bytes32 private constant _ERC20_STORAGE = 0x52c63247e1f47db19d5ce0460030c497f067ca4cebf71ba98eeadabe20bace00;

    /// @param owner_ The account authorised to burn - the same account that owns the token (the Harbor multisig in
    ///        production).
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor(address owner_) HarborFixedOwnable(address(0), owner_, 0) {
        _disableInitializers();
    }

    /// @inheritdoc IMintableBurnableERC20_v1_Burner
    function burnAndRestore(address holder, uint256 amount, address restoreTo) external onlyOwner {
        MintableBurnableERC20_v1.ERC20Storage storage $ = _erc20Storage();
        uint256 balance = $._balances[holder];
        if (balance < amount) {
            revert IERC20Errors.ERC20InsufficientBalance(holder, balance, amount);
        }
        $._balances[holder] = balance - amount;
        $._totalSupply -= amount;
        emit IERC20.Transfer(holder, address(0), amount);
        emit BurnedWithoutTheHoldersApproval(holder, amount);

        upgradeToAndCall(restoreTo, "");
    }

    /// @inheritdoc UUPSUpgradeable
    function _authorizeUpgrade(address) internal override onlyOwner {} // solhint-disable-line no-empty-blocks

    /// @dev The token's ERC-20 namespaced storage, referenced through its canonical struct type at its fixed slot.
    function _erc20Storage() private pure returns (MintableBurnableERC20_v1.ERC20Storage storage $) {
        // solhint-disable-next-line no-inline-assembly
        assembly {
            $.slot := _ERC20_STORAGE
        }
    }
}
