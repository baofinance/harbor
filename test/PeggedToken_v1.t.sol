// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {BaoForkTest} from "@bao-test/BaoForkTest.sol";
import {HarborForkBlocks} from "@harbor-script/HarborForkBlocks.sol";
import {MockERC20} from "@bao-test/mocks/MockERC20.sol";
import {IHarborOwnable} from "@bao/interfaces/IHarborOwnable.sol";
import {IToken} from "@bao/interfaces/IToken.sol";
import {IMintable} from "@bao/interfaces/IMintable.sol";
import {IBurnableFrom} from "@bao/interfaces/IBurnableFrom.sol";

import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IPeggedTokenMarket_v1} from "@harbor/interfaces/IPeggedTokenMarket_v1.sol";
import {PeggedToken_v1} from "@harbor/minter/PeggedToken_v1.sol";
import {ConfigPeg} from "@harbor-script/config/pegs/ConfigPeg.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {ethMintersConfig} from "@harbor-script/src/Deploy_ETH_Minter.sol";
import {usdMintersConfig} from "@harbor-script/src/Deploy_USD_Minter.sol";
import {HarborTestDeployRun} from "@harbor-test/HarborTestDeployRun.sol";
import {MockPeggedTokenMarket} from "@harbor-test/mocks/MockPeggedTokenMarket.sol";

