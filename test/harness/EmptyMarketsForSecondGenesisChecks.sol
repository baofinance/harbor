// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {console} from "forge-std/Test.sol";
import {Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {HarborPauser_v1} from "@bao/HarborPauser_v1.sol";
import {BaoForkTest} from "@bao-test/BaoForkTest.sol";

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
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {pauserNamed} from "@harbor-script/src/Pausers.sol";

import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";
import {AnchorEmptyingRun} from "@harbor-test/harness/AnchorEmptyingRun.sol";

/// @title EmptyMarketsForSecondGenesisChecks
/// @notice What the checks of GOLD's and SILVER's emptying share: the run that reads and builds the batch as the
///         scripts do, the fork the checks start on, and the reads.
/// @dev The checks start forked at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`: in CI (test/upgrade/EmptyMarketsForSecondGenesis.t.sol),
///      which builds and executes the batch there in memory, and in the batch's check on a node
///      (script/verify/gold-silver-emptying/), which compares the node with that block. The deploy's check starts at
///      the node's head. Each needs archival access to mainnet at the capture's block, which the emptying reads.
abstract contract EmptyMarketsForSecondGenesisChecks is BaoForkTest, HarborForkBlocks {
    /// @dev The pauser the emptied contracts are left on, by its type.
    string internal constant PAUSER_TYPE = "BaoPauser_v1";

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
        _fork();
        run = new AnchorEmptyingRun();
        vm.makePersistent(address(run));
        pauser = pauserNamed("mainnet", PAUSER_TYPE);
    }

    /// @dev Select the fork the checks start on.
    function _fork() internal virtual {
        createSelectFork("mainnet", GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS);
    }

    /// @dev The anchor checked.
    function _anchor() internal pure virtual returns (string memory);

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

    /// @dev `proxy` runs the pauser, and refuses a call.
    function _assertPaused(address proxy) internal {
        assertEq(Upgrades.getImplementationAddress(proxy), pauser, "runs the pauser");
        vm.expectRevert(abi.encodeWithSelector(HarborPauser_v1.Paused.selector, PAUSED_MESSAGE));
        IStabilityPool(proxy).totalAssetSupply();
    }
}

