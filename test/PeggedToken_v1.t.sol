// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

import {BaoTest} from "@bao-test/BaoTest.sol";
import {MockERC20} from "@bao-test/mocks/MockERC20.sol";
import {IHarborOwnable} from "@bao/interfaces/IHarborOwnable.sol";
import {IToken} from "@bao/interfaces/IToken.sol";
import {IMintable} from "@bao/interfaces/IMintable.sol";
import {IBurnableFrom} from "@bao/interfaces/IBurnableFrom.sol";

import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {ConfigPeg} from "@harbor-script/config/pegs/ConfigPeg.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {ethMintersConfig} from "@harbor-script/src/Deploy_ETH_Minter.sol";
import {usdMintersConfig} from "@harbor-script/src/Deploy_USD_Minter.sol";
import {HarborDeployRun} from "@harbor-test/HarborDeployRun.sol";
import {MockPeggedTokenMarket} from "@harbor-test/mocks/MockPeggedTokenMarket.sol";

/// @notice A pegged token deployed by the deploy script, its markets at their predicted minter addresses.
abstract contract PeggedTokenSetUp is BaoTest {
    HarborDeployRun internal run;
    address internal token;
    /// @dev The markets, in the order of the token's list, each a `MockPeggedTokenMarket`.
    address[] internal marketAt;
    /// @dev Each market's wrapped collateral, a `MockERC20`, by the market's position.
    address[] internal wrappedAt;

    address internal holder = makeAddr("holder");
    address internal receiver = makeAddr("receiver");
    address internal stranger = makeAddr("stranger");

    /// @dev Deploys `peg`'s pegged token with `markets` as its markets, then puts a mock market at each predicted
    ///      minter address, after the deploy, as production's minters arrive after the token.
    function _deploy(ConfigPeg peg, Config_MinterMarket[] memory markets) internal {
        createSelectFork("mainnet");
        run = new HarborDeployRun(
            HARBOR_MULTISIG,
            makeAddr("treasury"),
            "test_pegged",
            "mainnet",
            HarborDeployRun.Cut.Minter
        );
        run.ensureFactory();
        run.deploy(peg, markets, true, new Config_MinterMarket[](0));
        token = run.peggedTokenAddress(peg.key());

        for (uint256 i = 0; i < markets.length; i++) {
            address market = run.minterAddress(markets[i]);
            address wrapped = address(new MockERC20("wrapped", "W", 18));
            vm.etch(market, address(new MockPeggedTokenMarket(token, wrapped)).code);
            MockPeggedTokenMarket(market).setPrice(1 ether);
            MockPeggedTokenMarket(market).setWrappedPerPegged(1 ether);
            marketAt.push(market);
            wrappedAt.push(wrapped);
        }
    }

    function _zeroMinimums() internal view returns (uint256[] memory minimums) {
        minimums = new uint256[](marketAt.length);
    }
}

