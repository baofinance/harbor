// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Vm} from "forge-std/Vm.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {LibString} from "@solady/utils/LibString.sol";

import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";
import {DeploymentState} from "@bao-script/deployment/DeploymentState.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IStabilityPool} from "@harbor/interfaces/IStabilityPool.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {Genesis_v1_Emptier} from "@harbor-script/EmptyMarket_v2/Genesis_v1_Emptier.sol";
import {IGenesis_v1_Emptier} from "@harbor-script/EmptyMarket_v2/IGenesis_v1_Emptier.sol";
import {IMinter_v2_Emptier} from "@harbor-script/EmptyMarket_v2/IMinter_v2_Emptier.sol";
import {IMintableBurnableERC20_v1_Burner} from "@harbor-script/EmptyMarket_v2/IMintableBurnableERC20_v1_Burner.sol";
import {MintableBurnableERC20_v1_Burner} from "@harbor-script/EmptyMarket_v2/MintableBurnableERC20_v1_Burner.sol";
import {Minter_v2_Emptier} from "@harbor-script/EmptyMarket_v2/Minter_v2_Emptier.sol";
import {IStabilityPool_v2_Emptier} from "@harbor-script/EmptyMarket_v2/IStabilityPool_v2_Emptier.sol";
import {StabilityPool_v2_Emptier} from "@harbor-script/EmptyMarket_v2/StabilityPool_v2_Emptier.sol";
import {HolderCaptureLib} from "@harbor-script/holders/HolderCaptureLib.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {pausedAnswer} from "@harbor-script/src/Pausers.sol";

/// @notice A holding of a market's leveraged token that its holder cannot be asked to give up, taken by the emptying
///         without the holder's approval against a refund: the holder, and the refund in the market's wrapped
///         collateral, paid by the multisig.
struct TakenSail {
    address holder;
    uint256 refund;
}