/// @title AnchorEmptiedChecks
/// @notice An anchor's paused markets after the batch that empties them: every supply, count and record at zero, each
///         holding taken gone from its holder, every pool empty by the v3 upgrade's test, every genesis as one before
///         its first deposit, and every contract paused.
/// @dev Each check reads the emptying on the fork the checks start on, then reaches the state after the batch
///      (`_afterTheBatch`): here by building and executing it in memory; in the batch's check on a node, by selecting
///      the block it ran in.
abstract contract AnchorEmptiedChecks is EmptyMarketsForSecondGenesisChecks {
    /// @dev Reach the state after the batch from the fork the checks start on: here, by building the batch as the
    ///      script builds it, deploying the emptiers on the fork, then executing it as the multisig executes it.
    function _afterTheBatch(EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input) internal virtual {
        run.build(input);
        run.execute(input.anchor);
    }

    /// @dev The anchor's emptying read on the fork the checks start on, then the state after the batch selected.
    function _emptied() internal returns (EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input) {
        input = _read(_anchor());
        _afterTheBatch(input);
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

    // After the batch no anchor token or leveraged token of the anchor's markets is outstanding, and each minter, back
    // on its Minter_v2, counts and records nothing.
    function test_leavesEverySupplyCountAndRecordAtZero() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        assertEq(IERC20(run.marketAddresses(input.markets[0].market).pegged).totalSupply(), 0, "the anchor's supply");
        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            assertEq(IERC20(a.leveraged).totalSupply(), 0, "a leveraged supply");
            _backOn(a.minter, input.markets[i].minterImplementation);
            assertEq(IMinter(a.minter).peggedTokenBalance(), 0, "the minter's pegged count");
            assertEq(IMinter(a.minter).collateralTokenBalance(), 0, "the minter's backing record");
        }
    }

    // Each holding of a leveraged token the batch takes is gone from its holder, and the token is back on its own
    // implementation.
    function test_takesEachListedHolding() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            for (uint256 t = 0; t < input.markets[i].takenSails.length; ++t) {
                assertGt(input.markets[i].takenAmounts[t], 0, "the holder held the leveraged token");
                assertEq(
                    IERC20(a.leveraged).balanceOf(input.markets[i].takenSails[t].holder),
                    0,
                    "the holding is taken"
                );
            }
            if (input.markets[i].takenSails.length > 0) {
                assertEq(
                    Upgrades.getImplementationAddress(a.leveraged),
                    input.markets[i].leveragedTokenImplementation,
                    "the leveraged token is back on its implementation"
                );
            }
        }
    }

    // Each pool, back on its StabilityPool_v2, has no supply and every reward stream record zero: the pool the v2 to v3
    // upgrade takes directly.
    function test_leavesEveryPoolEmptyByTheV3ToolsTest() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            _backOn(a.collateralPool, input.markets[i].collateralPoolImplementation);
            _backOn(a.leveragedPool, input.markets[i].leveragedPoolImplementation);
            _assertPoolEmpty(a.collateralPool);
            _assertPoolEmpty(a.leveragedPool);
        }
    }

    // Each genesis, back on its Genesis_v1, is left with the records of a genesis before its first deposit: not ended,
    // no share for any depositor who had not claimed, and the totals recorded at an end zero - read from its namespace,
    // as the genesis exposes them only through `claimable`, which an unended genesis refuses.
    function test_leavesEveryGenesisAsBeforeItsFirstDeposit() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            address genesis = run.genesisAddress(input.markets[i].market);
            _backOn(genesis, input.markets[i].genesisImplementation);
            assertFalse(IGenesis(genesis).genesisIsEnded(), "the genesis has not ended");
            for (uint256 d = 0; d < input.markets[i].genesisDepositors.length; ++d) {
                assertEq(IGenesis(genesis).balanceOf(input.markets[i].genesisDepositors[d]), 0, "a depositor's share");
            }
            for (uint256 field = 1; field <= 3; ++field) {
                assertEq(
                    vm.load(genesis, bytes32(GENESIS_NAMESPACE + field)),
                    bytes32(0),
                    "a total recorded at the end"
                );
            }
        }
    }

    // Every minter, pool, manager and genesis of the anchor's markets runs the pauser after the batch, and refuses
    // every call.
    function test_leavesEveryContractPaused() public {
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input = _emptied();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            _assertPaused(a.minter);
            _assertPaused(a.collateralPool);
            _assertPaused(a.leveragedPool);
            _assertPaused(a.manager);
            _assertPaused(run.genesisAddress(input.markets[i].market));
        }
    }
}