/// @notice The list of markets, the brake, and each market's count, on a token deployed with no markets.
contract PeggedToken_v1_MarketsTest is PeggedTokenSetUp {
    address internal marketA = makeAddr("marketA");
    address internal marketB = makeAddr("marketB");
    address internal marketC = makeAddr("marketC");

    function setUp() public {
        (ConfigPeg peg, ) = ethMintersConfig();
        _deploy(peg, new Config_MinterMarket[](0));
    }

    function _add(address market) internal {
        vm.startPrank(HARBOR_MULTISIG);
        IPeggedToken_v1(token).addMarket(market);
        vm.stopPrank();
    }

    function _mintAs(address market, address to, uint256 amount) internal {
        vm.startPrank(market);
        IMintable(token).mint(to, amount);
        vm.stopPrank();
    }

    /// The list starts empty, takes each market once in the order it was added, and allows each one's minting.
    function test_addMarket_listsTheMarketOnce() public {
        assertEq(IPeggedToken_v1(token).markets().length, 0, "no markets to start with");

        vm.expectEmit(true, false, false, true, token);
        emit IPeggedToken_v1.MarketAdded(marketA);
        vm.expectEmit(true, false, false, true, token);
        emit IPeggedToken_v1.MarketMintingSet(marketA, true);
        _add(marketA);
        address[] memory one = IPeggedToken_v1(token).markets();
        assertEq(one.length, 1, "one market");
        assertEq(one[0], marketA, "the first");

        _add(marketB);
        _add(marketC);
        address[] memory three = IPeggedToken_v1(token).markets();
        assertEq(three.length, 3, "three markets");
        assertEq(three[0], marketA, "in the order added: A");
        assertEq(three[1], marketB, "B");
        assertEq(three[2], marketC, "C");
        (bool listed, bool mints, uint256 minted) = IPeggedToken_v1(token).marketOf(marketC);
        assertTrue(listed, "listed");
        assertTrue(mints, "may mint");
        assertEq(minted, 0, "nothing minted");

        vm.startPrank(HARBOR_MULTISIG);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.MarketAlreadyListed.selector, marketB));
        IPeggedToken_v1(token).addMarket(marketB);
        vm.stopPrank();
    }

    /// Only the owner adds a market.
    function test_addMarket_revertsForANonOwner() public {
        vm.startPrank(stranger);
        vm.expectRevert(IHarborOwnable.Unauthorized.selector);
        IPeggedToken_v1(token).addMarket(marketA);
        vm.stopPrank();
    }

    /// The list only grows, so a zero address would stay on it for good: it is refused.
    function test_addMarket_revertsForTheZeroAddress() public {
        vm.startPrank(HARBOR_MULTISIG);
        vm.expectRevert(IToken.ZeroAddress.selector);
        IPeggedToken_v1(token).addMarket(address(0));
        vm.stopPrank();
    }

    /// A stopped market cannot mint but stays listed and still burns; resumed, it mints again.
    function test_setMarketMinting_stopsAndResumesMints() public {
        _add(marketA);
        _mintAs(marketA, holder, 10 ether);

        vm.startPrank(HARBOR_MULTISIG);
        vm.expectEmit(true, false, false, true, token);
        emit IPeggedToken_v1.MarketMintingSet(marketA, false);
        IPeggedToken_v1(token).setMarketMinting(marketA, false);
        vm.stopPrank();

        vm.startPrank(marketA);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.MarketNotMinting.selector, marketA));
        IMintable(token).mint(holder, 1 ether);
        vm.stopPrank();
        assertEq(IPeggedToken_v1(token).markets()[0], marketA, "still listed");

        vm.startPrank(holder);
        IERC20(token).approve(marketA, 4 ether);
        vm.stopPrank();
        vm.startPrank(marketA);
        IBurnableFrom(token).burnFrom(holder, 4 ether);
        vm.stopPrank();
        assertEq(IPeggedToken_v1(token).mintedBy(marketA), 6 ether, "still burns");

        vm.startPrank(HARBOR_MULTISIG);
        IPeggedToken_v1(token).setMarketMinting(marketA, true);
        vm.stopPrank();
        _mintAs(marketA, holder, 1 ether);
        assertEq(IPeggedToken_v1(token).mintedBy(marketA), 7 ether, "mints again");
    }

    /// The brake applies only to a listed market.
    function test_setMarketMinting_revertsForAnAddressNotListed() public {
        vm.startPrank(HARBOR_MULTISIG);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.MarketNotListed.selector, marketA));
        IPeggedToken_v1(token).setMarketMinting(marketA, false);
        vm.stopPrank();
    }

    /// Only the owner applies the brake.
    function test_setMarketMinting_revertsForANonOwner() public {
        _add(marketA);
        vm.startPrank(stranger);
        vm.expectRevert(IHarborOwnable.Unauthorized.selector);
        IPeggedToken_v1(token).setMarketMinting(marketA, false);
        vm.stopPrank();
    }

    /// Only a listed market mints.
    function test_mint_revertsForAnAddressNotListed() public {
        vm.startPrank(stranger);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.MarketNotMinting.selector, stranger));
        IMintable(token).mint(holder, 1 ether);
        vm.stopPrank();
    }

    /// Only a listed market burns.
    function test_burnFrom_revertsForAnAddressNotListed() public {
        vm.startPrank(stranger);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.MarketNotListed.selector, stranger));
        IBurnableFrom(token).burnFrom(holder, 1 ether);
        vm.stopPrank();
    }

    /// Each mint and burn moves the count of the market that made it, by its amount, and the counts sum to the supply.
    function test_mintsAndBurns_moveTheMarketsCount() public {
        _add(marketA);
        _add(marketB);
        _add(marketC);
        _mintAs(marketA, holder, 10 ether);
        _mintAs(marketB, holder, 20 ether);
        _mintAs(marketB, stranger, 5 ether);

        vm.startPrank(holder);
        IERC20(token).approve(marketB, 8 ether);
        vm.stopPrank();
        vm.startPrank(marketB);
        IBurnableFrom(token).burnFrom(holder, 8 ether);
        vm.stopPrank();

        assertEq(IPeggedToken_v1(token).mintedBy(marketA), 10 ether, "A");
        assertEq(IPeggedToken_v1(token).mintedBy(marketB), 17 ether, "B: 25 minted, 8 burned");
        assertEq(IPeggedToken_v1(token).mintedBy(marketC), 0, "C");
        assertEq(IERC20(token).totalSupply(), 27 ether, "the counts sum to the supply");
        assertEq(IERC20(token).balanceOf(holder), 22 ether, "the burn came from the holder");
    }

    /// A market burns no more than its count, even with the tokens and the allowance to burn more.
    function test_burnFrom_revertsBeyondTheMarketsCount() public {
        _add(marketA);
        _add(marketB);
        _mintAs(marketA, holder, 10 ether);
        vm.startPrank(holder);
        IERC20(token).approve(marketA, type(uint256).max);
        IERC20(token).approve(marketB, type(uint256).max);
        vm.stopPrank();

        vm.startPrank(marketB);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.BurnExceedsMinted.selector, marketB, 0, 1));
        IBurnableFrom(token).burnFrom(holder, 1);
        vm.stopPrank();

        vm.startPrank(marketA);
        vm.expectRevert(
            abi.encodeWithSelector(IPeggedToken_v1.BurnExceedsMinted.selector, marketA, 10 ether, 10 ether + 1)
        );
        IBurnableFrom(token).burnFrom(holder, 10 ether + 1);
        vm.stopPrank();
    }

    /// A market burns a holder's tokens only within the holder's allowance to it.
    function test_burnFrom_spendsTheAllowance() public {
        _add(marketA);
        _mintAs(marketA, holder, 10 ether);
        vm.startPrank(marketA);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, marketA, 0, 1 ether));
        IBurnableFrom(token).burnFrom(holder, 1 ether);
        vm.stopPrank();
    }

    /// With nothing minted the fair value is 1, whatever is listed.
    function test_fairValue_isOneWithNothingMinted() public {
        assertEq(IPeggedToken_v1(token).fairValue(), 1 ether, "no markets");
        _add(marketA);
        assertEq(IPeggedToken_v1(token).fairValue(), 1 ether, "a market with nothing minted");
    }

    /// With no markets there is nothing to redeem: the caller's whole balance is nothing.
    function test_redeemForCollateral_withNoMarkets_hasNothingToRedeem() public {
        uint256[] memory minimums = new uint256[](0);
        vm.startPrank(holder);
        vm.expectRevert(abi.encodeWithSelector(IToken.ZeroInputBalance.selector, token));
        IPeggedToken_v1(token).redeemForCollateral(type(uint256).max, receiver, minimums);
        vm.stopPrank();
        assertEq(IPeggedToken_v1(token).previewRedeemForCollateral(1 ether).length, 0, "nothing to preview");
    }

    /// A token deployed new, with no markets yet, can be given an empty list: nothing is listed.
    function test_initializeMarkets_listsNothingForAnAnchorWithNoSupply() public {
        vm.startPrank(HARBOR_MULTISIG);
        IPeggedToken_v1(token).initializeMarkets(new address[](0));
        vm.stopPrank();
        assertEq(IPeggedToken_v1(token).markets().length, 0, "nothing listed");
    }

    /// Only the owner lists a deployed token's markets.
    function test_initializeMarkets_revertsForANonOwner() public {
        vm.startPrank(stranger);
        vm.expectRevert(IHarborOwnable.Unauthorized.selector);
        IPeggedToken_v1(token).initializeMarkets(new address[](0));
        vm.stopPrank();
    }

    /// A token that lists markets already cannot have its list written again.
    function test_initializeMarkets_revertsOnATokenWithMarkets() public {
        _add(marketA);
        vm.startPrank(HARBOR_MULTISIG);
        vm.expectRevert(IPeggedToken_v1.MarketsAlreadyListed.selector);
        IPeggedToken_v1(token).initializeMarkets(new address[](0));
        vm.stopPrank();
    }

    /// The list is written once: a second call is refused by the initializer's version.
    function test_initializeMarkets_runsOnce() public {
        vm.startPrank(HARBOR_MULTISIG);
        IPeggedToken_v1(token).initializeMarkets(new address[](0));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        IPeggedToken_v1(token).initializeMarkets(new address[](0));
        vm.stopPrank();
    }
}