/// @notice The emptying of a paused anchor's markets for a second genesis - GOLD's or SILVER's - in two steps that the
///         scripts and the tests both run: read what the emptying needs (`readAnchorEmptying`), then queue it as one Safe
///         batch (`emptyAnchor`). The markets end on the implementations they ran before the pause, none paused: each
///         contract is emptied by a one-shot implementation that restores its own in the same call, and each manager is
///         upgraded back to its own.
/// @dev The read is made where the markets last answered: at the capture's block, the last before the pause, as the v3
///      upgrade reads a market the pause froze. There each minter and pool still runs v2, so its implementation, its
///      holders and what each holder is owed are read through v2's own functions: each beneficiary's tokens are
///      redeemed fee-free by the market's own Minter_v2, in a snapshot reverted afterwards, so nothing here restates how
///      v2 prices a redemption. The managers were paused earlier: each one's implementation is read at the block before
///      their pause. What the read relies on is then checked at the chain's head, where the batch runs: that every
///      genesis and pool holds what it held at the capture, and that every token of the market is held by the market's
///      own contracts or the multisig, so the emptying can burn it all.
///
///      One minter of an anchor counts the anchor's whole supply - the market that minted it, the stETH one for GOLD
///      and SILVER - and redeems every anchor; each market's minter burns its own leveraged token. The batch, in
///      order: each genesis emptied, its holdings to the minters and its records those of a genesis before its first
///      deposit; the multisig's own holdings of the market's tokens sent to the minters; each leveraged holding listed
///      to be taken, taken without its holder's approval against the multisig's refund; each pool emptied; each
///      minter emptied, the redeeming one first, as the other refuses while any anchor is outstanding; each manager
///      restored.
abstract contract EmptyMarketsForSecondGenesis is HarborDeployer {
    using SafeERC20 for IERC20;

    Vm private constant _vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    string private constant _WHAT = "empty for a second genesis";

    /// @dev The account the read's valuation acts as, by impersonation, in a snapshot reverted after: an address with
    ///      no code and no key. Not this deployer's own address, which a forge script refuses to let a run use.
    address private constant _VALUER =
        address(uint160(uint256(keccak256("harbor.EmptyMarketsForSecondGenesis.valuer"))));

    /// @notice What a genesis may hold beyond what its listed depositors may claim: the rounding its claims left, each
    ///         rounding its share of each token down by under a wei. A hundred covers a hundred claims; an unlisted
    ///         depositor's allocation is orders of magnitude more.
    uint256 public constant GENESIS_ROUNDING = 100;

    /// @notice What one market's emptying needs, read from it.
    struct MarketEmptyingInput {
        Config_MinterMarket market;
        /// @dev The Minter_v2 and StabilityPool_v2 implementations its proxies ran before the pause.
        address minterImplementation;
        address collateralPoolImplementation;
        address leveragedPoolImplementation;
        /// @dev Each pool's holders the capture lists with a balance at its block, and what the pool held of the anchor.
        address[] collateralPoolHolders;
        address[] leveragedPoolHolders;
        uint256 collateralPoolAssets;
        uint256 leveragedPoolAssets;
        /// @dev The Genesis_v1 implementation its genesis runs, the depositors who have not claimed from it, and what
        ///      it held of the anchor and of its leveraged token.
        address genesisImplementation;
        address[] genesisDepositors;
        uint256 genesisPegged;
        uint256 genesisLeveraged;
        /// @dev What the multisig holds at the head of its leveraged token, and, for the redeeming market, of the anchor.
        uint256 ownerPegged;
        uint256 ownerLeveraged;
        /// @dev What its minter pays each beneficiary: their tokens redeemed by it at the capture.
        IMinter_v2_Emptier.Payment[] payments;
        /// @dev Its leveraged token's holdings taken against a refund, what each holder holds at the head, and the
        ///      implementation the token runs there, which the taking restores.
        TakenSail[] takenSails;
        uint256[] takenAmounts;
        address leveragedTokenImplementation;
        /// @dev The StabilityPoolManager_v1 implementation its manager ran before the managers' pause.
        address managerImplementation;
    }

    /// @notice What one anchor's emptying needs: each of its markets', the redeeming market first.
    struct AnchorEmptyingInput {
        string anchor;
        MarketEmptyingInput[] markets;
    }

    /// @notice The markets given and the lists given for each - genesis depositors, taken sails - are of different
    ///         numbers.
    error MarketsAndTheirListsOfDifferentLengths(uint256 markets, uint256 depositorLists, uint256 takenSailLists);

    /// @notice `holder`, whose holding of `token` is listed to be taken, holds none of it.
    error NothingToTake(address token, address holder);

    /// @notice No one of the anchor's minters counts its whole supply of `supply`, with every other counting none.
    error AnchorNotCountedByOneMinter(string anchor, uint256 supply);

    /// @notice The genesis named `key` holds `held` of `token`, and its listed depositors may claim `claimed` of it.
    error GenesisHoldsOtherThanItsDepositorsClaim(string key, address token, uint256 held, uint256 claimed);

    /// @notice The contract named `key` holds `atHead` of `token` at the head, and held `atCapture` at the capture.
    error HoldingChangedSinceTheCapture(string key, address token, uint256 atCapture, uint256 atHead);

    /// @notice `token` has a supply of `supply`, and the market's contracts and the multisig hold `heldInside` of it.
    error TokenHeldOutsideTheMarket(address token, uint256 supply, uint256 heldInside);

    // ─── Read ──────────────────────────────────────────────────────────────────

    /// @notice Read what emptying the anchor `anchor`'s `markets` needs: at the capture's block on `network`, which
    ///         must be the last before the pause, what each holds and what each beneficiary is owed; at block
    ///         `managersBefore`, the last before the managers' pause, the implementation each manager ran; then, at the
    ///         fork selected before, which is selected again, that nothing changed and that nothing is held outside.
    ///         `genesisDepositors[i]` lists the depositors who have not claimed from `markets[i]`'s genesis, and
    ///         `takenSails[i]` the holdings of its leveraged token the emptying takes against a refund.
    /// @dev This deployer must be persistent across forks. A script is; a test that holds a deployer makes it so.
    function readAnchorEmptying(
        string memory anchor,
        Config_MinterMarket[] memory markets,
        address[][] memory genesisDepositors,
        TakenSail[][] memory takenSails,
        string memory capture,
        uint256 managersBefore,
        string memory network
    ) internal returns (AnchorEmptyingInput memory input) {
        if (markets.length != genesisDepositors.length || markets.length != takenSails.length) {
            revert MarketsAndTheirListsOfDifferentLengths(markets.length, genesisDepositors.length, takenSails.length);
        }
        uint256 head = _vm.activeFork();
        // A contract made on one fork is absent from another unless persistent: the market configs.
        for (uint256 i = 0; i < markets.length; ++i) {
            _vm.makePersistent(address(markets[i]));
        }
        uint256 readBlock = HolderCaptureLib.captureBlock(capture);
        _vm.createSelectFork(network, readBlock + 1);
        for (uint256 i = 0; i < markets.length; ++i) {
            _requireMarketPaused(markets[i]);
        }

        _vm.createSelectFork(network, readBlock);
        uint256 redeeming = _redeemingMarket(anchor, markets);
        input.anchor = anchor;
        input.markets = new MarketEmptyingInput[](markets.length);
        address[][] memory depositors = new address[][](markets.length);
        for (uint256 i = 0; i < markets.length; ++i) {
            // The redeeming market first, then the others in the order given.
            uint256 from = i == 0 ? redeeming : (i - 1 < redeeming ? i - 1 : i);
            input.markets[i] = _readMarket(markets[from], capture);
            depositors[i] = genesisDepositors[from];
            input.markets[i].genesisDepositors = depositors[i];
            input.markets[i].takenSails = takenSails[from];
            _requireGenesisHoldsItsDepositorsClaims(input.markets[i], depositors[i]);
        }
        _redeemAtTheCapture(input, depositors);

        _vm.createSelectFork(network, managersBefore);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            input.markets[i].managerImplementation = _implementation(marketAddresses(input.markets[i].market).manager);
        }

        _vm.selectFork(head);
        _checkAtHead(input);
    }

    /// @dev Requires each minter and pool of `config`'s market to refuse a call with the pausers' `Paused`.
    function _requireMarketPaused(Config_MinterMarket config) private {
        MarketAddresses memory addresses = marketAddresses(config);
        _requirePaused(minterKey(config), addresses.minter, abi.encodeCall(IMinter.config, ()));
        _requirePaused(
            stabilityPoolKey(config, StabilityPoolType.Collateral),
            addresses.collateralPool,
            abi.encodeCall(IStabilityPool.totalAssetSupply, ())
        );
        _requirePaused(
            stabilityPoolKey(config, StabilityPoolType.Leveraged),
            addresses.leveragedPool,
            abi.encodeCall(IStabilityPool.totalAssetSupply, ())
        );
    }

    /// @dev Requires the proxy named `key` at `proxy` to refuse `call` with the pausers' `Paused`.
    function _requirePaused(string memory key, address proxy, bytes memory call) private view {
        (bool answered, bool paused) = pausedAnswer(proxy, call);
        require(
            paused,
            string.concat(
                key,
                answered ? " answers" : " reverts other than Paused",
                " at block ",
                LibString.toString(block.number),
                ", the block after the capture's: the capture must end at the last block before the pause"
            )
        );
    }

    /// @dev The index in `markets` of the one whose minter counts the anchor's whole supply, every other counting none.
    function _redeemingMarket(
        string memory anchor,
        Config_MinterMarket[] memory markets
    ) private returns (uint256 redeeming) {
        uint256 supply = IERC20(marketAddresses(markets[0]).pegged).totalSupply();
        uint256 counting;
        for (uint256 i = 0; i < markets.length; ++i) {
            uint256 count = IMinter(minterAddress(markets[i])).peggedTokenBalance();
            if (count == supply) {
                redeeming = i;
                ++counting;
            } else if (count != 0) {
                revert AnchorNotCountedByOneMinter(anchor, supply);
            }
        }
        if (counting != 1) {
            revert AnchorNotCountedByOneMinter(anchor, supply);
        }
    }

    /// @dev What `config`'s market holds at the capture, and the implementations its proxies run there.
    function _readMarket(
        Config_MinterMarket config,
        string memory capture
    ) private returns (MarketEmptyingInput memory input) {
        MarketAddresses memory addresses = marketAddresses(config);
        address genesis = genesisAddress(config);
        input.market = config;
        input.minterImplementation = _implementation(addresses.minter);
        input.collateralPoolImplementation = _implementation(addresses.collateralPool);
        input.leveragedPoolImplementation = _implementation(addresses.leveragedPool);
        input.collateralPoolHolders = _holdersWithABalance(
            addresses.collateralPool,
            HolderCaptureLib.holders(capture, stabilityPoolKey(config, StabilityPoolType.Collateral))
        );
        input.leveragedPoolHolders = _holdersWithABalance(
            addresses.leveragedPool,
            HolderCaptureLib.holders(capture, stabilityPoolKey(config, StabilityPoolType.Leveraged))
        );
        input.collateralPoolAssets = IERC20(addresses.pegged).balanceOf(addresses.collateralPool);
        input.leveragedPoolAssets = IERC20(addresses.pegged).balanceOf(addresses.leveragedPool);
        input.genesisPegged = IERC20(addresses.pegged).balanceOf(genesis);
        input.genesisLeveraged = IERC20(addresses.leveraged).balanceOf(genesis);
        input.genesisImplementation = _implementation(genesis);
    }

    /// @dev The implementation `proxy` runs, from its ERC-1967 slot.
    function _implementation(address proxy) private view returns (address) {
        return address(uint160(uint256(_vm.load(proxy, ERC1967Utils.IMPLEMENTATION_SLOT))));
    }

    /// @dev Those of `listed` with a balance in `pool`: the capture lists every account that ever deposited.
    function _holdersWithABalance(address pool, address[] memory listed) private view returns (address[] memory held) {
        uint256 count;
        for (uint256 i = 0; i < listed.length; ++i) {
            if (IStabilityPool(pool).assetBalanceOf(listed[i]) != 0) {
                ++count;
            }
        }
        held = new address[](count);
        count = 0;
        for (uint256 i = 0; i < listed.length; ++i) {
            if (IStabilityPool(pool).assetBalanceOf(listed[i]) != 0) {
                held[count++] = listed[i];
            }
        }
    }

    /// @dev Requires the genesis of `input`'s market to hold what `depositors` may claim of each token, and at most
    ///      `GENESIS_ROUNDING` more.
    function _requireGenesisHoldsItsDepositorsClaims(
        MarketEmptyingInput memory input,
        address[] memory depositors
    ) private {
        MarketAddresses memory addresses = marketAddresses(input.market);
        address genesis = genesisAddress(input.market);
        uint256 claimedPegged;
        uint256 claimedLeveraged;
        for (uint256 d = 0; d < depositors.length; ++d) {
            (uint256 pegged, uint256 leveraged) = IGenesis(genesis).claimable(depositors[d]);
            claimedPegged += pegged;
            claimedLeveraged += leveraged;
        }
        string memory key = genesisKey(input.market);
        _requireRounding(key, addresses.pegged, input.genesisPegged, claimedPegged);
        _requireRounding(key, addresses.leveraged, input.genesisLeveraged, claimedLeveraged);
    }

    function _requireRounding(string memory key, address token, uint256 held, uint256 claimed) private pure {
        if (claimed > held || held - claimed > GENESIS_ROUNDING) {
            revert GenesisHoldsOtherThanItsDepositorsClaim(key, token, held, claimed);
        }
    }

    /// @dev Fill each market's payments with what its minter pays for each beneficiary's tokens: every token the
    ///      genesis contracts and pools hold is brought to `_VALUER`, which the owner grants each minter's zero-fee
    ///      role; it redeems each beneficiary's anchors on the redeeming minter, then each depositor's leveraged on its
    ///      market's minter, paying the beneficiary. All in a snapshot, reverted after.
    function _redeemAtTheCapture(AnchorEmptyingInput memory input, address[][] memory depositors) private {
        uint256 snapshot = _vm.snapshotState();
        MarketAddresses memory redeeming = marketAddresses(input.markets[0].market);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory addresses = marketAddresses(input.markets[i].market);
            address genesis = genesisAddress(input.markets[i].market);
            _takeAll(redeeming.pegged, genesis);
            _takeAll(addresses.leveraged, genesis);
            _takeAll(redeeming.pegged, addresses.collateralPool);
            _takeAll(redeeming.pegged, addresses.leveragedPool);
            uint256 zeroFeeRole = IMinter(addresses.minter).ZERO_FEE_ROLE();
            _vm.startPrank(owner());
            IBaoRoles(addresses.minter).grantRoles(_VALUER, zeroFeeRole);
            _vm.stopPrank();
        }
        (address[] memory beneficiaries, uint256[] memory anchors) = _anchorsOwed(input, depositors);

        _vm.startPrank(_VALUER);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory addresses = marketAddresses(input.markets[i].market);
            IERC20(addresses.leveraged).forceApprove(addresses.minter, type(uint256).max);
        }
        IERC20(redeeming.pegged).forceApprove(redeeming.minter, type(uint256).max);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory addresses = marketAddresses(input.markets[i].market);
            address genesis = genesisAddress(input.markets[i].market);
            IMinter_v2_Emptier.Payment[] memory payments = new IMinter_v2_Emptier.Payment[](
                beneficiaries.length + depositors[i].length
            );
            uint256 count;
            if (i == 0) {
                for (uint256 b = 0; b < beneficiaries.length; ++b) {
                    (uint256 out, ) = IMinter(redeeming.minter).freeRedeemPeggedToken(anchors[b], 0, beneficiaries[b]);
                    count = _addPayment(payments, count, beneficiaries[b], out);
                }
            }
            for (uint256 d = 0; d < depositors[i].length; ++d) {
                (, uint256 leveraged) = IGenesis(genesis).claimable(depositors[i][d]);
                if (leveraged != 0) {
                    uint256 out = IMinter(addresses.minter).freeRedeemLeveragedToken(leveraged, depositors[i][d]);
                    count = _addPayment(payments, count, depositors[i][d], out);
                }
            }
            input.markets[i].payments = _firstPayments(payments, count);
        }
        _vm.stopPrank();
        _vm.revertToState(snapshot);
    }

    /// @dev Bring all `holder` holds of `token` to `_VALUER`.
    function _takeAll(address token, address holder) private {
        uint256 amount = IERC20(token).balanceOf(holder);
        if (amount != 0) {
            _vm.startPrank(holder);
            IERC20(token).safeTransfer(_VALUER, amount);
            _vm.stopPrank();
        }
    }

    /// @dev Each beneficiary of the anchor, once, and the anchors each is owed: every genesis depositor's claim and
    ///      every pool holder's balance, across the anchor's markets.
    function _anchorsOwed(
        AnchorEmptyingInput memory input,
        address[][] memory depositors
    ) private returns (address[] memory beneficiaries, uint256[] memory anchors) {
        uint256 most;
        for (uint256 i = 0; i < input.markets.length; ++i) {
            most +=
                depositors[i].length +
                input.markets[i].collateralPoolHolders.length +
                input.markets[i].leveragedPoolHolders.length;
        }
        address[] memory accounts = new address[](most);
        uint256[] memory amounts = new uint256[](most);
        uint256 count;
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory addresses = marketAddresses(input.markets[i].market);
            address genesis = genesisAddress(input.markets[i].market);
            for (uint256 d = 0; d < depositors[i].length; ++d) {
                (uint256 pegged, ) = IGenesis(genesis).claimable(depositors[i][d]);
                count = _addOwed(accounts, amounts, count, depositors[i][d], pegged);
            }
            address[] memory holders = input.markets[i].collateralPoolHolders;
            for (uint256 h = 0; h < holders.length; ++h) {
                uint256 balance = IStabilityPool(addresses.collateralPool).assetBalanceOf(holders[h]);
                count = _addOwed(accounts, amounts, count, holders[h], balance);
            }
            holders = input.markets[i].leveragedPoolHolders;
            for (uint256 h = 0; h < holders.length; ++h) {
                uint256 balance = IStabilityPool(addresses.leveragedPool).assetBalanceOf(holders[h]);
                count = _addOwed(accounts, amounts, count, holders[h], balance);
            }
        }
        beneficiaries = new address[](count);
        anchors = new uint256[](count);
        for (uint256 k = 0; k < count; ++k) {
            beneficiaries[k] = accounts[k];
            anchors[k] = amounts[k];
        }
    }

    /// @dev Add `amount` to what `account` is owed among the first `count`, or as the next; returns the new count.
    function _addOwed(
        address[] memory accounts,
        uint256[] memory amounts,
        uint256 count,
        address account,
        uint256 amount
    ) private pure returns (uint256) {
        if (amount == 0) {
            return count;
        }
        for (uint256 k = 0; k < count; ++k) {
            if (accounts[k] == account) {
                amounts[k] += amount;
                return count;
            }
        }
        accounts[count] = account;
        amounts[count] = amount;
        return count + 1;
    }

    /// @dev Add `amount` to `receiver`'s payment among the first `count`, or as the next; returns the new count.
    function _addPayment(
        IMinter_v2_Emptier.Payment[] memory payments,
        uint256 count,
        address receiver,
        uint256 amount
    ) private pure returns (uint256) {
        if (amount == 0) {
            return count;
        }
        for (uint256 k = 0; k < count; ++k) {
            if (payments[k].receiver == receiver) {
                payments[k].amount += amount;
                return count;
            }
        }
        payments[count] = IMinter_v2_Emptier.Payment({receiver: receiver, amount: amount});
        return count + 1;
    }

    /// @dev The first `count` of `payments`.
    function _firstPayments(
        IMinter_v2_Emptier.Payment[] memory payments,
        uint256 count
    ) private pure returns (IMinter_v2_Emptier.Payment[] memory first) {
        first = new IMinter_v2_Emptier.Payment[](count);
        for (uint256 k = 0; k < count; ++k) {
            first[k] = payments[k];
        }
    }

    /// @dev At the head: every genesis and pool holds what it held at the capture, and every token of the anchor's
    ///      markets is held by their genesis contracts, pools, minters or the multisig, whose holdings are recorded.
    function _checkAtHead(AnchorEmptyingInput memory input) private {
        address pegged = marketAddresses(input.markets[0].market).pegged;
        uint256 peggedInside;
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketEmptyingInput memory market = input.markets[i];
            MarketAddresses memory addresses = marketAddresses(market.market);
            address genesis = genesisAddress(market.market);
            _requireUnchanged(genesisKey(market.market), pegged, genesis, market.genesisPegged);
            _requireUnchanged(genesisKey(market.market), addresses.leveraged, genesis, market.genesisLeveraged);
            _requireUnchanged(
                stabilityPoolKey(market.market, StabilityPoolType.Collateral),
                pegged,
                addresses.collateralPool,
                market.collateralPoolAssets
            );
            _requireUnchanged(
                stabilityPoolKey(market.market, StabilityPoolType.Leveraged),
                pegged,
                addresses.leveragedPool,
                market.leveragedPoolAssets
            );
            peggedInside +=
                market.genesisPegged +
                market.collateralPoolAssets +
                market.leveragedPoolAssets +
                IERC20(pegged).balanceOf(addresses.minter);

            market.ownerLeveraged = IERC20(addresses.leveraged).balanceOf(owner());
            uint256 taken = _readTakenSails(market, addresses.leveraged);
            _requireHeldInside(
                addresses.leveraged,
                market.genesisLeveraged +
                    IERC20(addresses.leveraged).balanceOf(addresses.minter) +
                    market.ownerLeveraged +
                    taken
            );
        }
        input.markets[0].ownerPegged = IERC20(pegged).balanceOf(owner());
        _requireHeldInside(pegged, peggedInside + input.markets[0].ownerPegged);
    }

    /// @dev Record what each holder `market` takes from holds of `leveraged` at the head, refusing a holder that holds
    ///      none, and the implementation the token runs there; return the sum taken.
    function _readTakenSails(MarketEmptyingInput memory market, address leveraged) private view returns (uint256 sum) {
        market.takenAmounts = new uint256[](market.takenSails.length);
        for (uint256 t = 0; t < market.takenSails.length; ++t) {
            uint256 amount = IERC20(leveraged).balanceOf(market.takenSails[t].holder);
            if (amount == 0) {
                revert NothingToTake(leveraged, market.takenSails[t].holder);
            }
            market.takenAmounts[t] = amount;
            sum += amount;
        }
        market.leveragedTokenImplementation = _implementation(leveraged);
    }

    function _requireUnchanged(string memory key, address token, address holder, uint256 atCapture) private view {
        uint256 atHead = IERC20(token).balanceOf(holder);
        if (atHead != atCapture) {
            revert HoldingChangedSinceTheCapture(key, token, atCapture, atHead);
        }
    }

    function _requireHeldInside(address token, uint256 inside) private view {
        uint256 supply = IERC20(token).totalSupply();
        if (supply != inside) {
            revert TokenHeldOutsideTheMarket(token, supply, inside);
        }
    }

    // ─── Queue ─────────────────────────────────────────────────────────────────

    /// @notice Queue the emptying `input` describes as one Safe batch for the multisig, named after its anchor: deploy
    ///         the three one-shot emptiers, recorded under `*` in the state saved; then each genesis emptied, its anchors
    ///         to the redeeming minter and its leveraged to its own, its listed depositors' shares deleted; the
    ///         multisig's own holdings of the market's tokens sent to the minters; each sail taken against its refund;
    ///         each pool emptied, its anchors to the redeeming minter; each minter emptied, the redeeming one first,
    ///         paying the payments read; each manager upgraded back to the implementation it ran before its pause. Each
    ///         contract emptied ends on the implementation it ran before the pause.
    /// @dev The deployment state is made as every deploy run makes it: the state file when the run persists, a fresh
    ///      state when it does not.
    function emptyAnchor(
        AnchorEmptyingInput memory input,
        string memory network
    ) internal returns (DeploymentTypes.State memory state) {
        state = _shouldPersistState()
            ? DeploymentState.load(_stateFileRead(), saltPrefix(), network)
            : DeploymentState.fresh(saltPrefix(), network);
        state.baoFactory = baoFactory();
        _reportRun(_WHAT, saltPrefix(), network);

        address minterEmptier = address(new Minter_v2_Emptier(owner()));
        _recordImplementation(state, "*", minterEmptier);
        address poolEmptier = address(new StabilityPool_v2_Emptier(owner()));
        _recordImplementation(state, "*", poolEmptier);
        address genesisEmptier = address(new Genesis_v1_Emptier(owner()));
        _recordImplementation(state, "*", genesisEmptier);

        address redeemingMinter = minterAddress(input.markets[0].market);
        address pegged = marketAddresses(input.markets[0].market).pegged;
        for (uint256 i = 0; i < input.markets.length; ++i) {
            _queueGenesis(input.markets[i], redeemingMinter, genesisEmptier);
        }
        if (input.markets[0].ownerPegged != 0) {
            queue(
                pegged,
                abi.encodeCall(IERC20.transfer, (redeemingMinter, input.markets[0].ownerPegged)),
                string.concat("send the multisig's ", _amount(input.markets[0].ownerPegged), " anchors to its minter")
            );
        }
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketEmptyingInput memory market = input.markets[i];
            if (market.ownerLeveraged != 0) {
                MarketAddresses memory addresses = marketAddresses(market.market);
                queue(
                    addresses.leveraged,
                    abi.encodeCall(IERC20.transfer, (addresses.minter, market.ownerLeveraged)),
                    string.concat("send the multisig's ", _amount(market.ownerLeveraged), " leveraged to its minter")
                );
            }
        }
        _queueTakenSails(state, input);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketEmptyingInput memory market = input.markets[i];
            _queuePool(
                market.market,
                StabilityPoolType.Collateral,
                market.collateralPoolImplementation,
                market.collateralPoolHolders,
                redeemingMinter,
                poolEmptier
            );
            _queuePool(
                market.market,
                StabilityPoolType.Leveraged,
                market.leveragedPoolImplementation,
                market.leveragedPoolHolders,
                redeemingMinter,
                poolEmptier
            );
        }
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketEmptyingInput memory market = input.markets[i];
            uint256 paid;
            for (uint256 p = 0; p < market.payments.length; ++p) {
                paid += market.payments[p].amount;
            }
            queue(
                minterKey(market.market),
                abi.encodeCall(
                    UUPSUpgradeable.upgradeToAndCall,
                    (
                        minterEmptier,
                        abi.encodeCall(
                            IMinter_v2_Emptier.emptyAndRestore,
                            (market.minterImplementation, market.payments)
                        )
                    )
                ),
                string.concat(
                    "empty and restore: burn every token it holds, pay ",
                    LibString.toString(market.payments.length),
                    " holders ",
                    _amount(paid),
                    " wrapped collateral, the rest to the multisig"
                )
            );
        }
        for (uint256 i = 0; i < input.markets.length; ++i) {
            queue(
                stabilityPoolManagerKey(input.markets[i].market),
                abi.encodeCall(UUPSUpgradeable.upgradeToAndCall, (input.markets[i].managerImplementation, "")),
                "restore the implementation it ran before its pause"
            );
        }
        flush(input.anchor, string.concat(input.anchor, ": ", _WHAT));

        _saveState(state);
        _reportRunComplete(_WHAT);
    }

    /// @dev Queue each sail `input` takes: the multisig's refund to its holder, in the market's wrapped collateral, then
    ///      the holding burned without the holder's approval by the leveraged token upgraded to the one-shot burner,
    ///      which restores the token's own implementation. The burner is deployed only where a market takes a sail,
    ///      and recorded under `*`.
    function _queueTakenSails(DeploymentTypes.State memory state, AnchorEmptyingInput memory input) private {
        address burner;
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketEmptyingInput memory market = input.markets[i];
            if (market.takenSails.length != 0 && burner == address(0)) {
                burner = address(new MintableBurnableERC20_v1_Burner(owner()));
                _recordImplementation(state, "*", burner);
            }
            MarketAddresses memory addresses = marketAddresses(market.market);
            for (uint256 t = 0; t < market.takenSails.length; ++t) {
                TakenSail memory taken = market.takenSails[t];
                queue(
                    addresses.wrappedCollateral,
                    abi.encodeCall(IERC20.transfer, (taken.holder, taken.refund)),
                    string.concat(
                        "refund ",
                        LibString.toHexStringChecksummed(taken.holder),
                        " ",
                        _amount(taken.refund),
                        " wrapped collateral for the leveraged taken from it"
                    )
                );
                queue(
                    leveragedTokenKey(market.market),
                    abi.encodeCall(
                        UUPSUpgradeable.upgradeToAndCall,
                        (
                            burner,
                            abi.encodeCall(
                                IMintableBurnableERC20_v1_Burner.burnAndRestore,
                                (taken.holder, market.takenAmounts[t], market.leveragedTokenImplementation)
                            )
                        )
                    ),
                    string.concat(
                        "take ",
                        LibString.toHexStringChecksummed(taken.holder),
                        "'s ",
                        _amount(market.takenAmounts[t]),
                        " without its approval, then restore the token's implementation"
                    )
                );
            }
        }
    }

    /// @dev Queue `input`'s genesis emptied and restored: its anchors to the redeeming minter, its leveraged to its own,
    ///      and its records those of a genesis before its first deposit.
    function _queueGenesis(MarketEmptyingInput memory input, address redeemingMinter, address genesisEmptier) private {
        queue(
            genesisKey(input.market),
            abi.encodeCall(
                UUPSUpgradeable.upgradeToAndCall,
                (
                    genesisEmptier,
                    abi.encodeCall(
                        IGenesis_v1_Emptier.emptyAndRestore,
                        (
                            input.genesisImplementation,
                            input.genesisDepositors,
                            redeemingMinter,
                            minterAddress(input.market)
                        )
                    )
                )
            ),
            string.concat(
                "empty and restore: its ",
                _amount(input.genesisPegged),
                " anchors to the redeeming minter, its ",
                _amount(input.genesisLeveraged),
                " leveraged to its minter, ",
                LibString.toString(input.genesisDepositors.length),
                " depositors' shares and its end deleted"
            )
        );
    }

    /// @dev Queue the `poolType` pool of `config`'s market emptied and restored.
    function _queuePool(
        Config_MinterMarket config,
        StabilityPoolType poolType,
        address implementation,
        address[] memory holders,
        address assetReceiver,
        address poolEmptier
    ) private {
        queue(
            stabilityPoolKey(config, poolType),
            abi.encodeCall(
                UUPSUpgradeable.upgradeToAndCall,
                (
                    poolEmptier,
                    abi.encodeCall(IStabilityPool_v2_Emptier.emptyAndRestore, (implementation, holders, assetReceiver))
                )
            ),
            string.concat(
                "empty and restore: ",
                LibString.toString(holders.length),
                " holders' records deleted, its anchors to the redeeming minter, its reward tokens to the multisig"
            )
        );
    }

    /// @dev `amount`, in wei, for a batch description.
    function _amount(uint256 amount) private pure returns (string memory) {
        return string.concat(LibString.toString(amount), " wei");
    }
}