/// @title AnchorPaymentChecks
/// @notice What an anchor's emptying pays, measured by the balances its execution changes: each beneficiary paid what
///         its market's own Minter_v2 redeems for its tokens, the rest with the multisig, and each holding taken
///         refunded.
/// @dev For CI, where the batch runs in memory on a fork at a pinned block, so nothing else moves a balance between
///      the reads before and after it. The batch's check on a node reads the transfers its execution logged instead
///      (script/verify/gold-silver-emptying/).
abstract contract AnchorPaymentChecks is AnchorEmptiedChecks {
    /// @dev What a check compares across the batch, read before it.
    struct Before {
        /// @dev Per market: what the multisig, and the anchor's minters and pools, hold of its wrapped collateral.
        uint256[] ownerWrapped;
        uint256[] contractsWrapped;
        /// @dev Per market and per payment: what the receiver holds of the market's wrapped collateral.
        uint256[][] receiverWrapped;
        /// @dev Per market and per holding taken: what the holder holds of the market's wrapped collateral.
        uint256[][] takenHolderWrapped;
    }

    /// @dev Whom the redeeming market's minter pays. The anchor's other market pays nobody.
    function _beneficiaries() internal pure virtual returns (address[] memory);

    /// @dev The anchor's emptying and the balances before the batch, read on the fork the checks start on, then the
    ///      state after the batch selected.
    function _paidOut()
        internal
        returns (EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input, Before memory before)
    {
        input = _read(_anchor());
        before = _before(input);
        _afterTheBatch(input);
    }

    function _before(
        EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input
    ) internal returns (Before memory before) {
        uint256 markets = input.markets.length;
        before.ownerWrapped = new uint256[](markets);
        before.contractsWrapped = new uint256[](markets);
        before.receiverWrapped = new uint256[][](markets);
        before.takenHolderWrapped = new uint256[][](markets);
        for (uint256 i = 0; i < markets; ++i) {
            EmptyMarketsForSecondGenesis.MarketEmptyingInput memory market = input.markets[i];
            MarketAddresses memory a = run.marketAddresses(market.market);
            before.ownerWrapped[i] = IERC20(a.wrappedCollateral).balanceOf(run.owner());
            before.contractsWrapped[i] = _wrappedHeld(input, a.wrappedCollateral);
            before.receiverWrapped[i] = new uint256[](market.payments.length);
            for (uint256 p = 0; p < market.payments.length; ++p) {
                before.receiverWrapped[i][p] = IERC20(a.wrappedCollateral).balanceOf(market.payments[p].receiver);
            }
            before.takenHolderWrapped[i] = new uint256[](market.takenSails.length);
            for (uint256 t = 0; t < market.takenSails.length; ++t) {
                before.takenHolderWrapped[i][t] = IERC20(a.wrappedCollateral).balanceOf(market.takenSails[t].holder);
            }
        }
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

    // Each beneficiary is paid, on the redeeming market's minter, what that minter redeems for their tokens, and nobody
    // on the anchor's other market.
    function test_paysEachBeneficiaryWhatItsMinterRedeems() public {
        (EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input, Before memory before) = _paidOut();

        address[] memory beneficiaries = _beneficiaries();
        assertEq(input.markets[0].payments.length, beneficiaries.length, "the redeeming market's payments");
        for (uint256 b = 0; b < beneficiaries.length; ++b) {
            assertGt(_paidTo(input.markets[0], beneficiaries[b]), 0, "a beneficiary is paid");
        }
        for (uint256 i = 1; i < input.markets.length; ++i) {
            assertEq(input.markets[i].payments.length, 0, "another market's payments");
        }
        MarketAddresses memory redeeming = run.marketAddresses(input.markets[0].market);
        for (uint256 p = 0; p < input.markets[0].payments.length; ++p) {
            assertEq(
                IERC20(redeeming.wrappedCollateral).balanceOf(input.markets[0].payments[p].receiver) -
                    before.receiverWrapped[0][p],
                input.markets[0].payments[p].amount,
                "what its minter redeems"
            );
        }
    }

    // Everything the anchor's minters and pools held of each market's wrapped collateral, less the payments and the
    // refunds of the holdings taken, goes to the multisig, and they hold none after.
    function test_paysTheExcessToTheMultisig() public {
        (EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input, Before memory before) = _paidOut();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            uint256 paidOut;
            for (uint256 p = 0; p < input.markets[i].payments.length; ++p) {
                paidOut += input.markets[i].payments[p].amount;
            }
            for (uint256 t = 0; t < input.markets[i].takenSails.length; ++t) {
                paidOut += input.markets[i].takenSails[t].refund;
            }
            // signed: a refund larger than what the market held leaves the multisig with less than before
            assertEq(
                int256(IERC20(a.wrappedCollateral).balanceOf(run.owner())) - int256(before.ownerWrapped[i]),
                int256(before.contractsWrapped[i]) - int256(paidOut),
                "the multisig's gain"
            );
            assertEq(_wrappedHeld(input, a.wrappedCollateral), 0, "the minters and pools hold none");
        }
    }

    // Each holder whose leveraged token the batch takes is refunded what the emptying lists, in the market's wrapped
    // collateral.
    function test_refundsEachHoldingTaken() public {
        (EmptyMarketsForSecondGenesis.AnchorEmptyingInput memory input, Before memory before) = _paidOut();

        for (uint256 i = 0; i < input.markets.length; ++i) {
            MarketAddresses memory a = run.marketAddresses(input.markets[i].market);
            for (uint256 t = 0; t < input.markets[i].takenSails.length; ++t) {
                TakenSail memory taken = input.markets[i].takenSails[t];
                assertEq(
                    IERC20(a.wrappedCollateral).balanceOf(taken.holder) - before.takenHolderWrapped[i][t],
                    taken.refund,
                    "the holder's refund"
                );
            }
        }
    }
}