/// @notice A pegged token deployed by the deploy script, its markets at their predicted minter addresses.
abstract contract PeggedTokenSetUp is BaoForkTest, HarborForkBlocks {
    HarborTestDeployRun internal run;
    address internal token;
    /// @dev The markets, in the order of the token's list, each a `MockPeggedTokenMarket`.
    address[] internal marketAt;
    /// @dev Each market's wrapped collateral, a `MockERC20`, by the market's position.
    address[] internal wrappedAt;

    address internal holder = makeAddr("holder");
    address internal receiver = makeAddr("receiver");
    address internal stranger = makeAddr("stranger");
    /// @dev Uniswap's Permit2, at the address it has on every chain.
    address internal constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;

    /// @dev Deploys `peg`'s pegged token with `markets` as its markets, then puts a mock market at each predicted
    ///      minter address, after the deploy, as production's minters arrive after the token.
    function _deploy(ConfigPeg peg, Config_MinterMarket[] memory markets) internal {
        createSelectFork("mainnet", SHARED_FORK_BLOCK);
        run = new HarborTestDeployRun(
            HARBOR_MULTISIG,
            makeAddr("treasury"),
            "test_pegged",
            "mainnet",
            HarborTestDeployRun.Cut.Minter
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

    /// With nothing minted the fair value with a caller's price is 1 too, whatever price the caller gives.
    function test_fairValueWithCallerPrice_isOneWithNothingMinted() public {
        _add(marketA);
        vm.startPrank(marketA);
        uint256 fairValue = IPeggedToken_v1(token).fairValueWithCallerPrice(0.5 ether);
        vm.stopPrank();
        assertEq(fairValue, 1 ether, "nothing minted");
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

    /// The anchor token accepts a signed approval (EIP-2612), and each one used moves the signer's nonce (spec §2.1).
    function test_permit_approvesWithASignature() public {
        (address signer, uint256 key) = makeAddrAndKey("signer");
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)"),
                signer,
                stranger,
                3 ether,
                IERC20Permit(token).nonces(signer),
                deadline
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", IERC20Permit(token).DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);

        IERC20Permit(token).permit(signer, stranger, 3 ether, deadline, v, r, s);

        assertEq(IERC20(token).allowance(signer, stranger), 3 ether, "the signed allowance");
        assertEq(IERC20Permit(token).nonces(signer), 1, "the nonce moved");
    }

    /// Permit2 is an ordinary spender: no holder has a standing allowance to it (spec §2.1).
    function test_permit2_hasNoStandingAllowance() public {
        _add(marketA);
        _mintAs(marketA, holder, 1 ether);
        assertEq(IERC20(token).allowance(holder, PERMIT2), 0, "no allowance to Permit2");
    }

    /// The token reports the interfaces it implements.
    function test_supportsInterface_reportsItsInterfaces() public view {
        assertTrue(IERC165(token).supportsInterface(type(IPeggedToken_v1).interfaceId), "IPeggedToken_v1");
        assertTrue(IERC165(token).supportsInterface(type(IERC20).interfaceId), "IERC20");
        assertTrue(IERC165(token).supportsInterface(type(IERC20Metadata).interfaceId), "IERC20Metadata");
        assertTrue(IERC165(token).supportsInterface(type(IERC20Permit).interfaceId), "IERC20Permit");
        assertTrue(IERC165(token).supportsInterface(type(IMintable).interfaceId), "IMintable");
        assertTrue(IERC165(token).supportsInterface(type(IBurnableFrom).interfaceId), "IBurnableFrom");
        assertTrue(IERC165(token).supportsInterface(type(IERC165).interfaceId), "IERC165");
        assertFalse(IERC165(token).supportsInterface(0xffffffff), "not the invalid interface");
    }

    /// Only the owner upgrades the token (spec §3.2), and the token works after the upgrade.
    function test_upgrade_onlyByTheOwner() public {
        address implementation = address(new PeggedToken_v1());
        vm.startPrank(stranger);
        vm.expectRevert(IHarborOwnable.Unauthorized.selector);
        UUPSUpgradeable(token).upgradeToAndCall(implementation, "");
        vm.stopPrank();

        vm.startPrank(HARBOR_MULTISIG);
        UUPSUpgradeable(token).upgradeToAndCall(implementation, "");
        vm.stopPrank();
        _add(marketA);
        _mintAs(marketA, holder, 1 ether);
        assertEq(IPeggedToken_v1(token).mintedBy(marketA), 1 ether, "still mints and counts");
    }

    /// The proxy is initialized once, by the deploy, and the implementation never.
    function test_initialize_runsOnceAndNeverOnTheImplementation() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        PeggedToken_v1(token).initialize(stranger, stranger, "name", "symbol");

        address implementation = address(new PeggedToken_v1());
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        PeggedToken_v1(implementation).initialize(stranger, stranger, "name", "symbol");
    }

    /// A deploy run against a token that already exists adds no market to it: the owner must, and the run reports the
    /// transaction for the owner to make.
    function test_theDeployAddsNoMarketToATokenThatExists() public {
        // a second run with the same salt prefix predicts the same token, which exists already
        HarborTestDeployRun again = new HarborTestDeployRun(
            HARBOR_MULTISIG,
            makeAddr("treasury"),
            "test_pegged",
            "mainnet",
            HarborTestDeployRun.Cut.Minter
        );
        again.ensureFactory();
        (ConfigPeg peg, Config_MinterMarket[] memory markets) = ethMintersConfig();
        assertEq(again.peggedTokenAddress(peg.key()), token, "the same token");
        again.deploy(peg, markets, true, new Config_MinterMarket[](0));
        assertEq(IPeggedToken_v1(token).markets().length, 0, "nothing added by the run");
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

    /// The fair value is 1 while no market with a count is below the peg, and below 1 once one is (spec §2.4, US-5).
    function test_fairValue_isOneUntilAMarketIsBelowThePeg() public {
        assertEq(IPeggedToken_v1(token).fairValue(), 1 ether, "every market at the peg");
        MockPeggedTokenMarket(marketAt[3]).setPrice(0.5 ether);
        assertEq(
            IPeggedToken_v1(token).fairValue(),
            1 ether,
            "a market below the peg with nothing minted counts for nothing"
        );
        MockPeggedTokenMarket(marketAt[0]).setPrice(1 ether - 1);
        assertLt(IPeggedToken_v1(token).fairValue(), 1 ether, "a market with a count a wei below the peg");
    }

    /// For a listed caller the fair value takes the caller's own price as given and asks every other market with a
    /// count for its own: the caller is not called back.
    function test_fairValueWithCallerPrice_takesTheCallersPriceAndAsksTheOthers() public {
        MockPeggedTokenMarket(marketAt[1]).setPrice(0.8 ether);
        uint256 supply = IERC20(token).totalSupply();
        uint256 expected = (100 ether * 0.5 ether + 200 ether * 0.8 ether + 300 ether * 1 ether) / supply;
        vm.expectCall(marketAt[0], abi.encodeCall(IPeggedTokenMarket_v1.peggedTokenPrice, ()), 0);
        vm.expectCall(marketAt[1], abi.encodeCall(IPeggedTokenMarket_v1.peggedTokenPrice, ()), 1);
        vm.expectCall(marketAt[2], abi.encodeCall(IPeggedTokenMarket_v1.peggedTokenPrice, ()), 1);

        vm.startPrank(marketAt[0]);
        uint256 fairValue = IPeggedToken_v1(token).fairValueWithCallerPrice(0.5 ether);
        vm.stopPrank();

        assertEq(fairValue, expected, "(50 + 160 + 300) / 600");
    }

    /// Given the price the caller itself reports, the fair value with the caller's price is the fair value.
    function test_fairValueWithCallerPrice_atTheCallersOwnPrice_isTheFairValue() public {
        MockPeggedTokenMarket(marketAt[2]).setPrice(0.7 ether);
        uint256 fairValue = IPeggedToken_v1(token).fairValue();
        assertLt(fairValue, 1 ether, "fixture: the caller's price moves the fair value");

        vm.startPrank(marketAt[2]);
        uint256 withItsPrice = IPeggedToken_v1(token).fairValueWithCallerPrice(0.7 ether);
        vm.stopPrank();

        assertEq(withItsPrice, fairValue, "the same as the fair value");
    }

    /// A caller with nothing minted counts for nothing, so the price it gives is not used.
    function test_fairValueWithCallerPrice_ofACallerWithNothingMinted_ignoresItsPrice() public {
        vm.startPrank(marketAt[3]);
        uint256 fairValue = IPeggedToken_v1(token).fairValueWithCallerPrice(0);
        vm.stopPrank();

        assertEq(fairValue, 1 ether, "every market with a count is at 1");
    }

    /// A caller not on the list is refused by name.
    function test_fairValueWithCallerPrice_refusesACallerNotListed() public {
        vm.startPrank(stranger);
        vm.expectRevert(abi.encodeWithSelector(IPeggedToken_v1.MarketNotListed.selector, stranger));
        IPeggedToken_v1(token).fairValueWithCallerPrice(1 ether);
        vm.stopPrank();
    }

    /// A market whose minting is stopped stays on the list and still redeems its part (spec §2.4).
    function test_redeemForCollateral_reachesAMarketWhoseMintingIsStopped() public {
        vm.startPrank(HARBOR_MULTISIG);
        IPeggedToken_v1(token).setMarketMinting(marketAt[1], false);
        vm.stopPrank();
        uint256[] memory paid = _redeem(60 ether, _zeroMinimums());
        assertEq(paid[1], 20 ether, "its part, paid");
        assertEq(IPeggedToken_v1(token).mintedBy(marketAt[1]), 180 ether, "and burned");
    }

    /// A redemption takes the caller's own tokens: an allowance from a holder lets nobody redeem the holder's tokens,
    /// who must take them first (spec §5.3).
    function test_redeemForCollateral_takesOnlyTheCallersTokens() public {
        vm.startPrank(holder);
        IERC20(token).approve(stranger, type(uint256).max);
        vm.stopPrank();
        uint256[] memory minimums = _zeroMinimums();
        vm.startPrank(stranger);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, stranger, 0, 60 ether));
        IPeggedToken_v1(token).redeemForCollateral(60 ether, receiver, minimums);
        IERC20(token).transferFrom(holder, stranger, 60 ether);
        IPeggedToken_v1(token).redeemForCollateral(60 ether, receiver, minimums);
        vm.stopPrank();
        assertEq(IERC20(token).balanceOf(holder), 540 ether, "the holder's tokens, taken first and then redeemed");
    }

    /// The preview reports a part its market would pay nothing for as nothing, as the redemption pays it.
    function test_previewRedeemForCollateral_reportsAPartPaidNothingAsNothing() public {
        MockPeggedTokenMarket(marketAt[1]).setMode(MockPeggedTokenMarket.Mode.PaysNothing);
        uint256[] memory previewed = IPeggedToken_v1(token).previewRedeemForCollateral(60 ether);
        assertEq(previewed[0], 10 ether, "the first market");
        assertEq(previewed[1], 0, "the market paying nothing");
        assertEq(previewed[2], 30 ether, "the third market");
        assertEq(previewed[3], 0, "the market with nothing minted");
    }

    /// The preview cannot be read while a market with a part cannot be priced: it reverts, as the redemption would.
    function test_previewRedeemForCollateral_revertsWhenAMarketCannotPrice() public {
        MockPeggedTokenMarket(marketAt[2]).setMode(MockPeggedTokenMarket.Mode.Reverts);
        vm.expectRevert(MockPeggedTokenMarket.MockPriceSourceFailed.selector);
        IPeggedToken_v1(token).previewRedeemForCollateral(60 ether);
    }

    /// Whatever sequence of mints, transfers, burns and redemptions runs, the counts sum to the supply (R1).
    function testFuzz_theCountsSumToTheSupply_overAnySequence(uint256 seed) public {
        address[2] memory holders = [holder, stranger];
        for (uint256 step = 0; step < 24; step++) {
            uint256 draw = uint256(keccak256(abi.encode(seed, step)));
            uint256 market = draw % 3;
            address who = holders[(draw >> 8) % 2];
            uint256 operation = (draw >> 16) % 4;
            uint256 balance = IERC20(token).balanceOf(who);
            if (operation == 0) {
                MockPeggedTokenMarket(marketAt[market]).mintPegged(who, bound(draw >> 32, 1, 1000 ether));
            } else if (operation == 1 && balance > 0) {
                address other = holders[((draw >> 8) + 1) % 2];
                vm.startPrank(who);
                IERC20(token).transfer(other, bound(draw >> 32, 1, balance));
                vm.stopPrank();
            } else if (operation == 2) {
                uint256 count = IPeggedToken_v1(token).mintedBy(marketAt[market]);
                uint256 amount = Math.min(balance, count);
                if (amount > 0) {
                    amount = bound(draw >> 32, 1, amount);
                    vm.startPrank(who);
                    IERC20(token).approve(marketAt[market], amount);
                    vm.stopPrank();
                    vm.startPrank(marketAt[market]);
                    IBurnableFrom(token).burnFrom(who, amount);
                    vm.stopPrank();
                }
            } else if (operation == 3 && balance > 0) {
                vm.startPrank(who);
                IPeggedToken_v1(token).redeemForCollateral(bound(draw >> 32, 1, balance), receiver, _zeroMinimums());
                vm.stopPrank();
            }
            uint256 sum;
            for (uint256 i = 0; i < marketAt.length; i++) {
                sum += IPeggedToken_v1(token).mintedBy(marketAt[i]);
            }
            assertEq(sum, IERC20(token).totalSupply(), "the counts sum to the supply");
        }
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
