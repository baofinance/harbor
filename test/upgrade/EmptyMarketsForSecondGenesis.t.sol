// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {EmptyMarketsForSecondGenesis, TakenSail} from "@harbor-script/src/EmptyMarketsForSecondGenesis.sol";
import {
    goldMarkets,
    SAIL_WALLET,
    SAIL_WALLET_REFUND,
    UNCLAIMED_GENESIS_DEPOSITOR
} from "@harbor-script/src/GoldSilverMarkets.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {
    AnchorEmptiedChecks,
    EmptyMarketsForSecondGenesisChecks
} from "@harbor-script/verify/gold-silver-emptying/EmptyMarketsForSecondGenesisChecks.sol";

/// @title AnchorPaymentChecks
/// @notice What an anchor's emptying pays, measured by the balances its execution changes: each beneficiary paid what
///         its market's own Minter_v2 redeems for its tokens, the rest with the multisig, and each holding taken
///         refunded.
/// @dev For CI, where the batch runs in memory on a fork at a pinned block, so nothing else moves a balance between
///      the reads before and after it. The batch's check on a node reads the transfers its execution logged instead
///      (script/verify/gold-silver-emptying/).
abstract contract AnchorPaymentChecks is AnchorEmptiedChecks {
    /// @dev The holders of the pool floors, from the capture. The third holder of GOLD's floors is `SAIL_WALLET`.
    address internal constant FLOOR_HOLDER_1A91 = 0x1a9152528AEFbcD9E5df4E0770f4F510e7056913;
    address internal constant FLOOR_HOLDER_B9AB = 0xb9ab9578a34a05c86124c399735fdE44dEc80E7F;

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

/// @title EmptyMarketsForSecondGenesisGoldTest
/// @notice GOLD's markets after their batch, executed on a fork of mainnet at
///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, and what it pays.
contract EmptyMarketsForSecondGenesisGoldTest is GoldPaymentChecks {}

/// @title EmptyMarketsForSecondGenesisSilverTest
/// @notice SILVER's markets after their batch, executed on a fork of mainnet at
///         `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`, and what it pays.
contract EmptyMarketsForSecondGenesisSilverTest is SilverPaymentChecks {}

/// @title EmptyMarketsForSecondGenesisGoldBuildTest
/// @notice What GOLD's batch is built from, on a fork of mainnet at `GOLD_SILVER_BEFORE_EMPTYING_FOR_SECOND_GENESIS`.
contract EmptyMarketsForSecondGenesisGoldBuildTest is GoldEmptyingBuildChecks {}