/// @notice Redemption, its preview and the fair value, over the USD peg's four markets. The holder holds what the
///         first three minted: 100, 200 and 300. The fourth has minted nothing.
contract PeggedToken_v1_RedemptionTest is PeggedTokenSetUp {
    Config_MinterMarket[] internal configs;

    function setUp() public {
        (ConfigPeg peg, Config_MinterMarket[] memory markets) = usdMintersConfig();
        for (uint256 i = 0; i < markets.length; i++) {
            configs.push(markets[i]);
        }
        _deploy(peg, markets);
        MockPeggedTokenMarket(marketAt[0]).mintPegged(holder, 100 ether);
        MockPeggedTokenMarket(marketAt[1]).mintPegged(holder, 200 ether);
        MockPeggedTokenMarket(marketAt[2]).mintPegged(holder, 300 ether);
    }

    function _redeem(uint256 amount, uint256[] memory minimums) internal returns (uint256[] memory paid) {
        vm.startPrank(holder);
        paid = IPeggedToken_v1(token).redeemForCollateral(amount, receiver, minimums);
        vm.stopPrank();
    }

    /// The deploy lists each market of the peg at its predicted minter address, in order, each allowed to mint.
    function test_theDeployListsEachMarketsPredictedMinter() public {
        address[] memory listed = IPeggedToken_v1(token).markets();
        assertEq(listed.length, configs.length, "every market");
        for (uint256 i = 0; i < configs.length; i++) {
            assertEq(listed[i], run.minterAddress(configs[i]), "at its predicted minter address");
            (, bool mints, ) = IPeggedToken_v1(token).marketOf(listed[i]);
            assertTrue(mints, "allowed to mint");
        }
    }

    /// A redemption is split by count: 60 of 600 is 10, 20 and 30, and nothing of the market with nothing minted.
    ///         Each market burns its part and pays its own collateral.
    function test_redeemForCollateral_splitsByCount() public {
        MockPeggedTokenMarket(marketAt[1]).setWrappedPerPegged(0.8 ether);
        uint256[] memory parts = new uint256[](4);
        (parts[0], parts[1], parts[2]) = (10 ether, 20 ether, 30 ether);
        uint256[] memory expectedPaid = new uint256[](4);
        (expectedPaid[0], expectedPaid[1], expectedPaid[2]) = (10 ether, 16 ether, 30 ether);

        vm.expectEmit(true, true, false, true, token);
        emit IPeggedToken_v1.RedeemedForCollateral(holder, receiver, 60 ether, parts, expectedPaid);
        uint256[] memory paid = _redeem(60 ether, _zeroMinimums());

        for (uint256 i = 0; i < 4; i++) {
            assertEq(paid[i], expectedPaid[i], "paid by each market");
            assertEq(IERC20(wrappedAt[i]).balanceOf(receiver), expectedPaid[i], "to the receiver");
        }
        assertEq(IPeggedToken_v1(token).mintedBy(marketAt[0]), 90 ether, "count 0");
        assertEq(IPeggedToken_v1(token).mintedBy(marketAt[1]), 180 ether, "count 1");
        assertEq(IPeggedToken_v1(token).mintedBy(marketAt[2]), 270 ether, "count 2");
        assertEq(IERC20(token).balanceOf(holder), 540 ether, "the holder's tokens");
        assertEq(IERC20(token).totalSupply(), 540 ether, "burned");
        assertEq(IERC20(token).balanceOf(token), 0, "nothing left with the token");
    }

    /// The parts sum to the amount, each is within a wei of its exact share, and none exceeds its market's count.
    function testFuzz_redeemForCollateral_parts(uint256 a, uint256 b, uint256 c, uint256 amount) public {
        // a fresh holder, so the counts are the fuzzed ones alone
        address fuzzed = makeAddr("fuzzed");
        uint256[3] memory counts = [bound(a, 0, 1e30), bound(b, 0, 1e30), bound(c, 1, 1e30)];
        for (uint256 i = 0; i < 3; i++) {
            if (counts[i] > 0) {
                MockPeggedTokenMarket(marketAt[i]).mintPegged(fuzzed, counts[i]);
            }
        }
        uint256 supply = IERC20(token).totalSupply();
        uint256[3] memory before;
        for (uint256 i = 0; i < 3; i++) {
            before[i] = IPeggedToken_v1(token).mintedBy(marketAt[i]);
        }
        amount = bound(amount, 1, IERC20(token).balanceOf(fuzzed));

        vm.startPrank(fuzzed);
        IPeggedToken_v1(token).redeemForCollateral(amount, receiver, _zeroMinimums());
        vm.stopPrank();

        uint256 sum;
        for (uint256 i = 0; i < 3; i++) {
            uint256 part = before[i] - IPeggedToken_v1(token).mintedBy(marketAt[i]);
            sum += part;
            assertLe(part, before[i], "no part exceeds its count");
            // |part - amount * before / supply| < 1, without division
            assertLt(part * supply, amount * before[i] + supply, "within a wei above");
            assertLt(amount * before[i], part * supply + supply, "within a wei below");
        }
        assertEq(sum, amount, "the parts sum to the amount");
    }

    /// A market with nothing minted has no part and is not called: its mock reverts if it is.
    function test_redeemForCollateral_skipsAMarketWithNothingMinted() public {
        MockPeggedTokenMarket(marketAt[3]).setMode(MockPeggedTokenMarket.Mode.Reverts);
        uint256[] memory paid = _redeem(60 ether, _zeroMinimums());
        assertEq(paid[3], 0, "nothing from the market with nothing minted");
    }

    /// One minimum per listed market, or the call reverts.
    function test_redeemForCollateral_revertsWhenTheMinimumsDoNotMatchTheList() public {
        uint256[] memory three = new uint256[](3);
        vm.startPrank(holder);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.MinimumsDoNotMatchMarkets.selector, 3, 4));
        IPeggedToken_v1(token).redeemForCollateral(60 ether, receiver, three);
        vm.stopPrank();
    }

    /// A market that would pay less than its minimum reverts the whole redemption, with the Minter's own error.
    function test_redeemForCollateral_revertsWhenAMarketPaysLessThanItsMinimum() public {
        uint256[] memory minimums = _zeroMinimums();
        minimums[1] = 20 ether + 1;
        vm.startPrank(holder);
        vm.expectRevert(
            abi.encodeWithSelector(IMinter_v3.ReturnInsufficientAmount.selector, wrappedAt[1], 20 ether, 20 ether + 1)
        );
        IPeggedToken_v1(token).redeemForCollateral(60 ether, receiver, minimums);
        vm.stopPrank();
    }

    /// A market with no part pays nothing, so a minimum for it reverts the redemption.
    function test_redeemForCollateral_revertsWhenASkippedMarketHasAMinimum() public {
        uint256[] memory minimums = _zeroMinimums();
        minimums[3] = 1;
        vm.startPrank(holder);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.MarketPaysLessThanMinimum.selector, marketAt[3], 0, 1));
        IPeggedToken_v1(token).redeemForCollateral(60 ether, receiver, minimums);
        vm.stopPrank();
    }

    /// A part its market pays nothing for is burned, while the other markets pay theirs.
    function test_redeemForCollateral_burnsAPartPaidNothing_whileAnotherPays() public {
        MockPeggedTokenMarket(marketAt[1]).setMode(MockPeggedTokenMarket.Mode.PaysNothing);
        uint256[] memory paid = _redeem(60 ether, _zeroMinimums());
        assertEq(paid[1], 0, "the market paid nothing");
        assertEq(IPeggedToken_v1(token).mintedBy(marketAt[1]), 180 ether, "and its part was burned");
        assertEq(paid[0] + paid[2], 40 ether, "the others paid");
        assertEq(IERC20(token).totalSupply(), 540 ether, "the whole amount was burned");
    }

    /// A redemption no market would pay anything for reverts.
    function test_redeemForCollateral_revertsWhenNoMarketPays() public {
        for (uint256 i = 0; i < 3; i++) {
            MockPeggedTokenMarket(marketAt[i]).setMode(MockPeggedTokenMarket.Mode.PaysNothing);
        }
        uint256[] memory minimums = _zeroMinimums();
        vm.startPrank(holder);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.RedemptionPaysNothing.selector, 60 ether));
        IPeggedToken_v1(token).redeemForCollateral(60 ether, receiver, minimums);
        vm.stopPrank();
    }

    /// A market that cannot price its part reverts the whole redemption, and its revert passes up unchanged.
    function test_redeemForCollateral_revertsWhenAMarketCannotPrice() public {
        MockPeggedTokenMarket(marketAt[1]).setMode(MockPeggedTokenMarket.Mode.Reverts);
        uint256[] memory minimums = _zeroMinimums();
        vm.startPrank(holder);
        vm.expectRevert(MockPeggedTokenMarket.MockPriceSourceFailed.selector);
        IPeggedToken_v1(token).redeemForCollateral(60 ether, receiver, minimums);
        vm.stopPrank();
    }

    /// A market that burns less than its part leaves tokens with the token, and the redemption reverts.
    function test_redeemForCollateral_revertsWhenAPartIsNotBurned() public {
        MockPeggedTokenMarket(marketAt[0]).setMode(MockPeggedTokenMarket.Mode.BurnsLess);
        uint256[] memory minimums = _zeroMinimums();
        vm.startPrank(holder);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.PartNotBurned.selector, 0, 1));
        IPeggedToken_v1(token).redeemForCollateral(60 ether, receiver, minimums);
        vm.stopPrank();
    }

    /// `type(uint256).max` redeems the caller's whole balance.
    function test_redeemForCollateral_maxMeansTheCallersBalance() public {
        _redeem(type(uint256).max, _zeroMinimums());
        assertEq(IERC20(token).balanceOf(holder), 0, "the whole balance");
        assertEq(IERC20(token).totalSupply(), 0, "all of it burned");
        assertEq(IERC20(wrappedAt[2]).balanceOf(receiver), 300 ether, "each market paid its whole count");
    }

    /// The preview reports what the redemption pays.
    function test_previewRedeemForCollateral_matchesTheRedemption() public {
        MockPeggedTokenMarket(marketAt[1]).setWrappedPerPegged(0.8 ether);
        uint256[] memory previewed = IPeggedToken_v1(token).previewRedeemForCollateral(60 ether);
        uint256[] memory paid = _redeem(60 ether, _zeroMinimums());
        assertEq(previewed.length, paid.length, "one amount per market");
        for (uint256 i = 0; i < paid.length; i++) {
            assertEq(previewed[i], paid[i], "each market's amount");
        }
    }

    /// The fair value is the markets' prices weighted by their counts, rounded down.
    function test_fairValue_isTheCountWeightedAverageOfThePrices() public {
        MockPeggedTokenMarket(marketAt[1]).setPrice(0.8 ether);
        uint256 supply = IERC20(token).totalSupply();
        uint256 expected = (100 ether * 1 ether + 200 ether * 0.8 ether + 300 ether * 1 ether) / supply;
        assertEq(IPeggedToken_v1(token).fairValue(), expected, "(100 + 160 + 300) / 600");
    }

    /// A market with nothing minted is not read for the fair value: its mock reverts if it is.
    function test_fairValue_ignoresAMarketWithNothingMinted() public {
        MockPeggedTokenMarket(marketAt[3]).setMode(MockPeggedTokenMarket.Mode.Reverts);
        assertEq(IPeggedToken_v1(token).fairValue(), 1 ether, "every market with a count is at 1");
    }

    /// A market with a count that cannot be priced makes the fair value revert, with its own revert.
    function test_fairValue_revertsWhenAMarketWithACountCannotBePriced() public {
        MockPeggedTokenMarket(marketAt[2]).setMode(MockPeggedTokenMarket.Mode.Reverts);
        vm.expectRevert(MockPeggedTokenMarket.MockPriceSourceFailed.selector);
        IPeggedToken_v1(token).fairValue();
    }
}

/// @notice The ETH peg's one market: a redemption is that market's alone.
contract PeggedToken_v1_OneMarketTest is PeggedTokenSetUp {
    function setUp() public {
        (ConfigPeg peg, Config_MinterMarket[] memory markets) = ethMintersConfig();
        _deploy(peg, markets);
        MockPeggedTokenMarket(marketAt[0]).mintPegged(holder, 50 ether);
    }

    /// The one market redeems the whole amount, and its price is the fair value.
    function test_redeemForCollateral_withOneMarket_isThatMarketsAlone() public {
        MockPeggedTokenMarket(marketAt[0]).setPrice(0.9 ether);
        assertEq(IPeggedToken_v1(token).fairValue(), 0.9 ether, "its price");
        vm.startPrank(holder);
        uint256[] memory paid = IPeggedToken_v1(token).redeemForCollateral(20 ether, receiver, _zeroMinimums());
        vm.stopPrank();
        assertEq(paid.length, 1, "one market");
        assertEq(paid[0], 20 ether, "the whole amount");
        assertEq(IPeggedToken_v1(token).mintedBy(marketAt[0]), 30 ether, "its count");
    }
}