/// @title GoldEmptiedChecks
/// @notice GOLD's markets after their batch, which takes the GOLD::fxUSD leveraged token held in a wallet.
abstract contract GoldEmptiedChecks is AnchorEmptiedChecks {
    function _anchor() internal pure override returns (string memory) {
        return "GOLD";
    }
}

/// @title GoldPaymentChecks
/// @notice What GOLD's batch pays: the genesis depositor and the two floor holders on GOLD::stETH's minter, and the
///         refund for the GOLD::fxUSD leveraged token it takes from a wallet.
abstract contract GoldPaymentChecks is GoldEmptiedChecks, AnchorPaymentChecks {
    function _beneficiaries() internal pure override returns (address[] memory beneficiaries) {
        beneficiaries = new address[](3);
        beneficiaries[0] = UNCLAIMED_GENESIS_DEPOSITOR;
        beneficiaries[1] = FLOOR_HOLDER_1A91;
        beneficiaries[2] = SAIL_WALLET;
    }
}

/// @title SilverEmptiedChecks
/// @notice SILVER's markets after their batch, which takes nothing.
abstract contract SilverEmptiedChecks is AnchorEmptiedChecks {
    function _anchor() internal pure override returns (string memory) {
        return "SILVER";
    }
}

/// @title SilverPaymentChecks
/// @notice What SILVER's batch pays: the genesis depositor and the two floor holders on SILVER::stETH's minter.
abstract contract SilverPaymentChecks is SilverEmptiedChecks, AnchorPaymentChecks {
    function _beneficiaries() internal pure override returns (address[] memory beneficiaries) {
        beneficiaries = new address[](3);
        beneficiaries[0] = UNCLAIMED_GENESIS_DEPOSITOR;
        beneficiaries[1] = FLOOR_HOLDER_1A91;
        beneficiaries[2] = FLOOR_HOLDER_B9AB;
    }
}

/// @title GoldEmptyingBuildChecks
/// @notice What GOLD's batch is built from, read before it runs: the build refuses without the take while the wallet
///         holds its GOLD::fxUSD leveraged token, and the refund the take lists is the collateral the genesis put
///         behind that holding.
abstract contract GoldEmptyingBuildChecks is EmptyMarketsForSecondGenesisChecks {
    function _anchor() internal pure override returns (string memory) {
        return "GOLD";
    }

    // Without the take, GOLD's batch is not built while GOLD::fxUSD leveraged is held in a wallet: its minter could not
    // burn it, and would refuse to finish emptying.
    function test_withoutTheTake_refusesWhileASailIsHeldOutside() public {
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

    // The refund is the collateral the GOLD::fxUSD genesis put behind the leveraged the wallet holds: the holding times
    // the genesis's leveraged half over the leveraged it minted, read from its records. The genesis records its
    // collateral at the end as its total shares, and mints the leveraged with what is left after halving it. It keeps
    // these totals with no view, so they are read from its namespace. The totals are fixed since the genesis ended, and
    // the holding since the wallet claimed it, so any block after both and before the batch reads the same.
    function test_theRefund_isTheCollateralTheGenesisPutBehindTheSail() public {
        (Config_MinterMarket[] memory markets, , ) = goldMarkets();
        address genesis = run.genesisAddress(markets[1]);
        address sail = run.marketAddresses(markets[1]).leveraged;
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
