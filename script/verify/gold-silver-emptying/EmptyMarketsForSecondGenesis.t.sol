// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Test, console} from "forge-std/Test.sol";
import {Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {LibString} from "@solady/utils/LibString.sol";

import {HarborPauser_v1} from "@bao/HarborPauser_v1.sol";

import {IGenesis} from "@harbor/interfaces/IGenesis.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {IStabilityPool} from "@harbor/interfaces/IStabilityPool.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {EmptyMarketsForSecondGenesis, TakenSail} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {
    goldMarkets,
    silverMarkets,
    SAIL_WALLET,
    SAIL_WALLET_REFUND,
    UNCLAIMED_GENESIS_DEPOSITOR
} from "@harbor-script/src/GoldSilverMarkets.sol";
import {HolderCaptureLib} from "@harbor-script/holders/HolderCaptureLib.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {pauserNamed} from "@harbor-script/src/Pausers.sol";
import {FROZEN_MARKETS_CAPTURE} from "@harbor-script/Upgrade_MarketsToV3_mainnet.s.sol";

/// @notice The emptying as the scripts run it, held by a test: its two steps, the batch then executed as the multisig
///         executes it.
contract AnchorEmptyingRun is EmptyMarketsForSecondGenesis {
    constructor() {
        _setSaltPrefix("harbor_v1");
    }

    function read(
        string memory anchor,
        Config_MinterMarket[] memory markets,
        address[][] memory genesisDepositors,
        TakenSail[][] memory takenSails
    ) public returns (AnchorEmptyingInput memory) {
        return readAnchorEmptying(anchor, markets, genesisDepositors, takenSails, FROZEN_MARKETS_CAPTURE, "mainnet");
    }

    /// @dev Queue the batch, then execute it as the multisig, logging the gas the execution takes. The figure is a
    ///      guide, not the mainnet cost: it is measured inside one test transaction, where storage the read touched is
    ///      already warm.
    function empty(AnchorEmptyingInput memory input) public {
        emptyAnchor(input, "mainnet");
        uint256 gasBefore = gasleft();
        _executeQueued();
        console.log(string.concat(input.anchor, " batch execution gas ", LibString.toString(gasBefore - gasleft())));
    }
}

/// @title EmptyMarketsForSecondGenesisTest
/// @notice GOLD's and SILVER's paused markets emptied by the batch the scripts build, on a fork of mainnet at the chain's
///         head: every supply, count and record at zero, every pool empty by the v3 upgrade's test, each beneficiary
///         paid what its market's own Minter_v2 redeems for its tokens, the rest with the multisig, and every contract
///         paused. GOLD's batch cannot be built while GOLD::fxUSD leveraged is held outside the market; it is tested as
///         it runs once that holding is with the multisig.
/// @dev Run with `script/verify/run-campaign-test script/verify/gold-silver-emptying <log>`, with archival access to
///      mainnet at the capture's block.
contract EmptyMarketsForSecondGenesisTest is Test {
    /// @dev What the pauser reverts every call with.
    string internal constant PAUSED_MESSAGE = "Contract is paused and all functions are disabled";

    /// @dev The genesis contracts' ERC-7201 namespace: the shares' mapping, then the totals recorded at the end - the
    ///      shares, the pegged and the leveraged.
    uint256 internal constant GENESIS_NAMESPACE =
        uint256(keccak256(abi.encode(uint256(keccak256("bao.storage.Genesis")) - 1)) & ~bytes32(uint256(0xff)));

    /// @dev The holders of the pool floors, from the capture. The third holder of GOLD's floors is `SAIL_WALLET`.
    address internal constant FLOOR_HOLDER_1A91 = 0x1a9152528AEFbcD9E5df4E0770f4F510e7056913;
    address internal constant FLOOR_HOLDER_B9AB = 0xb9ab9578a34a05c86124c399735fdE44dEc80E7F;

    AnchorEmptyingRun internal run;
    address internal pauser;

    function setUp() public {
        vm.createSelectFork("mainnet");
        run = new AnchorEmptyingRun();
        vm.makePersistent(address(run));
        pauser = pauserNamed("mainnet", "BaoPauser_v1");
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Helpers
    // ═══════════════════════════════════════════════════════════════════════

    /// @dev What the multisig and the market's contracts hold of each market's wrapped collateral before the batch.
    struct Before {
        uint256[] ownerWrapped;
        uint256[] contractsWrapped;
    }

    /// @dev The read of `anchor`'s emptying, with each payment it found logged.
    function _read(
        string memory anchor
    ) internal returns (EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input) {
        (Config_MinterMarket[] memory markets, address[][] memory depositors, TakenSail[][] memory taken) = keccak256(
            bytes(anchor)
        ) == keccak256("GOLD")
            ? goldMarkets()
            : silverMarkets();
        input = run.read(anchor, markets, depositors, taken);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            for (uint256 p = 0; p < input.markets[i].payments.length; ++p) {
                console.log(
                    string.concat(
                        run.minterKey(input.markets[i].market),
                        " pays ",
                        vm.toString(input.markets[i].payments[p].receiver),
                        " ",
                        vm.toString(input.markets[i].payments[p].amount)
                    )
                );
            }
        }
    }

    function _before(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input
    ) internal returns (Before memory before) {
        before.ownerWrapped = new uint256[](input.markets.length);
        before.contractsWrapped = new uint256[](input.markets.length);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            before.ownerWrapped[i] = IERC20(a.wrappedCollateral).balanceOf(run.owner());
            before.contractsWrapped[i] = _wrappedHeld(input, a.wrappedCollateral);
        }
    }

    /// @dev What the anchor's minters and pools hold of `token`.
    function _wrappedHeld(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input,
        address token
    ) internal returns (uint256 held) {
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            held +=
                IERC20(token).balanceOf(a.minter) +
                IERC20(token).balanceOf(a.collateralPool) +
                IERC20(token).balanceOf(a.leveragedPool);
        }
    }

    /// @dev Put `proxy` back on `implementation`, as the multisig, so its views answer.
    function _backOn(address proxy, address implementation) internal {
        vm.startPrank(run.owner());
        UUPSUpgradeable(proxy).upgradeToAndCall(implementation, "");
        vm.stopPrank();
    }

    function _paidTo(
        EmptyMarketsForSecondGenesis.MarketEmptyingInput memory market,
        address receiver
    ) internal pure returns (uint256) {
        for (uint256 p = 0; p < market.payments.length; ++p) {
            if (market.payments[p].receiver == receiver) {
                return market.payments[p].amount;
            }
        }
        return 0;
    }

    function _assertSuppliesZero(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input) internal {
        MarketAddresses memory redeeming = run.marketAddresses(input.markets[0].market);
        assertEq(IERC20(redeeming.pegged).totalSupply(), 0, "the anchor's supply");
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            assertEq(IERC20(a.leveraged).totalSupply(), 0, "a leveraged supply");
        }
    }

    /// @dev Each genesis of `input`'s markets, back on its Genesis_v1, has not ended, the depositor who had not claimed
    ///      has no share, and the totals recorded at an end are zero - read from its namespace, as the genesis exposes
    ///      them only through `claimable`, which an unended genesis refuses.
    function _assertEveryGenesisBeforeItsFirstDeposit(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input
    ) internal {
        for (uint256 i = 0; i < input.markets.length; ++i) {
            address genesis = run.genesisAddress(input.markets[i].market);
            _backOn(genesis, input.markets[i].genesisImplementation);
            assertFalse(IGenesis(genesis).genesisIsEnded(), "the genesis has not ended");
            assertEq(IGenesis(genesis).balanceOf(UNCLAIMED_GENESIS_DEPOSITOR), 0, "the depositor's share");
            for (uint256 field = 1; field <= 3; ++field) {
                assertEq(
                    vm.load(genesis, bytes32(GENESIS_NAMESPACE + field)),
                    bytes32(0),
                    "a total recorded at the end"
                );
            }
        }
    }

    function _assertPaused(address proxy) internal {
        assertEq(Upgrades.getImplementationAddress(proxy), pauser, "runs the pauser");
        vm.expectRevert(abi.encodeWithSelector(HarborPauser_v1.Paused.selector, PAUSED_MESSAGE));
        IStabilityPool(proxy).totalAssetSupply();
    }

    // ═══════════════════════════════════════════════════════════════════════
    // SILVER
    // ═══════════════════════════════════════════════════════════════════════

    // After SILVER's batch no SILVER or SILVER leveraged token is outstanding, and each minter, back on its Minter_v2,
    // counts and records nothing.
    function test_silverBatch_leavesEverySupplyCountAndRecordAtZero() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read("SILVER");

        run.empty(input);

        _assertSuppliesZero(input);
        for (uint256 i = 0; i < input.markets.length; ++i) {
            address minter = run.minterAddress(input.markets[i].market);
            _backOn(minter, input.markets[i].minterImplementation);
            assertEq(IMinter(minter).peggedTokenBalance(), 0, "the minter's pegged count");
            assertEq(IMinter(minter).collateralTokenBalance(), 0, "the minter's backing record");
        }
    }

    // SILVER's beneficiaries - the genesis depositor and the two floor holders - are paid on SILVER::stETH's minter what
    // it redeems for their tokens, and nobody on SILVER::fxUSD's, whose tokens are worth nothing.
    function test_silverBatch_paysEachBeneficiaryWhatItsMinterRedeems() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read("SILVER");
        MarketAddresses memory steth = run.marketAddresses(input.markets[0].market);
        address[3] memory beneficiaries = [UNCLAIMED_GENESIS_DEPOSITOR, FLOOR_HOLDER_1A91, FLOOR_HOLDER_B9AB];
        uint256[3] memory balances;
        for (uint256 b = 0; b < beneficiaries.length; ++b) {
            balances[b] = IERC20(steth.wrappedCollateral).balanceOf(beneficiaries[b]);
        }
        assertEq(input.markets[0].payments.length, beneficiaries.length, "SILVER::stETH's payments");
        assertEq(input.markets[1].payments.length, 0, "SILVER::fxUSD's payments");

        run.empty(input);

        for (uint256 b = 0; b < beneficiaries.length; ++b) {
            uint256 paid = _paidTo(input.markets[0], beneficiaries[b]);
            assertGt(paid, 0, "a beneficiary is paid");
            assertEq(
                IERC20(steth.wrappedCollateral).balanceOf(beneficiaries[b]) - balances[b],
                paid,
                "what its minter redeems"
            );
        }
    }

    // Everything SILVER's minters and pools held of each market's wrapped collateral, beyond the payments, goes to the
    // multisig, and they hold none after.
    function test_silverBatch_paysTheExcessToTheMultisig() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read("SILVER");
        Before memory before = _before(input);

        run.empty(input);

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            uint256 paid;
            for (uint256 p = 0; p < input.markets[i].payments.length; ++p) {
                paid += input.markets[i].payments[p].amount;
            }
            assertEq(
                IERC20(a.wrappedCollateral).balanceOf(run.owner()) - before.ownerWrapped[i],
                before.contractsWrapped[i] - paid,
                "the multisig's gain"
            );
            assertEq(_wrappedHeld(input, a.wrappedCollateral), 0, "the minters and pools hold none");
        }
    }

    // Each of SILVER's pools, back on its StabilityPool_v2, has no supply and every reward stream record zero: the pool
    // the v2 to v3 upgrade takes directly.
    function test_silverBatch_leavesEveryPoolEmptyByTheV3ToolsTest() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read("SILVER");

        run.empty(input);

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            _backOn(a.collateralPool, input.markets[i].collateralPoolImplementation);
            _backOn(a.leveragedPool, input.markets[i].leveragedPoolImplementation);
            _assertPoolEmpty(a.collateralPool);
            _assertPoolEmpty(a.leveragedPool);
        }
    }

    function _assertPoolEmpty(address pool) internal view {
        assertEq(IStabilityPool(pool).totalAssetSupply(), 0, "the pool's supply");
        address[] memory tokens = IMultipleRewardDistributor(pool).activeRewardTokens();
        for (uint256 t = 0; t < tokens.length; ++t) {
            (uint256 lastUpdate, uint256 finishAt, uint256 rate, uint256 queued) = IMultipleRewardDistributor(pool)
                .rewardData(tokens[t]);
            assertEq(lastUpdate + finishAt + rate + queued, 0, "a reward stream record");
        }
    }

    // Each SILVER genesis is left with the records of a genesis before its first deposit: not ended, no share for the
    // depositor who had not claimed, no totals.
    function test_silverBatch_leavesEveryGenesisAsBeforeItsFirstDeposit() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read("SILVER");

        run.empty(input);

        _assertEveryGenesisBeforeItsFirstDeposit(input);
    }

    // Every SILVER minter, pool and genesis runs the pauser after the batch, and refuses every call.
    function test_silverBatch_leavesEveryContractPaused() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read("SILVER");

        run.empty(input);

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            _assertPaused(a.minter);
            _assertPaused(a.collateralPool);
            _assertPaused(a.leveragedPool);
            _assertPaused(a.manager);
            _assertPaused(run.genesisAddress(input.markets[i].market));
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // GOLD
    // ═══════════════════════════════════════════════════════════════════════

    // Without the take, GOLD's batch is not built while GOLD::fxUSD leveraged is held in a wallet: its minter could not
    // burn it, and would refuse to finish emptying.
    function test_goldBuild_withoutTheTake_refusesWhileASailIsHeldOutside() public {
        (Config_MinterMarket[] memory markets, address[][] memory depositors, ) = goldMarkets();
        TakenSail[][] memory noTake = new TakenSail[][](markets.length);
        address sail = run.marketAddresses(markets[1]).leveraged;
        uint256 supply = IERC20(sail).totalSupply();
        uint256 inWallet = IERC20(sail).balanceOf(SAIL_WALLET);
        assertGt(inWallet, 0, "the wallet holds GOLD::fxUSD leveraged");

        vm.expectRevert(
            abi.encodeWithSelector(
                EmptyMarketsForSecondGenesis.TokenHeldOutsideTheMarket.selector,
                sail,
                supply,
                supply - inWallet
            )
        );
        run.read("GOLD", markets, depositors, noTake);
    }

    // GOLD's batch takes the wallet's GOLD::fxUSD leveraged without its approval and refunds it, and empties both
    // markets: no GOLD or GOLD leveraged outstanding, every genesis as one before its first deposit, the genesis
    // depositor and the two floor holders paid on GOLD::stETH's minter.
    function test_goldBatch_takesTheWalletsSailAndRefundsIt() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _read("GOLD");
        MarketAddresses memory fxUSD = run.marketAddresses(input.markets[1].market);
        uint256 refundedBefore = IERC20(fxUSD.wrappedCollateral).balanceOf(SAIL_WALLET);
        assertGt(IERC20(fxUSD.leveraged).balanceOf(SAIL_WALLET), 0, "the wallet holds GOLD::fxUSD leveraged");

        run.empty(input);

        assertEq(IERC20(fxUSD.leveraged).balanceOf(SAIL_WALLET), 0, "the wallet's leveraged is taken");
        assertEq(
            IERC20(fxUSD.wrappedCollateral).balanceOf(SAIL_WALLET) - refundedBefore,
            SAIL_WALLET_REFUND,
            "the wallet's refund"
        );
        assertEq(
            Upgrades.getImplementationAddress(fxUSD.leveraged),
            input.markets[1].leveragedTokenImplementation,
            "the leveraged token is back on its implementation"
        );
        _assertSuppliesZero(input);
        _assertEveryGenesisBeforeItsFirstDeposit(input);
        assertGt(_paidTo(input.markets[0], UNCLAIMED_GENESIS_DEPOSITOR), 0, "the genesis depositor is paid");
        assertGt(_paidTo(input.markets[0], FLOOR_HOLDER_1A91), 0, "a floor holder is paid");
        assertGt(_paidTo(input.markets[0], SAIL_WALLET), 0, "a floor holder is paid");
    }

    // The refund is the collateral the GOLD::fxUSD genesis put behind the leveraged the wallet holds: the holding times
    // the genesis's leveraged half over the leveraged it minted, read from its records at the capture's block. The
    // genesis records its collateral at the end as its total shares, and mints the leveraged with what is left after
    // halving it. It keeps these totals with no view, so they are read from its namespace.
    function test_theRefund_isTheCollateralTheGenesisPutBehindTheSail() public {
        (Config_MinterMarket[] memory markets, , ) = goldMarkets();
        address genesis = run.genesisAddress(markets[1]);
        address sail = run.marketAddresses(markets[1]).leveraged;
        vm.createSelectFork("mainnet", HolderCaptureLib.captureBlock(FROZEN_MARKETS_CAPTURE));
        uint256 collateralIn = uint256(vm.load(genesis, bytes32(GENESIS_NAMESPACE + 1)));
        uint256 leveragedMinted = uint256(vm.load(genesis, bytes32(GENESIS_NAMESPACE + 3)));

        uint256 behindTheHolding = Math.mulDiv(
            IERC20(sail).balanceOf(SAIL_WALLET),
            collateralIn - collateralIn / 2,
            leveragedMinted
        );

        assertEq(SAIL_WALLET_REFUND, behindTheHolding, "the refund");
    }
}
