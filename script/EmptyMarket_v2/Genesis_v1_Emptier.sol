// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {HarborFixedOwnable} from "@bao/HarborFixedOwnable.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {Genesis_v1} from "@harbor/minter/Genesis_v1.sol";

import {IGenesis_v1_Emptier} from "@harbor-script/EmptyMarket_v2/IGenesis_v1_Emptier.sol";

/// @title Genesis_v1_Emptier
/// @notice One-shot throwaway implementation that empties an ended Genesis_v1 for a second genesis, run atomically as a
///         TEMPORARY proxy implementation. `emptyAndPause`, in one transaction:
///           1. sends all the genesis holds of its pegged and leveraged tokens to their receivers - the minters that
///              burn them - and of its wrapped collateral to the owner;
///           2. deletes each listed depositor's shares, the totals recorded at the genesis's end and its ended flag:
///              the records a genesis has before its first deposit, which its later versions read as their own;
///           3. upgrades the proxy to the pauser.
///         The tokens are read from the Genesis_v1 implementation the genesis ran, so the caller does not name them.
/// @dev Owner-gated and single-shot by construction: it upgrades away from itself in the same transaction, so
///      `emptyAndPause` can never run twice. Storage safety: it reaches the genesis's namespace through Genesis_v1's
///      own struct type at the namespace's ERC-7201 slot, which storage-successor verifies against its canonical hash;
///      the bao-upgrades-from below makes storage-successor compare that struct against Genesis_v1's same namespace.
///      OZ sees only @custom:oz-upgrades and validates it in isolation.
/// @custom:oz-upgrades
/// @custom:bao-upgrades-from src/minter/Genesis_v1.sol:Genesis_v1
// solhint-disable-next-line contract-name-capwords
contract Genesis_v1_Emptier is Initializable, UUPSUpgradeable, HarborFixedOwnable, IGenesis_v1_Emptier {
    using SafeERC20 for IERC20;

    /// @dev The genesis's ERC-7201 slot, reached through the canonical `GenesisStorage` type below, so only the slot is
    ///      copied and the layout cannot drift.
    bytes32 private constant _GENESIS_STORAGE = 0x0664bd1ecb0513904298180c56323018f000c9153e463401931cf3813b7eb300;

    /// @param owner_ The account authorised to run the emptying - the same account that owns the proxy (the Harbor
    ///        multisig in production).
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor(address owner_) HarborFixedOwnable(address(0), owner_, 0) {
        _disableInitializers();
    }

    /// @inheritdoc IGenesis_v1_Emptier
    function emptyAndPause(
        address genesisV1,
        address[] calldata depositors,
        address peggedReceiver,
        address leveragedReceiver,
        address pauser
    ) external onlyOwner {
        uint256 pegged = _sendAll(IGenesis(genesisV1).PEGGED_TOKEN(), peggedReceiver);
        uint256 leveraged = _sendAll(IGenesis(genesisV1).LEVERAGED_TOKEN(), leveragedReceiver);
        _sendAll(IGenesis(genesisV1).WRAPPED_COLLATERAL_TOKEN(), owner());

        Genesis_v1.GenesisStorage storage $ = _genesisStorage();
        for (uint256 d = 0; d < depositors.length; ++d) {
            delete $.shares[depositors[d]];
        }
        $.totalSharesAtGenesisEnd = 0;
        $.totalPeggedAtGenesisEnd = 0;
        $.totalLeveragedAtGenesisEnd = 0;
        $.genesisEnded = false;
        emit GenesisEmptied(pegged, leveraged, depositors.length);

        upgradeToAndCall(pauser, "");
    }

    /// @inheritdoc UUPSUpgradeable
    function _authorizeUpgrade(address) internal override onlyOwner {} // solhint-disable-line no-empty-blocks

    /// @dev Send all the genesis holds of `token` to `receiver`, and return how much.
    function _sendAll(address token, address receiver) private returns (uint256 amount) {
        amount = IERC20(token).balanceOf(address(this));
        IERC20(token).safeTransfer(receiver, amount);
    }

    /// @dev The genesis's namespaced storage, referenced through its canonical struct type at its fixed slot.
    function _genesisStorage() private pure returns (Genesis_v1.GenesisStorage storage $) {
        // solhint-disable-next-line no-inline-assembly
        assembly {
            $.slot := _GENESIS_STORAGE
        }
    }
}
