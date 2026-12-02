// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Vm} from "forge-std/Vm.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {HolderCaptureLib} from "@harbor-script/holders/HolderCaptureLib.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {pauserNamed} from "@harbor-script/src/Pausers.sol";

/// @notice The restore of a paused anchor's markets that hold nothing - MCAP's - to the implementations they ran before
///         the pause, in two steps that the script and the tests both run: read each paused contract's implementation
///         before its pause (`readMarketsRestore`), then queue the upgrades back to them as one Safe batch
///         (`restoreMarkets`). The batch upgrades only: it writes no storage and moves no token.
/// @dev The minters and pools were paused at `ALL_MARKETS_PAUSED_FOR_V3_UPGRADE`, so each one's implementation is
///      read at the capture's block, the last before it; the managers were paused earlier, so each one's is read at
///      the block before their pause. The genesis contracts were never paused.
abstract contract RestorePausedMarkets is HarborDeployer {
    Vm private constant _vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    /// @notice A paused contract's restore: its key, and the implementation it ran before its pause.
    struct ContractRestore {
        string key;
        address implementation;
    }

    /// @notice The contract named `key` runs `implementation` at the head, not the pauser.
    error NotOnThePauser(string key, address implementation);

    /// @notice Read the restore of `markets`, on `network`: each minter's and pool's implementation at the capture's
    ///         block of `capture`, and each manager's at block `managersBefore`, the last before the managers' pause;
    ///         then, at the fork selected before, which is selected again, refuse unless each runs the pauser.
    /// @dev This deployer must be persistent across forks. A script is; a test that holds a deployer makes it so.
    function readMarketsRestore(
        Config_MinterMarket[] memory markets,
        string memory capture,
        uint256 managersBefore,
        string memory network
    ) internal returns (ContractRestore[] memory restores) {
        uint256 head = _vm.activeFork();
        // A contract made on one fork is absent from another unless persistent: the market configs.
        for (uint256 i = 0; i < markets.length; ++i) {
            _vm.makePersistent(address(markets[i]));
        }
        restores = new ContractRestore[](4 * markets.length);
        _vm.createSelectFork(network, HolderCaptureLib.captureBlock(capture));
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory addresses = marketAddresses(markets[i]);
            restores[4 * i] = ContractRestore(minterKey(markets[i]), _implementation(addresses.minter));
            restores[4 * i + 1] = ContractRestore(
                stabilityPoolKey(markets[i], StabilityPoolType.Collateral),
                _implementation(addresses.collateralPool)
            );
            restores[4 * i + 2] = ContractRestore(
                stabilityPoolKey(markets[i], StabilityPoolType.Leveraged),
                _implementation(addresses.leveragedPool)
            );
        }
        _vm.createSelectFork(network, managersBefore);
        for (uint256 i = 0; i < markets.length; ++i) {
            restores[4 * i + 3] = ContractRestore(
                stabilityPoolManagerKey(markets[i]),
                _implementation(marketAddresses(markets[i]).manager)
            );
        }

        _vm.selectFork(head);
        address pauser = pauserNamed(network, "BaoPauser_v1");
        for (uint256 r = 0; r < restores.length; ++r) {
            address held = _implementation(_predictAddress(restores[r].key));
            if (held != pauser) {
                revert NotOnThePauser(restores[r].key, held);
            }
        }
    }

    /// @notice Queue each of `restores` as one Safe batch for the multisig, named after `anchor`: each contract upgraded
    ///         back to the implementation it ran before its pause.
    function restoreMarkets(string memory anchor, ContractRestore[] memory restores) internal {
        for (uint256 r = 0; r < restores.length; ++r) {
            queue(
                restores[r].key,
                abi.encodeCall(UUPSUpgradeable.upgradeToAndCall, (restores[r].implementation, "")),
                "restore the implementation it ran before its pause"
            );
        }
        flush(anchor, string.concat(anchor, ": restore the implementations before the pause"));
    }

    /// @dev The implementation `proxy` runs, from its ERC-1967 slot.
    function _implementation(address proxy) private view returns (address) {
        return address(uint160(uint256(_vm.load(proxy, ERC1967Utils.IMPLEMENTATION_SLOT))));
    }
}
