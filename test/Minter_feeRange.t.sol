// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

//import { Test } from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SignedMath} from "@openzeppelin/contracts/utils/math/SignedMath.sol";

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IWrappedPriceOracle} from "@bao/interfaces/IWrappedPriceOracle.sol";
import {MockWrappedPriceOracle} from "@harbor-test/mocks/MockWrappedPriceOracle.sol";

import {TestMinterSetUp} from "@harbor-test/Minter_base.t.sol";

abstract contract TestMinterFeeRangeSetUp is TestMinterSetUp {
    uint256 price;
    uint256 rate;
    address user;

    function setUp() public virtual override {
        super.setUp();
        (price, , rate, ) = IWrappedPriceOracle(priceOracle).latestAnswer();
        deal(address(wrappedCollateralToken), address(this), 1_000_000_000_000 ether);
        IERC20(wrappedCollateralToken).approve(minter, type(uint256).max);
        IERC20(leveragedToken).approve(minter, type(uint256).max);

        user = makeAddr("user");
        deal(address(wrappedCollateralToken), user, 1e70);
        vm.startPrank(user);
        IERC20(wrappedCollateralToken).approve(minter, type(uint256).max);
        IERC20(leveragedToken).approve(minter, type(uint256).max);
        vm.stopPrank();
    }

    // Inline helpers with minimal stack footprint
    function _bandLower(uint256 idx, uint256[] memory b) internal pure returns (uint256) {
        return idx == 0 ? 0 : b[idx - 1];
    }
    function _inBand(uint256 cr, uint256 idx, uint256[] memory b) internal pure returns (bool) {
        return cr > _bandLower(idx, b) && cr <= b[idx];
    }
    function _calcLForCR(uint256 pBase, uint256 targetCR) internal pure returns (uint256) {
        return targetCR <= 1e18 ? 0 : (pBase * (targetCR - 1e18)) / 1e18;
    }
    function _ceilDiv(uint256 a, uint256 b) internal pure returns (uint256) {
        return a == 0 ? 0 : (a - 1) / b + 1;
    }
}

abstract contract TestMinterFeeRange is TestMinterFeeRangeSetUp {
    uint256 minCollateral;
    uint256 maxCollateral;
    uint256 minToken; // the LEVERAGED floor: the ml/rl fee-ratio check uses a fixed tolerance that needs a margin
    uint256 minTokenPegged; // the PEGGED floor: mint/redeem stay accurate to the wei (redeem floors cleanly at dust)
    uint256 maxToken;
    uint256 measurePrice;
    uint256 measureRate;

    uint256 mintPeggedBands;
    uint256 redeemPeggedBands;
    uint256 mintLeveragedBands;
    uint256 redeemLeveragedBands;

    bool reverseDirection;
    uint256 subsidyLimitRatio;

    function setUp() public virtual override {
        super.setUp();
        minCollateral = 1e9;
        maxCollateral = 1e30;
        minToken = 1e16; // leveraged floor: the ml/rl fixed-tolerance fee-ratio assertion needs a margin above dust
        minTokenPegged = 1; // pegged floor: mint/redeem are accurate to the wei (redeem floors cleanly, see below)
        maxToken = 1e30;
        measurePrice = price;
        measureRate = rate;

        mintPeggedBands = 7;
        redeemPeggedBands = 7;
        mintLeveragedBands = 7;
        redeemLeveragedBands = 7;

        reverseDirection = false;
        subsidyLimitRatio = 0;
    }

    function test_mintPeggedRange_(uint256 p, uint256 l, uint256 w) public virtual {
        p = bound(p, minCollateral, maxCollateral);
        l = bound(l, minCollateral, maxCollateral);
        w = bound(w, minTokenPegged, maxToken);
        setUp_collateral(p, l, user);
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(measurePrice, measureRate);
        _mintPegged(w);
    }

    function test_redeemPeggedRange_(uint256 p, uint256 l, uint256 w) public virtual {
        p = bound(p, minCollateral, maxCollateral);
        l = bound(l, minCollateral, _mostLeveragedSide(p, config.redeemPeggedIncentiveConfig));
        w = bound(w, minTokenPegged, maxToken);
        setUp_collateral(p, l, user);
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(measurePrice, measureRate);
        // At dust `w` the redeem floors cleanly: the input rounds to zero (`ZeroInputBalance`) or the returned
        // collateral rounds to zero, and the pegged token refuses a redemption no market pays for
        // (`RedemptionPaysNothing`) - a clean revert, not a silent error, so tolerate ONLY those two. Every other
        // revert, and every accuracy assertion inside `_redeemPegged`, still surfaces (re-raised).
        try this.redeemPeggedProbe(w) {
            // redeemed and asserted accurately
        } catch (bytes memory err) {
            bytes4 sel = bytes4(err);
            if (sel != IMinter.ZeroInputBalance.selector && sel != IPeggedToken_v1.RedemptionPaysNothing.selector) {
                assembly {
                    revert(add(err, 0x20), mload(err))
                }
            }
        }
    }

    /// @dev External so `test_redeemPeggedRange_` can tolerate the clean dust floor (ZeroInputBalance) while still
    /// surfacing every other revert and the accuracy assertions inside `_redeemPegged`.
    function redeemPeggedProbe(uint256 w) external {
        _redeemPegged(w);
    }

    function test_mintLeveragedRange_(uint256 p, uint256 l, uint256 w) public virtual {
        // Every run sells leverage: there is no fee to range over where the mint reverts, and the revert below the min
        // CR is `Minter_leverageCap`'s to assert. The pegged side's credited collateral mints that many pegged at the
        // set-up price, and repriced the market reads its credited collateral at the measure price over them - so the
        // leveraged side is bounded below by the least whose credit reaches the min CR, and the pegged side above by
        // the most that leaves such a leveraged side within range.
        uint256 minimum = IMinter_v3(minter).MINIMUM_COLLATERAL_RATIO();
        uint256 leveragedPerPeggedE18 = Math.mulDiv(minimum, price, measurePrice, Math.Rounding.Ceil) - 1 ether;
        p = bound(
            p,
            _leastPeggedSideToMintLeveraged(),
            Math.min(maxCollateral, Math.mulDiv(maxCollateral - 1 ether, 1 ether, leveragedPerPeggedE18))
        );
        {
            uint256 creditedPegged = Math.mulDiv(p, rate, 1 ether);
            uint256 creditNeeded = Math.ceilDiv(minimum * Math.mulDiv(creditedPegged, price, 1 ether), measurePrice);
            uint256 leastLeveraged = creditNeeded > creditedPegged
                ? Math.ceilDiv((creditNeeded - creditedPegged) * 1 ether, rate)
                : 0;
            l = bound(
                l,
                Math.max(minCollateral, leastLeveraged),
                _mostLeveragedSide(p, config.mintLeveragedIncentiveConfig)
            );
        }
        w = bound(w, minToken, maxToken);
        setUp_collateral(p, l, user);
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(measurePrice, measureRate);
        assertTrue(IMinter_v3(minter).leveragedMintable(), "precondition: the repriced market sells leverage");
        _mintLeveraged(w);
    }

    function test_redeemLeveragedRange_(uint256 p, uint256 l, uint256 w) public virtual {
        p = bound(p, minCollateral, maxCollateral);
        l = bound(l, minCollateral, maxCollateral);
        w = bound(w, minToken, maxToken);
        setUp_collateral(p, l, user);
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(measurePrice, measureRate);
        _redeemLeveraged(w);
    }

    struct LeveragedSpanCtx {
        uint256[] bounds;
        uint256 feePerc;
        uint256 subsidyPerc;
        // the collateral the record gains per unit of collateral offered: less the fee, or plus the subsidy
        uint256 collateralPerInput;
        uint256 price;
        uint256 rate;
        uint256 pBase;
        uint256 globalSnap;
        // working fields reused
        uint256 s;
        uint256 e;
        uint256 desiredCR;
        uint256 lRef;
        uint256 attempt;
        uint256 crNow;
        uint256 lower;
        uint256 preCR;
        uint256 targetCR;
        uint256 underlyingCurrent;
        uint256 peggedSupply;
        uint256 underlyingTarget;
        uint256 deltaUnderlying;
        uint256 wNeeded;
        uint256 bi;
        uint256 crossings;
    }

    function test_mintLeveragedBandSpans_() public {
        LeveragedSpanCtx memory C;

        C.bounds = config.mintLeveragedIncentiveConfig.collateralRatioBandUpperBounds;
        assertGe(C.bounds.length, 6, "len bounds ge 6");

        {
            int256 feeI = initial(config.mintLeveragedIncentiveConfig.incentiveRatios);

            if (feeI < 0) {
                C.subsidyPerc = uint256(-feeI);
                C.feePerc = 0;
            } else {
                C.subsidyPerc = 0;
                C.feePerc = uint256(feeI); // shrink not required but keeps stack light
            }
        }
        assertLt(C.feePerc, 1e18, "fee < 1e18");
        C.collateralPerInput = 1e18 - C.feePerc + C.subsidyPerc;

        MockWrappedPriceOracle(priceOracle).setLatestAnswer(measurePrice, measureRate);
        C.price = measurePrice;
        C.rate = measureRate;
        assertGt(C.price, 0, "oracle price>0");
        assertGt(C.rate, 0, "oracle rate>0");

        C.pBase = 1e24;
        C.globalSnap = vm.snapshotState();

        for (C.s = 0; C.s < C.bounds.length; C.s++) {
            vm.revertToState(C.globalSnap);

            // Placement (mid-band)
            {
                uint256 lowerBand = _bandLower(C.s, C.bounds);
                C.desiredCR = lowerBand + (C.bounds[C.s] - lowerBand) / 2;
                if (C.desiredCR >= C.bounds[C.s]) C.desiredCR = C.bounds[C.s] - 1;
                C.lRef = _calcLForCR(C.pBase, C.desiredCR);

                uint256 placeSnap = vm.snapshotState();
                for (C.attempt = 0; C.attempt < 8; C.attempt++) {
                    vm.revertToState(placeSnap);
                    setUp_collateral(C.pBase, C.lRef, user);
                    C.crNow = IMinter(minter).collateralRatio();
                    if (_inBand(C.crNow, C.s, C.bounds)) break;
                    C.lower = lowerBand;
                    if (C.crNow <= C.lower) {
                        C.lRef += (C.lRef / 6) + 1;
                    } else if (C.crNow > C.bounds[C.s]) {
                        uint256 dec = (C.lRef / 6) + 1;
                        C.lRef = dec >= C.lRef ? C.lRef / 2 : C.lRef - dec;
                    } else {
                        break;
                    }
                }
                {
                    uint256 chk = IMinter(minter).collateralRatio();
                    // Containment assertions
                    assertGt(chk, _bandLower(C.s, C.bounds), "place lower");
                    assertLe(chk, C.bounds[C.s], "place upper");
                }
            }

            // No fee range exists where the market sells no leverage: a starting band below the floor at
            // which leverage is sold has nothing to measure, and the revert is `Minter_leverageCap`'s to
            // assert. The bands above the floor still span, so this is a skip and not a stop.
            if (!IMinter_v3(minter).leveragedMintable()) {
                continue;
            }

            uint256 startSnap = vm.snapshotState();

            for (C.e = C.s; C.e < C.bounds.length; C.e++) {
                vm.revertToState(startSnap);
                C.preCR = IMinter(minter).collateralRatio();
                // Assert starting band containment
                assertGt(C.preCR, _bandLower(C.s, C.bounds), "pre lower");
                assertLe(C.preCR, C.bounds[C.s], "pre upper");

                if (C.e == C.s) {
                    uint256 bandUpper = C.bounds[C.s];
                    uint256 bandLower = _bandLower(C.s, C.bounds);
                    // The distance from the ratio to one below the band's upper bound
                    uint256 distanceToBandUpper = (C.preCR + 1 < bandUpper) ? (bandUpper - 1 - C.preCR) : 0;
                    if (distanceToBandUpper == 0) {
                        continue;
                    }

                    C.targetCR = C.preCR + distanceToBandUpper / 2;
                    if (C.targetCR >= bandUpper) C.targetCR = bandUpper - 1;

                    C.underlyingCurrent = IMinter(minter).collateralTokenBalance();
                    C.peggedSupply = IPeggedToken_v1(peggedToken).mintedBy(minter);
                    C.underlyingTarget = Math.mulDiv(C.targetCR, C.peggedSupply, C.price);

                    if (C.underlyingTarget > C.underlyingCurrent && C.rate != 0) {
                        C.deltaUnderlying = C.underlyingTarget - C.underlyingCurrent;
                        // The wrapped whose collateral, net of the fee or with the subsidy added, raises the record
                        // by the delta. A capped or empty reserve pays less subsidy, landing short of the target.
                        C.wNeeded = _ceilDiv(C.deltaUnderlying * 1e36, C.rate * C.collateralPerInput) + 5;

                        if (IMinter(minter).leveragedTokenPrice() != 0) {
                            _mintLeveraged(C.wNeeded);
                            uint256 postCR0 = IMinter(minter).collateralRatio();
                            assertGt(postCR0, bandLower, "zero-span lower");
                            assertLe(postCR0, bandUpper, "zero-span upper");
                            C.crossings = 0;
                            for (C.bi = 0; C.bi < C.bounds.length; C.bi++) {
                                uint256 b0 = C.bounds[C.bi];
                                if (b0 > C.preCR && b0 <= postCR0) C.crossings++;
                            }
                            assertEq(C.crossings, 0, "zero-span crossings");
                        }
                    }
                    continue;
                }

                // Non-zero span
                // For regular fee structure
                C.targetCR = C.bounds[C.e] - 1;

                // For reverse fee structure
                if (reverseDirection) {
                    // Target further from boundary to account for overshoot
                    C.targetCR = C.bounds[C.e] - (C.bounds[C.e] - _bandLower(C.e, C.bounds)) / 10;
                }

                uint256 preCRLocal = C.preCR;
                uint256 preLevSupply = IERC20(leveragedToken).totalSupply();

                C.underlyingCurrent = IMinter(minter).collateralTokenBalance();
                C.peggedSupply = IPeggedToken_v1(peggedToken).mintedBy(minter);
                C.underlyingTarget = Math.mulDiv(C.targetCR, C.peggedSupply, C.price);

                if (C.underlyingTarget <= C.underlyingCurrent) continue;
                C.deltaUnderlying = C.underlyingTarget - C.underlyingCurrent;
                if (C.rate == 0) continue;

                // as for the zero span: the collateral net of the fee or with the subsidy raises the record by delta
                C.wNeeded = _ceilDiv(C.deltaUnderlying * 1e36, C.rate * C.collateralPerInput) + 10;

                if (IMinter(minter).leveragedTokenPrice() == 0) continue;

                _mintLeveraged(C.wNeeded);

                // Re-measure
                uint256 postCR = IMinter(minter).collateralRatio();
                uint256 postLevSupply = IERC20(leveragedToken).totalSupply();

                // If no supply change or CR did not increase, treat as an impossible span and skip
                if (postLevSupply == preLevSupply || postCR <= preCRLocal) {
                    continue;
                }

                assertGt(postCR, _bandLower(C.e, C.bounds), "end lower");
                assertLe(postCR, C.bounds[C.e], "end upper");
                C.crossings = 0;
                for (C.bi = 0; C.bi < C.bounds.length; C.bi++) {
                    uint256 b = C.bounds[C.bi];
                    if (b > preCRLocal && b <= postCR) C.crossings++;
                }
                assertEq(C.crossings, (C.e - C.s), "cross count");
            }
        }

        vm.revertToState(C.globalSnap);
    }

    struct Measures {
        uint256 userPegged;
        uint256 userLeveraged;
        uint256 userWrapped;
        uint256 minterPegged;
        uint256 minterLeveraged;
        uint256 minterWrapped;
        uint256 minterUnderlying;
        uint256 feeWrapped;
        uint256 reservePoolWrapped;
        uint256 collateralRatio;
        uint256 peggedPrice;
        uint256 leveragedPrice;
        int256 incentiveRatio; // not filled by _measure
        uint256 incentiveMeasure; // not filled by _measure: the wrapped a dry run measures its incentive ratio against
    }

    function _measure() internal view returns (Measures memory m) {
        m.userPegged = IERC20(peggedToken).balanceOf(user);
        m.userLeveraged = IERC20(leveragedToken).balanceOf(user);
        m.userWrapped = IERC20(wrappedCollateralToken).balanceOf(user);

        m.minterPegged = IPeggedToken_v1(peggedToken).mintedBy(minter);
        m.minterLeveraged = IERC20(leveragedToken).totalSupply();
        m.minterWrapped = IERC20(wrappedCollateralToken).balanceOf(minter);
        m.minterUnderlying = IMinter(minter).collateralTokenBalance();

        m.feeWrapped = IERC20(wrappedCollateralToken).balanceOf(feeReceiver);
        m.reservePoolWrapped = IERC20(wrappedCollateralToken).balanceOf(reservePool);

        m.collateralRatio = IMinter(minter).collateralRatio();

        m.peggedPrice = IMinter(minter).peggedTokenPrice();
        m.leveragedPrice = IMinter(minter).leveragedTokenPrice();
    }

    function _dump(Measures memory m, string memory name) internal pure {
        console2.log("%s.userPegged:        %s", name, m.userPegged);
        console2.log("%s.userLeveraged:     %s", name, m.userLeveraged);
        console2.log("%s.userWrapped:       %s", name, m.userWrapped);
        console2.log("%s.minterPegged:      %s", name, m.minterPegged);
        console2.log("%s.minterLeveraged:   %s", name, m.minterLeveraged);
        console2.log("%s.minterWrapped:     %s", name, m.minterWrapped);
        console2.log("%s.minterUnderlying:  %s", name, m.minterUnderlying);
        console2.log("%s.feeWrapped:        %s", name, m.feeWrapped);
        console2.log("%s.reservePoolWrapped:%s", name, m.reservePoolWrapped);
        console2.log("%s.collateralRatio:   %s", name, m.collateralRatio);
        console2.log("%s.peggedPrice:       %s", name, m.peggedPrice);
        console2.log("%s.leveragedPrice:    %s", name, m.leveragedPrice);
    }

    /// @dev Three zero outcomes are legitimate: the market can stand at or below the min CR, where no pegged is
    ///      minted whatever the config says; the config can forbid minting at the current collateral ratio, so
    ///      nothing can be taken at all; or the amount offered can be too small to buy a whole pegged token, so
    ///      nothing would be produced. Each is tolerated only against its own precondition, read beforehand -
    ///      the collateral ratio against the min CR, and the dry run, which reports nothing minted for all three,
    ///      with the band's ratio, 100% where the config forbids minting - so any other revert, or a zero that
    ///      was not predicted, still fails the test. Returns 0 for each, having consumed nothing.
    ///      Owns its own prank: the dry run has to happen before the mint, and a one-shot `vm.prank` at the
    ///      call site would bind to that view call instead of the mint it was meant for.
    function mintPeggedIgnoreZeroMint(uint256 wrapped, address user) internal returns (uint256 minted) {
        (int256 predictedRatio, , , uint256 predictedMinted, , ) = IMinter(minter).mintPeggedTokenDryRun(wrapped);
        uint256 collateralRatio = IMinter(minter).collateralRatio();
        uint256 minimum = IMinter_v3(minter).MINIMUM_COLLATERAL_RATIO();
        vm.startPrank(user);
        try IMinter(minter).mintPeggedToken(wrapped, user, 0) returns (uint256 m) {
            minted = m;
        } catch (bytes memory reason) {
            if (collateralRatio <= minimum) {
                require(
                    predictedMinted == 0 &&
                        keccak256(reason) ==
                            keccak256(
                                abi.encodeWithSelector(
                                    IMinter_v3.BelowMinimumCollateralRatio.selector,
                                    collateralRatio,
                                    minimum
                                )
                            ),
                    "BelowMinimumCollateralRatio is the only permitted revert at or below the min CR"
                );
            } else if (predictedRatio == 1 ether) {
                require(
                    keccak256(reason) ==
                        keccak256(abi.encodeWithSelector(IMinter.MintZeroAmount.selector, peggedToken)),
                    "MintZeroAmount is the only permitted revert where the band forbids minting"
                );
            } else {
                require(
                    predictedMinted == 0 &&
                        keccak256(reason) ==
                            keccak256(abi.encodeWithSelector(IMinter.ReturnZeroAmount.selector, peggedToken)),
                    "ReturnZeroAmount is the only permitted revert when the mint yields no whole token"
                );
            }
            minted = 0;
        }
        vm.stopPrank();
    }

    function _mintPegged(uint256 wrapped) internal virtual;
    function _redeemPegged(uint256 wrapped) internal virtual;

    /// @dev The least the pegged side may hold in the leveraged mint's range test: the whole range, unless a contract's
    ///      expectations need a market large enough to take the least offer below some collateral ratio.
    function _leastPeggedSideToMintLeveraged() internal view virtual returns (uint256) {
        return minCollateral;
    }

    /// @dev The most the leveraged side may hold beside `p` on the pegged side in a range test of an action priced by
    ///      `schedule`: the whole range, unless a contract's expectations hold only below some collateral ratio.
    function _mostLeveragedSide(uint256, IMinter.IncentiveConfig memory) internal view virtual returns (uint256) {
        return maxCollateral;
    }
    function _mintLeveraged(uint256 wrapped) internal virtual;
    function _redeemLeveraged(uint256 wrapped) internal virtual;
}

contract TestMinterFixedFeeRange_ is TestMinterFeeRange {
    function setUpConfig() internal virtual override {
        // we need flat rates across close boundaries to measure the error in crossing boundaries
        setUp_config_flatWide();
    }

    function mulDivNearest(uint256 a, uint256 b, uint256 d) internal pure returns (uint256) {
        uint256 doubledResult = Math.mulDiv(a, b * 2, d);
        // (doubledResult / 2) is the floor division
        // (doubledResult % 2) is 1 if we need to round up, 0 otherwise
        return (doubledResult / 2) + (doubledResult % 2);
    }

    /// @dev The collateral ratio `schedule` is flat below - its highest band's bound, where that band's incentive
    ///      differs from the second band's, the first above the peg, as a subsidy's must, since it has to end
    ///      somewhere - or no limit, where the schedule is flat from the peg up. This contract's expectations are flat
    ///      ones, so they hold only below it.
    function _flatBelow(IMinter.IncentiveConfig memory schedule) internal pure returns (uint256) {
        uint256 highest = schedule.incentiveRatios.length - 1;
        if (schedule.incentiveRatios[highest] == schedule.incentiveRatios[highest == 0 ? 0 : 1]) {
            return type(uint256).max;
        }
        return schedule.collateralRatioBandUpperBounds[highest - 1];
    }

    /// @dev The ratio a pegged redemption from a market at `collateralRatio_` is priced at, in a schedule flat below the
    ///      peg and flat from the peg up: the first band's below the peg, the second's at and above it. A subsidizing
    ///      schedule differs either side, as redeeming pegged is free below the peg. A redemption below the peg leaves
    ///      the ratio where it was, and one above it raises the ratio, so neither crosses the peg.
    function _redeemPeggedFlatRatio(
        IMinter.IncentiveConfig memory schedule,
        uint256 collateralRatio_
    ) internal pure returns (int256) {
        return
            collateralRatio_ < 1 ether || schedule.incentiveRatios.length == 1
                ? schedule.incentiveRatios[0]
                : schedule.incentiveRatios[1];
    }

    /// @dev Where `schedule` is flat only below a bound, the market starts at no more than a quarter of it, so the
    ///      action has room: the leveraged side's credit at most what takes the market there, at the measure price,
    ///      beside the pegged the pegged side mints at the set-up price.
    function _mostLeveragedSide(
        uint256 p,
        IMinter.IncentiveConfig memory schedule
    ) internal view override returns (uint256) {
        uint256 flatBound = _flatBelow(schedule);
        if (flatBound == type(uint256).max) {
            return maxCollateral;
        }
        uint256 creditedPegged = Math.mulDiv(p, rate, 1 ether);
        uint256 creditAtAQuarter = Math.mulDiv(
            flatBound / 4,
            Math.mulDiv(creditedPegged, price, 1 ether),
            measurePrice
        );
        uint256 creditedLeveraged = creditAtAQuarter > creditedPegged ? creditAtAQuarter - creditedPegged : 0;
        return Math.min(maxCollateral, Math.mulDiv(creditedLeveraged, 1 ether, rate));
    }

    /// @dev Where the leveraged mint's schedule is flat only below a bound, the pegged side is large enough that the
    ///      least offer fits below it from a market at a quarter of it: the three quarters left take the least offer's
    ///      credit, with its subsidy, once the pegged supply is 4/3 of that credit's worth at the measure price over the
    ///      bound - a little more for the helper's margin, taken as 4 - and the pegged side is the wrapped that mints
    ///      that supply, at the set-up price and rate.
    function _leastPeggedSideToMintLeveraged() internal view override returns (uint256) {
        uint256 flatBound = _flatBelow(config.mintLeveragedIncentiveConfig);
        if (flatBound == type(uint256).max) {
            return minCollateral;
        }
        int256 incentiveRatio = initial(config.mintLeveragedIncentiveConfig.incentiveRatios);
        uint256 leastKept = minToken +
            (incentiveRatio < 0 ? Math.mulDiv(minToken, uint256(-incentiveRatio), 1 ether) : 0);
        uint256 leastCredit = Math.mulDiv(leastKept, rate, 1 ether, Math.Rounding.Ceil);
        uint256 leastPeggedSupply = Math.mulDiv(4 * leastCredit, measurePrice, flatBound, Math.Rounding.Ceil);
        uint256 leastCreditedPegged = Math.mulDiv(leastPeggedSupply, 1 ether, price, Math.Rounding.Ceil) + 1;
        return Math.max(minCollateral, Math.mulDiv(leastCreditedPegged, 1 ether, rate, Math.Rounding.Ceil) + 1);
    }

    function _mintPegged(uint256 wrapped) internal override {
        // MINT PEGGED FLAT
        (uint256 p, , uint256 r, ) = IWrappedPriceOracle(priceOracle).latestAnswer();
        Measures memory pre = _measure();
        uint256 feeRatio = uint256(initial(config.mintPeggedIncentiveConfig.incentiveRatios));
        uint256 used;
        {
            // The dry run's ratio is its fee over the collateral used - the whole offer, which a flat incentive
            // config mints with, or what the min CR leaves of it. The fee is the exact one rounded down - within a
            // wei below it - and a wei moves the ratio by 1e18 over the collateral used; its floor adds under a
            // unit. Where nothing is used the dry run reports the band's ratio, exactly.
            int256 dryRunFeeRatio;
            (dryRunFeeRatio, , used, , , ) = IMinter(minter).mintPeggedTokenDryRun(wrapped);
            assertApprox(
                dryRunFeeRatio,
                int256(feeRatio),
                1e18 / (used == 0 ? wrapped : used) + 1,
                0,
                "mp dry run fee ratio"
            );
        }
        // note that this is looking up the first incentive ratio, so only works for fixed fees
        uint256 minted = mintPeggedIgnoreZeroMint(wrapped, user);
        // ---------------------------------------------------------------
        Measures memory post = _measure();

        if (minted == 0) {
            // The market stood at or below the min CR, or the offer was too small to buy a whole pegged token, so
            // the minter reverted rather than charging for nothing. There is no fee to measure against a mint
            // that did not happen; what must hold is that it cost the caller nothing.
            assertEq(post.userWrapped, pre.userWrapped, "mp reverted mint leaves the user's collateral alone");
            assertEq(post.feeWrapped, pre.feeWrapped, "mp reverted mint charges no fee");
            assertEq(post.userPegged, pre.userPegged, "mp reverted mint delivers no pegged tokens");
            return;
        }
        // What the mint took: the whole offer, or what the min CR left of it, as the dry run reported.
        wrapped = used;

        // The minter's fee is the flat ratio of the collateral its walk used, floored; this test's is the same ratio
        // of the wrapped used - that collateral rounded up to whole wrapped - floored. So they agree for a whole offer,
        // and where the walk cut it the minter's is at most a wei below this test's, never above.
        uint256 fee = (feeRatio * wrapped) / 1 ether;
        assertLe(post.feeWrapped, pre.feeWrapped + fee, "mp fee wrapped");
        assertGe(post.feeWrapped + 1, pre.feeWrapped + fee, "mp fee wrapped, to within a wei");

        assertEq(post.userPegged, pre.userPegged + minted, "mp user pegged returned");
        {
            // The minter mints the lesser of two figures, each floored once at par: the collateral its walk used, net
            // of the exact fee, at the price; and the collateral the record gained, at the price. This test's figure
            // prices the wrapped used less its own fee - never less than the minter's fee - so neither can exceed it.
            // Below it, the walk's figure loses at most the wrapped wei the walk's collateral was rounded up to and the
            // fee wei this test's floor drops, and the record's figure at most the collateral wei its conversion floors
            // away: the larger of two wrapped wei's worth and one collateral wei's worth, at the price.
            uint256 figure = Math.mulDiv(wrapped - fee, p * r, 1e36);
            assertLe(minted, figure, "mp user pegged");
            assertGe(
                minted +
                    Math.max(
                        2 * Math.mulDiv(1, p * r, 1e36, Math.Rounding.Ceil),
                        Math.mulDiv(1, p, 1 ether, Math.Rounding.Ceil)
                    ),
                figure,
                "mp user pegged, to within rounding"
            );
        }

        assertEq(post.userLeveraged, pre.userLeveraged, "mp user leveraged");
        assertEq(post.userWrapped, pre.userWrapped - wrapped, "mp user wrapped");

        assertEq(post.minterPegged, pre.minterPegged + minted, "mp minter pegged");
        assertEq(post.minterLeveraged, pre.minterLeveraged, "mp minter leveraged");
        // the wrapped used less the minter's fee, so at most a wei above this test's figure and never below
        assertGe(post.minterWrapped, pre.minterWrapped + wrapped - fee, "mp minter wrapped");
        assertLe(post.minterWrapped, pre.minterWrapped + wrapped - fee + 1, "mp minter wrapped, to within a wei");
        // the record gains exactly the wrapped the minter keeps, valued at the rate and rounded down
        assertEq(
            post.minterUnderlying,
            pre.minterUnderlying + Math.mulDiv(post.minterWrapped - pre.minterWrapped, r, 1 ether),
            "mp minter underlying"
        );

        // conservation identity
        {
            int256 dUser = int256(post.userWrapped) - int256(pre.userWrapped); // -wrapped
            int256 dMinter = int256(post.minterWrapped) - int256(pre.minterWrapped); // +(wrapped - fee)
            int256 dFee = int256(post.feeWrapped) - int256(pre.feeWrapped); // +fee
            int256 dReserve = int256(post.reservePoolWrapped) - int256(pre.reservePoolWrapped); // 0

            assertApprox(dUser + dMinter + dFee + dReserve, 0, 0, "mp wrapped conservation");
        }

        // a pegged mint is served only above the min CR and stops at it, so the pegged price is par before and after
        assertEq(pre.peggedPrice, 1 ether, "mp pegged price at par before");
        assertEq(post.peggedPrice, 1 ether, "mp pegged price at par after");
        {
            // The pegged minted is at most the record's gain at par, so the residual - the record at the price, less
            // the pegged - never falls. It rises by under the rounding the assertions above allow, in pegged wei: the
            // wrapped wei the minter may keep beyond this test's figure, at the rate and the price; this figure's own
            // floor; and what the pegged minted may fall short of the figure by. The leveraged supply does not move,
            // and the leveraged price's own floor turns the rise into at most that over the supply, rounded up.
            uint256 wrappedWeiWorth = Math.mulDiv(1, p * r, 1e36, Math.Rounding.Ceil);
            uint256 residualRise = wrappedWeiWorth +
                1 +
                Math.max(2 * wrappedWeiWorth, Math.mulDiv(1, p, 1 ether, Math.Rounding.Ceil));
            assertGe(post.leveragedPrice, pre.leveragedPrice, "mp leveraged price never falls");
            assertLe(
                post.leveragedPrice,
                pre.leveragedPrice + Math.ceilDiv(residualRise * 1 ether, post.minterLeveraged),
                "mp leveraged price rises by no more than rounding"
            );
        }
    }

    /// @dev What `pegged` redeems for, as the minter defines it, at 36 decimals: a pegged unit's worth of collateral each
    ///      at or above the peg, at the price `p`; each token's share of the record below it.
    function _collateralRedeemedForE36(Measures memory pre, uint256 pegged, uint256 p) internal pure returns (uint256) {
        return
            pre.collateralRatio < 1 ether
                ? Math.mulDiv(pegged, pre.minterUnderlying * 1 ether, pre.minterPegged)
                : Math.mulDiv(pegged, 1e36, p);
    }

    function _redeemPegged(uint256 wrapped) internal override {
        // REDEEM PEGGED FLAT
        // console2.log("wrapped=%s", wrapped);
        (uint256 p, , uint256 r, ) = IWrappedPriceOracle(priceOracle).latestAnswer();

        Measures memory pre = _measure();
        _dump(pre, "pre");
        // get the equivalent amount of pegged
        uint256 pegged = Math.min(
            mulDivNearest(wrapped, p * r, pre.peggedPrice * 1e18),
            IPeggedToken_v1(peggedToken).mintedBy(minter)
        );
        // The flat expectation covers a redemption that ends below the schedule's flat bound, judged by this test's own
        // arithmetic: the record less the collateral the pegged is worth, against the pegged left. Redeemed at par, x
        // pegged take the market there at x = (B P - U p) / (B - 1), so the pegged is bounded to a hundredth short of
        // that - which leaves pegged as well, the market starting at no more than a quarter of the bound
        // (`_mostLeveragedSide`).
        uint256 flatBound = _flatBelow(config.redeemPeggedIncentiveConfig);
        if (flatBound != type(uint256).max) {
            uint256 toTheBound = (flatBound * pre.minterPegged - pre.minterUnderlying * p) / (flatBound - 1 ether);
            pegged = bound(pegged, 0, Math.mulDiv(toTheBound, 99, 100));
        }
        // console2.log("pegged=%s", pegged);
        // adjust wrapped
        wrapped = mulDivNearest(pegged, pre.peggedPrice * 1e18, r * p);
        // console2.log("wrapped=%s", wrapped);
        // calculate max fee & subsidy
        uint256 fee;
        uint256 subsidy;
        {
            int256 incentiveRatio = _redeemPeggedFlatRatio(config.redeemPeggedIncentiveConfig, pre.collateralRatio);
            if (incentiveRatio < 0) {
                fee = 0;
                // the whole subsidy, as the minter pays it: on the exact collateral the pegged redeems for, at the
                // rate, rounded down once; capped by a limited reserve after the redemption
                subsidy = Math.mulDiv(_collateralRedeemedForE36(pre, pegged, p), uint256(-incentiveRatio), r * 1 ether);
            } else {
                fee = (uint256(incentiveRatio) * wrapped) / 1e18;
                subsidy = 0;
            }
        }

        if (flatBound != type(uint256).max) {
            uint256 peggedAfter = pre.minterPegged - pegged;
            assertGt(peggedAfter, 0, "precondition: the redemption leaves pegged");
            assertLt(
                Math.mulDiv(pre.minterUnderlying - (wrapped * r) / 1e18, p, peggedAfter),
                flatBound,
                "precondition: the redemption ends below the schedule's flat bound"
            );
        }

        if (subsidyLimitRatio > 0) {
            // a reserve holding a share of the flat subsidy, so this redemption exhausts it
            pre.reservePoolWrapped = (subsidy * subsidyLimitRatio) / 1e18;
            deal(address(wrappedCollateralToken), reservePool, pre.reservePoolWrapped);
        }

        {
            uint256 dryRunFee;
            uint256 dryRunSubsidy;
            (pre.incentiveRatio, dryRunFee, dryRunSubsidy, , pre.incentiveMeasure, , ) = IMinter(minter)
                .redeemPeggedTokenDryRun(pegged);
            // what the redemption takes from the backing: what it pays, plus the fee, less the reserve's subsidy
            pre.incentiveMeasure = pre.incentiveMeasure + dryRunFee - dryRunSubsidy;
        }
        vm.startPrank(user);
        uint256 wrappedReturned = IPeggedToken_v1(peggedToken).redeemForCollateral(pegged, user, _minimums(0))[
            MINTER_INDEX
        ];
        vm.stopPrank();
        // -------------------------------------------------------------------------
        Measures memory post = _measure();
        _dump(post, "post");

        if (subsidyLimitRatio > 0) {
            assertEq(post.reservePoolWrapped, 0, "rp reserve not exhausted");
        }

        subsidy = Math.min(subsidy, pre.reservePoolWrapped);

        {
            // The fee paid against this test's flat figure. The contract's fee is the wrapped the pegged redeems for
            // less what the redeemer keeps, each rounded down once: within a wei of the exact fee on that wrapped. The
            // figure is the flat ratio of this test's own estimate of that wrapped, floored: within a wei below. The
            // estimate is rounded to nearest, and goes through the reported pegged price - exact at or above the peg,
            // below it rounded down, short of the pegged's share by under one part in the price's 1e18-scaled figure,
            // so the estimate and the fee on it fall short by under that part (the exact fee over the figure, bounded
            // by the test's fee plus two over the figure less one). So the fee paid is at most a wei below the figure
            // and above it by under two and a half wei, plus that part below the peg.
            uint256 belowThePeg = pre.collateralRatio < 1 ether ? Math.ceilDiv(fee + 2, pre.peggedPrice - 1) : 0;
            assertApproxEqAbs(post.feeWrapped, pre.feeWrapped + fee, 2 + belowThePeg, "rp fee wrapped");
        }
        assertApprox(post.reservePoolWrapped, pre.reservePoolWrapped - subsidy, 0, 0, "rp subsidy wrapped");

        {
            // The dry run's ratio is its fee or subsidy over its measure; this test's is its own flat figure, floored, over
            // its own estimate of that wrapped. The dry run's figure is the exact one rounded once - within a wei of it -
            // and its measure is the exact wrapped floored, which lifts the ratio by under |ratio| over it; this test's
            // figure is within a wei below the exact. A wei moves a ratio by 1e18 over the wrapped it is measured
            // against, and the two ratios' floors add under a unit.
            assertApprox(
                pre.incentiveRatio,
                ((int256(fee) - int256(subsidy)) * 1e18) / int256(wrapped),
                (2e18 +
                    SignedMath.abs(_redeemPeggedFlatRatio(config.redeemPeggedIncentiveConfig, pre.collateralRatio))) /
                    Math.min(pre.incentiveMeasure, wrapped) +
                    1,
                0,
                "rp dry run incentive ratio"
            );
        }

        assertEq(post.userPegged, pre.userPegged - pegged, "rp user pegged");
        assertEq(post.userLeveraged, pre.userLeveraged, "rp user leveraged");
        assertEq(post.userWrapped, pre.userWrapped + wrappedReturned, "rp user wrapped returned");

        assertEq(post.minterPegged, pre.minterPegged - pegged, "rp minter pegged");
        assertEq(post.minterLeveraged, pre.minterLeveraged, "rp minter leveraged");

        {
            // The whole wrapped what the pegged redeems for releases leaves the minter exactly, and the record gives it
            // up valued at the rate, rounded up.
            uint256 collateralE36 = _collateralRedeemedForE36(pre, pegged, p);
            assertEq(post.minterWrapped, pre.minterWrapped - collateralE36 / r, "rp minter wrapped");
            assertEq(
                post.minterUnderlying,
                pre.minterUnderlying - Math.mulDiv(collateralE36 / r, r, 1 ether, Math.Rounding.Ceil),
                "rp minter underlying"
            );
            // the redeemer is paid that worth less the fee, rounded down once, and every wrapped wei the reserve sent
            assertEq(
                wrappedReturned + post.reservePoolWrapped - pre.reservePoolWrapped,
                Math.mulDiv(
                    collateralE36,
                    1 ether -
                        uint256(
                            SignedMath.max(
                                _redeemPeggedFlatRatio(config.redeemPeggedIncentiveConfig, pre.collateralRatio),
                                0
                            )
                        ),
                    r * 1 ether
                ),
                "rp user wrapped"
            );
        }

        // conservation identity
        {
            int256 dUser = int256(post.userWrapped) - int256(pre.userWrapped); // -wrapped
            int256 dMinter = int256(post.minterWrapped) - int256(pre.minterWrapped); // +(wrapped - fee)
            int256 dFee = int256(post.feeWrapped) - int256(pre.feeWrapped); // +fee
            int256 dReserve = int256(post.reservePoolWrapped) - int256(pre.reservePoolWrapped); // 0

            assertApprox(dUser + dMinter + dFee + dReserve, 0, 0, "rp wrapped conservation");
        }

        // Assert pegged token price for different CRs
        // console2.log("pre.collateralRatio=%s", pre.collateralRatio);
        // console2.log("pre.peggedPrice=%s", pre.peggedPrice);
        // console2.log("post.peggedPrice=%s", post.peggedPrice);
        assertGe(post.peggedPrice, pre.peggedPrice, "rp pegged price");
        if (pre.collateralRatio < 1 ether) {
            assertApprox(pre.peggedPrice, pre.collateralRatio, 0, 0, "rp depegged CR");
            assertGe(post.peggedPrice, pre.peggedPrice, "rp depegged pegged price");
        }
        // Above the peg the record gives up the wrapped released, valued at the rate and rounded up: under a collateral
        // wei more than the pegged's worth, or under (1 + rate) 1e18ths of one less. So the residual falls by under the
        // price and rises by under (1 + rate) times it, at 1e36; the leveraged supply does not move, and the leveraged
        // price's own floor turns each into at most that over the supply, rounded up. Below the peg there is no
        // residual before or after, and the leveraged price is nothing either side.
        assertGe(
            post.leveragedPrice + Math.ceilDiv(p, post.minterLeveraged),
            pre.leveragedPrice,
            "rp leveraged price falls by no more than rounding"
        );
        assertLe(
            post.leveragedPrice,
            pre.leveragedPrice + Math.ceilDiv((1 + r) * p, post.minterLeveraged * 1 ether),
            "rp leveraged price rises by no more than rounding"
        );
    }

    function _mintLeveraged(uint256 wrapped) internal override {
        // MINT LEVERAGED FLAT
        if (IMinter(minter).collateralRatio() > 1 ether) {
            (uint256 p, , uint256 r, ) = IWrappedPriceOracle(priceOracle).latestAnswer();

            // The flat expectation covers a mint that ends below the schedule's flat bound, judged by this test's own
            // arithmetic: the record grown by the offer net of the fee, with the whole subsidy, at the rate. So the
            // offer is bounded to a hundredth short of what takes the market there - room `_mostLeveragedSide` and
            // `_leastPeggedSideToMintLeveraged` leave for at least the least offer.
            uint256 flatBound = _flatBelow(config.mintLeveragedIncentiveConfig);
            if (flatBound != type(uint256).max) {
                int256 incentiveRatio = initial(config.mintLeveragedIncentiveConfig.incentiveRatios);
                uint256 room = Math.mulDiv(flatBound, IPeggedToken_v1(peggedToken).mintedBy(minter), p) -
                    IMinter(minter).collateralTokenBalance();
                uint256 mostOffer = Math.mulDiv(
                    Math.mulDiv(room, 1 ether, r),
                    0.99 ether,
                    1 ether + (incentiveRatio < 0 ? uint256(-incentiveRatio) : 0)
                );
                wrapped = bound(wrapped, minToken, Math.min(maxToken, mostOffer));
            }

            Measures memory pre;

            uint256 fee;
            uint256 subsidy;
            {
                int256 incentiveRatio = initial(config.mintLeveragedIncentiveConfig.incentiveRatios); // assume flat
                if (incentiveRatio < 0) {
                    fee = 0;
                    subsidy = (uint256(-incentiveRatio) * wrapped) / 1e18;
                } else {
                    fee = (uint256(incentiveRatio) * wrapped) / 1e18;
                    subsidy = 0;
                }
            }

            if (flatBound != type(uint256).max) {
                uint256 collateralAfter = IMinter(minter).collateralTokenBalance() +
                    ((wrapped - fee + subsidy) * r) / 1e18;
                assertLt(
                    Math.mulDiv(collateralAfter, p, IPeggedToken_v1(peggedToken).mintedBy(minter)),
                    flatBound,
                    "precondition: the mint ends below the schedule's flat bound"
                );
            }

            if (subsidyLimitRatio > 0) {
                // a reserve holding a share of the flat subsidy, so this mint exhausts it
                pre.reservePoolWrapped = (subsidy * subsidyLimitRatio) / 1e18;
                deal(address(wrappedCollateralToken), reservePool, pre.reservePoolWrapped);
            }

            pre = _measure();
            (pre.incentiveRatio, , , , , , ) = IMinter(minter).mintLeveragedTokenDryRun(wrapped);
            vm.startPrank(user);
            uint256 minted = IMinter(minter).mintLeveragedToken(wrapped, user, 0);
            vm.stopPrank();
            // ------------------------------------------------------------------
            Measures memory post = _measure();

            if (subsidyLimitRatio > 0) {
                assertEq(post.reservePoolWrapped, 0, "ml reserve not exhausted");
            }

            subsidy = Math.min(subsidy, pre.reservePoolWrapped);

            // The minter keeps the offer plus the subsidy less the fee, rounded down once: so its fee is the flat
            // ratio of the offer rounded up - this test's `fee`, or a wei more - and its subsidy the flat ratio rounded
            // down, or the reserve's whole balance where that is less, which is this test's `subsidy` exactly.
            assertEq(post.feeWrapped, pre.feeWrapped + _mintLeveragedFee(wrapped), "ml fee wrapped");
            assertEq(post.reservePoolWrapped, pre.reservePoolWrapped - subsidy, "ml subsidy wrapped");

            // The dry run's ratio is its fee or subsidy over the collateral used - the whole offer, which a leveraged
            // mint always takes; this test's is its own flat figure, floored, over the offer. The dry run's fee is the
            // exact one rounded up - the remainder of the wrapped kept, rounded down once - and its subsidy the exact one
            // rounded down; this test's figure is the same exact one rounded down. So the two are at most a wei apart, a
            // wei moves the ratio by 1e18 / `wrapped`, and the two ratios' floors add under a unit.
            assertApprox(
                pre.incentiveRatio,
                ((int256(fee) - int256(subsidy)) * 1e18) / int256(wrapped),
                1e18 / wrapped + 1,
                0,
                "ml dry run fee ratio"
            );

            // the record gains exactly the wrapped the minter keeps, valued at the rate and rounded down
            assertEq(
                post.minterUnderlying,
                pre.minterUnderlying + Math.mulDiv(post.minterWrapped - pre.minterWrapped, r, 1 ether),
                "ml minter underlying"
            );

            assertEq(post.userWrapped, pre.userWrapped - wrapped, "ml user wrapped");

            assertEq(post.minterLeveraged, pre.minterLeveraged + minted, "ml minter leveraged");
            assertEq(
                post.minterWrapped,
                pre.minterWrapped + wrapped + subsidy - _mintLeveragedFee(wrapped),
                "ml minter wrapped"
            );

            assertEq(post.userLeveraged, pre.userLeveraged + minted, "ml user leveraged returned");
            // the record's gain at the price, as a share of the residual, counted in leveraged tokens and rounded down
            assertEq(
                minted,
                Math.mulDiv(
                    (post.minterUnderlying - pre.minterUnderlying) * p,
                    pre.minterLeveraged,
                    pre.minterUnderlying * p - pre.minterPegged * 1 ether
                ),
                "ml user leveraged"
            );

            // conservation identity
            {
                int256 dUser = int256(post.userWrapped) - int256(pre.userWrapped); // -wrapped
                int256 dMinter = int256(post.minterWrapped) - int256(pre.minterWrapped); // +(wrapped - fee)
                int256 dFee = int256(post.feeWrapped) - int256(pre.feeWrapped); // +fee
                int256 dReserve = int256(post.reservePoolWrapped) - int256(pre.reservePoolWrapped); // 0

                assertApprox(dUser + dMinter + dFee + dReserve, 0, 0, "ml wrapped conservation");
            }

            assertEq(post.peggedPrice, pre.peggedPrice, "ml pegged price");
            // Minted at the residual's price and rounded down, the leveraged price never falls; it rises by under
            // (price + 1) / the supply after, which the prices' own floors turn into at most that, rounded up.
            assertGe(post.leveragedPrice, pre.leveragedPrice, "ml leveraged price never falls");
            assertLe(
                post.leveragedPrice,
                pre.leveragedPrice + Math.ceilDiv(pre.leveragedPrice + 1, post.minterLeveraged),
                "ml leveraged price rises by no more than rounding"
            );
        } else {
            // console2.log ("CR=%s", IMinter(minter).collateralRatio());
        }
    }

    function _round(
        uint256 numerator,
        uint256 denominator
    ) internal pure returns (uint256 result /*, uint256 tolerance*/) {
        unchecked {
            result = numerator / denominator;
            uint256 tolerance = numerator % denominator;

            uint256 halfDenominator = denominator >> 1;

            if (tolerance >= halfDenominator) {
                result += 1;
                tolerance -= halfDenominator;
            }
        }
    }

    /// @dev The leveraged mint's fee as the minter defines it for a flat schedule: the flat ratio of the offer rounded
    ///      up - what is left once the wrapped kept is rounded down - and nothing where the schedule subsidises.
    function _mintLeveragedFee(uint256 wrapped) internal view returns (uint256) {
        int256 ratio = initial(config.mintLeveragedIncentiveConfig.incentiveRatios);
        return ratio > 0 ? Math.mulDiv(wrapped, uint256(ratio), 1 ether, Math.Rounding.Ceil) : 0;
    }

    function _leveragedPriceE36(uint256 p) internal view returns (uint256) {
        uint256 leveragedTokenBalance = IMinter(minter).leveragedTokenBalance();
        if (leveragedTokenBalance == 0) {
            return 1e18;
        }

        uint256 collateralValueE36 = IMinter(minter).collateralTokenBalance() * p;
        uint256 peggedValueE36 = IPeggedToken_v1(peggedToken).mintedBy(minter) * IMinter(minter).peggedTokenPrice();

        return Math.mulDiv(collateralValueE36 - peggedValueE36, 1e18, leveragedTokenBalance);
    }

    function _redeemLeveraged(uint256 wrapped) internal override {
        // REDEEM LEVERAGED FLAT
        if (IMinter(minter).collateralRatio() > 1 ether) {
            (uint256 p, , uint256 r, ) = IWrappedPriceOracle(priceOracle).latestAnswer();
            // console2.log("p=%s", p);
            // console2.log("r=%s", r);
            Measures memory pre = _measure();
            // console2.log("wrapped=%s", wrapped);
            uint256 leveraged = _round(wrapped * r * p, _leveragedPriceE36(p));
            // console2.log("leveraged=%s", leveraged);
            // TODO: vvv set this to max of leveraged .pre-minterLeveraged, not an if
            if (leveraged <= pre.minterLeveraged) {
                // console2.log("underlying=%s", (wrapped * r) / 1e18);
                {
                    uint256 dryRunFee;
                    (pre.incentiveRatio, dryRunFee, , pre.incentiveMeasure, , ) = IMinter(minter)
                        .redeemLeveragedTokenDryRun(leveraged);
                    // the dry run measures its ratio against the wrapped the redemption is for: its payout and its fee
                    pre.incentiveMeasure += dryRunFee;
                }
                vm.startPrank(user);
                uint256 wrappedReturned = IMinter(minter).redeemLeveragedToken(leveraged, user, 0);
                vm.stopPrank();
                // -------------------------------------------------------------------------------
                Measures memory post = _measure();
                // TODO: why do we ignore depegged redeeming leveraged?
                // because it has zero value - we need to account for the leverageRatio cap
                if (post.collateralRatio > 1 ether) {
                    {
                        int256 incentiveRatio = initial(config.redeemLeveragedIncentiveConfig.incentiveRatios);
                        // The dry run's ratio is its fee over its measure. The fee is the remainder of a payout rounded
                        // down once from the exact figure, so within a wei of the exact fee, and the measure is the exact
                        // wrapped floored, which lifts the ratio by under the ratio over it. A wei moves the ratio by 1e18
                        // over the measure, and its floor adds under a unit.
                        assertApprox(
                            pre.incentiveRatio,
                            incentiveRatio,
                            (1e18 + uint256(incentiveRatio)) / pre.incentiveMeasure + 1,
                            0,
                            "rl dry run fee ratio"
                        );
                        // The offer's claim, as the minter defines it: its share of the residual, at 36 decimals. The
                        // walk takes all of it - the schedule disallows nowhere, and the slices it cuts at each bound,
                        // rounded up, chain to exactly the claim of the whole supply - so the redeemer is paid it less
                        // the fee, rounded down once, the claim floored to whole wrapped leaves the minter, the fee
                        // receiver takes the rest of that, and the record gives up the claim rounded up.
                        uint256 claimE36 = Math.mulDiv(
                            pre.minterUnderlying * p - pre.minterPegged * 1 ether,
                            leveraged * 1 ether,
                            p * pre.minterLeveraged
                        );
                        assertEq(
                            wrappedReturned,
                            Math.mulDiv(claimE36, 1 ether - uint256(incentiveRatio), r * 1 ether),
                            "rl user wrapped"
                        );
                        assertEq(post.minterWrapped, pre.minterWrapped - claimE36 / r, "rl minter wrapped");
                        assertEq(post.feeWrapped, pre.feeWrapped + claimE36 / r - wrappedReturned, "rl fee wrapped");
                        assertEq(
                            post.minterUnderlying,
                            pre.minterUnderlying - Math.ceilDiv(claimE36, 1 ether),
                            "rl minter underlying"
                        );

                        // the whole offer burned, the redeemer paid what the minter sent, and no pegged touched
                        assertEq(post.userLeveraged, pre.userLeveraged - leveraged, "rl user leveraged");
                        assertEq(post.minterLeveraged, pre.minterLeveraged - leveraged, "rl minter leveraged");
                        assertEq(post.userWrapped, pre.userWrapped + wrappedReturned, "rl user wrapped returned");
                        assertEq(post.userPegged, pre.userPegged, "rl user pegged");
                        assertEq(post.minterPegged, pre.minterPegged, "rl minter pegged");

                        // conservation identity
                        {
                            int256 dUser = int256(post.userWrapped) - int256(pre.userWrapped); // -wrapped
                            int256 dMinter = int256(post.minterWrapped) - int256(pre.minterWrapped); // +(wrapped - fee)
                            int256 dFee = int256(post.feeWrapped) - int256(pre.feeWrapped); // +fee
                            int256 dReserve = int256(post.reservePoolWrapped) - int256(pre.reservePoolWrapped); // 0

                            assertApprox(dUser + dMinter + dFee + dReserve, 0, 0, "rl wraooed conservation");
                        }
                    }
                    assertEq(post.peggedPrice, pre.peggedPrice, "rl pegged price");
                    // The record gives up the claim rounded up from its 36-decimal figure, itself rounded down: under
                    // a collateral wei more than the claim, or under a 1e18th of one less. So the leveraged price falls
                    // by under price / the supply after and rises by under a 1e18th of that, and the prices' own floors
                    // turn each into at most that, rounded up. A supply left above the peg is never empty.
                    assertGe(
                        post.leveragedPrice + Math.ceilDiv(p, post.minterLeveraged),
                        pre.leveragedPrice,
                        "rl leveraged price falls by no more than rounding"
                    );
                    assertLe(
                        post.leveragedPrice,
                        pre.leveragedPrice + Math.ceilDiv(p, post.minterLeveraged * 1 ether),
                        "rl leveraged price rises by no more than rounding"
                    );
                } else {
                    // console2.log ("skip leveraged=%s, balance=%s", leveraged, pre.minterLeveraged);
                }
            } else {
                // console2.log ("skip CR=%s", IMinter(minter).collateralRatio());
            }
        }
    }
}

contract TestMinterFixedFeeRangeDepegShallow_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        measurePrice = price / 2;
        redeemPeggedBands = 1;
        // depeg's subsidy / pegged-price metrics lose precision at dust, so use the leveraged floor here; the 1-wei
        // pegged floor holds only outside depeg.
        minTokenPegged = minToken;
    }
}

contract TestMinterFixedFeeRangeDepegMid_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        measurePrice = price / 3;
        redeemPeggedBands = 1;
        minTokenPegged = minToken; // depeg dust precision needs the leveraged floor (see Shallow)
    }
}

contract TestMinterFixedFeeRangeDepegDeep_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        measurePrice = price / 4;
        redeemPeggedBands = 1;
        minTokenPegged = minToken; // depeg dust precision needs the leveraged floor (see Shallow)
    }
}

contract TestMinterFixedFeeRangePrice1_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        price = measurePrice = 1 ether;
        rate = measureRate = 1 ether;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
}

contract TestMinterFixedFeeRangePrice1Million_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        price = measurePrice = 1 ether * 1e6;
        rate = measureRate = 1 ether;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
}

contract TestMinterFixedFeeRangePrice1Millionth_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        price = measurePrice = 1 ether / 1e6;
        rate = measureRate = 1 ether;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
}

contract TestMinterFixedFeeRangePrice1Billion_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        price = measurePrice = 1 ether * 1e9;
        rate = measureRate = 1 ether;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
}

contract TestMinterFixedFeeRangePrice1Billionth_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        price = measurePrice = 1 ether / 1e9;
        rate = measureRate = 1 ether;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
}

// subsidy
contract TestMinterFixedFeeRangeSubsidyInexhaustableReserve_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        deal(address(wrappedCollateralToken), reservePool, 1e50);
    }

    function setUpConfig() internal virtual override {
        setUp_config_flatSubsidyWide();
    }
}

contract TestMinterFixedFeeRangeSubsidyNoReserve_ is TestMinterFixedFeeRange_ {
    function setUpConfig() internal virtual override {
        setUp_config_flatSubsidyWide();
    }
}

contract TestMinterFixedFeeRangeSubsidyLimitedReserve_ is TestMinterFixedFeeRangeSubsidyNoReserve_ {
    function setUp() public virtual override {
        super.setUp();
        subsidyLimitRatio = 0.5 ether;
    }
}

// rate checks

contract TestMinterFixedFeeRangeSubsidyInexhaustableReserveRate1Million_ is
    TestMinterFixedFeeRangeSubsidyInexhaustableReserve_
{
    function setUp() public virtual override {
        super.setUp();
        price = measurePrice = 1 ether;
        rate = measureRate = 1 ether * 1e6;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
}

contract TestMinterFixedFeeRangeRate1Million_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        price = measurePrice = 1 ether;
        rate = measureRate = 1 ether * 1e6;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
}

contract TestMinterFixedFeeRangeRate1Millionth_ is TestMinterFixedFeeRange_ {
    function setUp() public virtual override {
        super.setUp();
        price = measurePrice = 1 ether;
        rate = measureRate = 1 ether / 1e6;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
}

abstract contract TestMinterIntegralFees is TestMinterFeeRange {
    uint steps;

    function setUp() public virtual override {
        super.setUp();
        steps = 10;
        minToken *= steps; // to ensure the mintoken works for each step
    }

    /// @dev The collateral ratio a pegged mint stops at: the min CR, or the upper bound of the config's disallow
    ///      band where it has one above that. Minting pegged tokens lowers the collateral ratio, so this is the
    ///      boundary the minter's band walk terminates on. The config's bound is read back from the minter so it
    ///      carries the same truncation the minter's config storage applies.
    function _mintPeggedStopBound() internal view returns (uint256 bound) {
        bound = IMinter_v3(minter).MINIMUM_COLLATERAL_RATIO();
        IMinter.IncentiveConfig memory mintPegged = IMinter(minter).config().mintPeggedIncentiveConfig;
        if (mintPegged.incentiveRatios[0] == 1 ether && mintPegged.collateralRatioBandUpperBounds[0] > bound) {
            bound = mintPegged.collateralRatioBandUpperBounds[0];
        }
    }

    /// @dev Assert a mint that the boundary cut short stopped just the allowed side of it.
    ///      The call that reaches the boundary takes the collateral that brings the collateral ratio down to it,
    ///      rounded UP to a whole wrapped wei, keeps a fee rounded DOWN to one, and mints the pegged the unrounded
    ///      amount buys, floored. Each rounding raises the resulting C*p/Z - the two of collateral by under a wrapped
    ///      wei's worth each, the pegged by under a pegged wei - so the end state sits at or above the boundary, and
    ///      above it by less than two wrapped wei of collateral and one pegged wei. A call made after that one finds
    ///      under that much room and leaves under that much again, so the allowance does not grow with the calls.
    ///      That pins the end state from BOTH sides against a known constant, with no reference to how the mint was
    ///      divided up, which is what makes it hold across price regimes where no fixed tolerance can. The trailing
    ///      unit on the lower side is this function's own mulDiv floor, matching the minter's collateralRatio().
    function _assertStoppedAtMintPeggedBound(Measures memory m, uint256 bound, string memory name) internal view {
        (uint256 p, , uint256 r, ) = IWrappedPriceOracle(priceOracle).latestAnswer();
        assertGe(
            Math.mulDiv(m.minterUnderlying, p, m.minterPegged) + 1,
            bound,
            string.concat(name, " minted past the mint pegged boundary")
        );
        assertLe(
            Math.mulDiv(m.minterUnderlying - 2 * Math.ceilDiv(r, 1 ether), p, m.minterPegged + 1),
            bound,
            string.concat(name, " stopped more than its roundings short of the mint pegged boundary")
        );
    }

    /// @dev The most a band walk over `schedule` and the same walk split into calls can differ by in exact incentive -
    ///      fee and subsidy together - through where they cut the bounds they crossed, in collateral at 1e18.
    ///      Within a band the incentive is the band's ratio of the collateral, whatever the state, so the two differ
    ///      only where a cut falls. A walk cuts a bound where the collateral ratio reaches it, from the state its call
    ///      started from, and a split call's state carries the roundings of the calls before it. The caller derives
    ///      how far that moves the cut at bound R: `shiftE18 + R * shiftPerBoundE18 / 1e18`, over (R - 1) where
    ///      `overBoundLessOne`. That is an action that moves the pegged balance with the collateral, so near 1 a wei
    ///      moves the collateral ratio less. Collateral a cut moves pays the other band's ratio, so the incentive
    ///      moves by the two ratios' difference times it. The walk crossed the bounds between the collateral ratio it
    ///      started at, `from`, and the one it ended at, `to`. Where the ratio falls those are below `from` and at or
    ///      above `to`: the band search places a ratio on a bound in the band below. Where it rises they are above
    ///      `from` and at or below `to`: the band search places one in the band above. A bound beside a disallowed
    ///      band is where a walk stops, not one it crosses.
    function _crossedBoundsGapE18(
        IMinter.IncentiveConfig memory schedule,
        uint256 from,
        uint256 to,
        uint256 shiftE18,
        uint256 shiftPerBoundE18,
        bool overBoundLessOne
    ) internal pure returns (uint256 gapE18) {
        for (uint256 i = 0; i < schedule.collateralRatioBandUpperBounds.length; i++) {
            uint256 upper = schedule.collateralRatioBandUpperBounds[i];
            int256 below = schedule.incentiveRatios[i];
            int256 above = schedule.incentiveRatios[i + 1];
            bool crossed = to < from ? to <= upper && upper < from : from < upper && upper <= to;
            if (crossed && below != 1 ether && above != 1 ether) {
                uint256 shift = shiftE18 + Math.mulDiv(upper, shiftPerBoundE18, 1 ether, Math.Rounding.Ceil);
                if (overBoundLessOne) {
                    shift = Math.mulDiv(shift, 1 ether, upper - 1 ether, Math.Rounding.Ceil);
                }
                gapE18 += Math.mulDiv(SignedMath.abs(above - below), shift, 1 ether, Math.Rounding.Ceil);
            }
        }
    }

    /// @dev The largest fee ratio `schedule` charges short of a disallow, or nothing where it only subsidises. A band
    ///      walk divides a fee band's cut by (1 - f), so this is the most that division amplifies a shift.
    function _dearestFee(IMinter.IncentiveConfig memory schedule) internal pure returns (uint256 dearest) {
        for (uint256 i = 0; i < schedule.incentiveRatios.length; i++) {
            int256 ratio = schedule.incentiveRatios[i];
            if (ratio > 0 && ratio != 1 ether) {
                dearest = Math.max(dearest, uint256(ratio));
            }
        }
    }

    /// @dev A mint credits the record with the wrapped the minter keeps, at `rate`, rounded down once per call. Over
    ///      `calls` calls the record gains what the kept wrapped is worth rounded down once, less under `calls` wei:
    ///      exactly that for one call.
    function _assertCreditedAsKept(
        Measures memory pre,
        Measures memory m,
        uint256 rate,
        uint256 calls,
        string memory name
    ) internal pure {
        uint256 kept = Math.mulDiv(m.minterWrapped - pre.minterWrapped, rate, 1 ether);
        uint256 credited = m.minterUnderlying - pre.minterUnderlying;
        assertLe(credited, kept, string.concat(name, " record credited more than the wrapped kept is worth"));
        assertGe(
            credited + calls - 1,
            kept,
            string.concat(name, " record credited less than the wrapped kept is worth, beyond its roundings")
        );
    }

    /// @dev The wrapped collateral the user parted with is exactly what the minter kept plus what the fee
    ///      receiver was paid — the mint moves no wrapped collateral anywhere else. Exact, not approximate.
    function _assertMintPeggedConserved(Measures memory pre, Measures memory m, string memory name) internal pure {
        assertEq(
            pre.userWrapped - m.userWrapped,
            (m.minterWrapped - pre.minterWrapped) + (m.feeWrapped - pre.feeWrapped),
            string.concat(name, " wrapped collateral not conserved across the mint")
        );
    }

    function _mintPegged(uint256 wrapped) internal virtual override {
        // MINT PEGGED INTEGRAL
        // _dump(_measure());
        if (subsidyLimitRatio > 0) {
            // use the max subsidy to determine a reserve pool capacity that should be exhasted by this redeem
            uint256 reservePoolWrapped = (wrapped * subsidyLimitRatio) / 1e18;
            // console2.log("pre.reservePoolWrapped=%s", reservePoolWrapped);
            deal(address(wrappedCollateralToken), reservePool, reservePoolWrapped);
        }

        Measures memory pre = _measure();

        uint256 snap = vm.snapshotState();
        uint256 mintedSteps = 0;
        {
            uint256 base = wrapped / steps;
            uint256 rem = wrapped % steps;
            uint256 acc = rem / 2; // “centre” the bumps
            uint sumpart = 0;
            for (uint256 i = 0; i < steps; ++i) {
                acc += rem;
                uint256 bump = 0;
                if (acc >= steps) {
                    bump = 1;
                    acc -= steps;
                }
                uint256 part = base + bump;
                if (part > 0) {
                    sumpart += part;
                    mintedSteps += mintPeggedIgnoreZeroMint(part, user);
                    // ------------------------------------------------------
                }
            }
            assertEq(sumpart, wrapped, "mp integral step sum");
            // console2.log ("^^^ step %s, minted=%s, mintedSteps=%s", i, minted1, mintedSteps);
        }
        Measures memory postSteps = _measure();
        vm.revertToState(snap);
        _dump(postSteps, "steps");

        // uint256 minted = IMinter(minter).mintPeggedToken(wrapped, user, 0);
        // console2.log ("vvv all");
        uint256 minted = mintPeggedIgnoreZeroMint(wrapped, user);
        // ---------------------------------------------------------------
        // console2.log ("^^^ minted=%s", minted);
        Measures memory post = _measure();
        _dump(post, "all");

        // Exact in both regimes: the mint only ever moves wrapped collateral from the user to the minter
        // and the fee receiver, so no tolerance belongs on this at all.
        _assertMintPeggedConserved(pre, post, "mp integral all");
        _assertMintPeggedConserved(pre, postSteps, "mp integral steps");

        assertEq(post.minterLeveraged, postSteps.minterLeveraged, "mp integral minter leveraged");
        assertApprox(post.userLeveraged, postSteps.userLeveraged, 0, 0, "mp integral user leveraged");

        // A mint that consumed everything it was offered ran out of collateral before reaching the boundary,
        // and one that minted nothing started at or below it — neither is pinned by the boundary. Only a mint
        // that took some of the offer and left the rest was stopped by it.
        bool allStopped = post.userPegged > pre.userPegged && pre.userWrapped - post.userWrapped < wrapped;
        bool stepsStopped = postSteps.userPegged > pre.userPegged && pre.userWrapped - postSteps.userWrapped < wrapped;

        if (allStopped) {
            _assertStoppedAtMintPeggedBound(post, _mintPeggedStopBound(), "mp integral all");
        }
        if (stepsStopped) {
            _assertStoppedAtMintPeggedBound(postSteps, _mintPeggedStopBound(), "mp integral steps");
        }

        // Once the boundary stops a path, its end state is set by the boundary rather than by how the mint
        // was divided up, and the two paths are no longer measuring the same thing: comparing them to each
        // other is the wrong question, and no constant tolerance can answer it. How far a path stops short
        // of the boundary is under one pegged token, so as a share of the state it scales as 1/peggedBalance
        // — and the collateral that corresponds to is amplified by 1/(collateralRatio - 1). At the pinned
        // 1-billionth-price counterexample that puts the two paths more than 2x apart on every collateral
        // quantity, both correct. So each stopped path is measured against the boundary, above, and only
        // paths that ran to completion are compared with each other.
        // Splitting a mint can make the individual pieces too small to buy a whole pegged token, and the
        // minter reverts on those rather than charging for nothing. When that happens the stepped path has not
        // performed the same operation as the single shot — it consumed less collateral — so the two are not
        // comparable as an integral. Every such revert was already checked against the dry run's prediction
        // in `mintPeggedIgnoreZeroMint`, so this is not a blind exemption; what remains to assert is the
        // direction, since reverting pieces can only ever consume LESS than doing it in one go.
        uint256 allUsed = pre.userWrapped - post.userWrapped;
        uint256 stepsUsed = pre.userWrapped - postSteps.userWrapped;
        if (!allStopped && !stepsStopped && allUsed != stepsUsed) {
            assertLt(stepsUsed, allUsed, "mp integral stepping consumed more than one shot despite reverts");
        }

        if (!allStopped && !stepsStopped && allUsed == stepsUsed) {
            // Away from the boundary the mint IS a free integral. Both paths took the same wrapped, so the user's
            // wrapped is the same on both, and conservation leaves the minter's wrapped apart by the fee's gap.
            assertEq(
                post.minterWrapped + post.feeWrapped,
                postSteps.minterWrapped + postSteps.feeWrapped,
                "mp integral minter wrapped"
            );
            // Each path delivers the pegged it minted, and credits the record with the wrapped it kept.
            assertEq(post.userPegged, pre.userPegged + minted, "mp integral all user pegged");
            assertEq(postSteps.userPegged, pre.userPegged + mintedSteps, "mp integral steps user pegged");
            assertEq(post.minterPegged, pre.minterPegged + minted, "mp integral all minter pegged");
            assertEq(postSteps.minterPegged, pre.minterPegged + mintedSteps, "mp integral steps minter pegged");
            {
                (uint256 p, , uint256 r, ) = IWrappedPriceOracle(priceOracle).latestAnswer();
                _assertCreditedAsKept(pre, post, r, 1, "mp integral all");
                _assertCreditedAsKept(pre, postSteps, r, steps, "mp integral steps");
                // The exact fees of the two paths differ only where they cut the bounds they crossed. A split call
                // starts from what the calls before it stored. Each stored its pegged rounded down: under one pegged
                // wei, plus one collateral wei's worth (p), short. Each stored its collateral under one wei below, or
                // one wrapped wei's worth (r) above, the exact figure. The band walk cuts bound R where
                //   dC = (C*p - R*Z) / (p * (R - 1) * (1 - f))
                // so each of the `steps - 1` calls before a cut moves it by under (r + R + R/p) / ((R - 1)(1 - f))
                // collateral, f at most the dearest fee. A call that starts where the collateral ratio rounds down
                // onto R is walked from the band below, which moves its cut by under C/1e18 / ((R - 1)(1 - f)) more.
                // Counted at every crossed bound, that term also covers how the call moves the cuts below, while no
                // allowed fee ratio exceeds 50%. At the 1-billionth price a pegged wei is a billion collateral wei, so
                // one pegged wei rounded away moves the fee by millions of wrapped wei.
                uint256 feeGapE18 = Math.mulDiv(
                    _crossedBoundsGapE18(
                        IMinter(minter).config().mintPeggedIncentiveConfig,
                        pre.collateralRatio,
                        Math.min(post.collateralRatio, postSteps.collateralRatio),
                        (steps - 1) * r + postSteps.minterUnderlying,
                        (steps - 1) * (1 ether + Math.ceilDiv(1e36, p)),
                        true
                    ),
                    1 ether,
                    1 ether - _dearestFee(IMinter(minter).config().mintPeggedIncentiveConfig),
                    Math.Rounding.Ceil
                );
                // Each call rounds its fee down to a wrapped wei once: under `steps` wei apart, beyond the exact gap.
                assertApprox(
                    post.feeWrapped,
                    postSteps.feeWrapped,
                    steps + Math.ceilDiv(feeGapE18, r),
                    "mp integral fee wrapped"
                );
                // Each call mints the lesser of its walk's net collateral and its record's credit at the price,
                // rounded down: under one pegged wei, plus one collateral wei's worth, below its exact net collateral
                // at the price. The net collateral of the two paths differs by the exact fee's gap.
                assertApprox(
                    minted,
                    mintedSteps,
                    steps * (1 + Math.ceilDiv(p, 1 ether)) + Math.mulDiv(feeGapE18, p, 1e36, Math.Rounding.Ceil),
                    "mp integral minted"
                );
            }
        }
    }

    /// @dev A pegged redemption above the peg of `pegged` in `calls` calls, path by path. The calls redeem
    ///      `pegged / calls` each, and a wei more for `pegged % calls` of them. Each call's pegged is worth its
    ///      collateral at the price, whatever the state, so each releases that collateral rounded down at 1e18 and
    ///      then to whole wrapped, and the record gives up the wrapped released at the rate, rounded up. The redeemer
    ///      is paid `returned`, and the wrapped released goes to the redeemer and the fee receiver, with what the
    ///      reserve sent.
    function _assertRedeemPeggedPath(
        Measures memory pre,
        Measures memory m,
        uint256 returned,
        uint256 pegged,
        uint256 calls,
        string memory name
    ) internal view {
        // a pegged redemption reads the high edge of the price and of the rate
        (, uint256 p, , uint256 r) = IWrappedPriceOracle(priceOracle).latestAnswer();
        uint256 released = Math.mulDiv(pegged / calls, 1e36, p * r);
        uint256 releasedBumped = Math.mulDiv(pegged / calls + 1, 1e36, p * r);
        uint256 bumped = pegged % calls;
        assertEq(
            pre.minterWrapped - m.minterWrapped,
            (calls - bumped) * released + bumped * releasedBumped,
            string.concat(name, " minter wrapped")
        );
        assertEq(
            pre.minterUnderlying - m.minterUnderlying,
            (calls - bumped) * Math.mulDiv(released, r, 1 ether, Math.Rounding.Ceil) +
                bumped * Math.mulDiv(releasedBumped, r, 1 ether, Math.Rounding.Ceil),
            string.concat(name, " minter underlying")
        );
        assertEq(m.userWrapped - pre.userWrapped, returned, string.concat(name, " user wrapped"));
        assertEq(
            (pre.minterWrapped - m.minterWrapped) + (pre.reservePoolWrapped - m.reservePoolWrapped),
            returned + (m.feeWrapped - pre.feeWrapped),
            string.concat(name, " wrapped conservation")
        );
    }

    function _redeemPegged(uint256 wrapped) internal virtual override {
        // REDEEM PEGGED INTEGRAL
        // a pegged redemption reads the high edge of the price and of the rate
        (, uint256 p, , uint256 r) = IWrappedPriceOracle(priceOracle).latestAnswer();

        uint256 wrappedReturnedSteps = 0;
        uint256 pegged = Math.min((wrapped * p * r) / 1e36, IPeggedToken_v1(peggedToken).mintedBy(minter));

        if (subsidyLimitRatio > 0) {
            // adjust wrapped for limited pegged
            uint256 peggedPrice = IMinter(minter).peggedTokenPrice();
            wrapped = Math.mulDiv(pegged, peggedPrice * 1e18, r * p);
            // use the wrapped to determine a reserve pool capacity that should be exhasted by this redeem
            uint256 reservePoolWrapped = (wrapped * subsidyLimitRatio) / 1e18;
            // console2.log("pre.reservePoolWrapped=%s", reservePoolWrapped);
            deal(address(wrappedCollateralToken), reservePool, reservePoolWrapped);
        }

        // The integral suites' markets stand above the peg, where a pegged token is worth its collateral at the price.
        assertGe(IMinter(minter).collateralRatio(), 1 ether, "precondition: the redemption starts at or above the peg");
        uint256 snap = vm.snapshotState();

        {
            uint256 base = pegged / steps;
            uint256 rem = pegged % steps;
            uint256 acc = rem / 2; // “centre” the bumps
            uint sumpart = 0;
            for (uint256 i = 0; i < steps; ++i) {
                acc += rem;
                uint256 bump = 0;
                if (acc >= steps) {
                    bump = 1;
                    acc -= steps;
                }
                uint256 part = base + bump;
                if (part > 0) {
                    sumpart += part;

                    vm.startPrank(user);
                    wrappedReturnedSteps += IPeggedToken_v1(peggedToken).redeemForCollateral(part, user, _minimums(0))[
                        MINTER_INDEX
                    ];
                    vm.stopPrank();
                    // -----------------------------------------------------------------
                }
            }
            assertEq(sumpart, pegged, "rp integral step sum");
        }
        Measures memory postSteps = _measure();
        vm.revertToState(snap);
        Measures memory pre = _measure();

        vm.startPrank(user);
        uint256 wrappedReturned = IPeggedToken_v1(peggedToken).redeemForCollateral(pegged, user, _minimums(0))[
            MINTER_INDEX
        ];
        vm.stopPrank();
        // -------------------------------------------------------------------------

        Measures memory post = _measure();

        assertApprox(post.userPegged, postSteps.userPegged, 0, 0, "rp integral user pegged");
        assertApprox(post.userLeveraged, postSteps.userLeveraged, 0, 0, "rp integral user leveraged");
        assertApprox(post.minterPegged, postSteps.minterPegged, 0, 0, "rp integral minter pegged");
        assertApprox(post.minterLeveraged, postSteps.minterLeveraged, 0, 0, "rp integral minter leveraged");
        _assertRedeemPeggedPath(pre, post, wrappedReturned, pegged, 1, "rp integral all");
        _assertRedeemPeggedPath(pre, postSteps, wrappedReturnedSteps, pegged, steps, "rp integral steps");

        // The exact incentives of the two paths differ only where they cut the bounds they crossed. A redemption
        // burns exactly the pegged offered, so a split call starts from the exact pegged balance, and from a record
        // that each call before it moved by under one wei more, or one wrapped wei's worth (r) less, than the exact
        // collateral its pegged is worth. The band walk redeems up to bound B the pegged
        //   dZ = (B*Z - C*p) / (B - 1)
        // so each of the `steps - 1` calls before a cut moves it by under max(1, r) / (B - 1) collateral. A ratio on a
        // bound is placed in the band above, so no call starts in the wrong band.
        uint256 incentiveGap = Math.ceilDiv(
            _crossedBoundsGapE18(
                IMinter(minter).config().redeemPeggedIncentiveConfig,
                pre.collateralRatio,
                Math.max(post.collateralRatio, postSteps.collateralRatio),
                (steps - 1) * Math.max(1 ether, r),
                0,
                true
            ),
            r
        );
        // Each call's subsidy is its exact subsidy rounded down, or what the reserve has left: under a wei apart per
        // call, beyond the exact gap.
        assertApprox(
            post.reservePoolWrapped,
            postSteps.reservePoolWrapped,
            steps + incentiveGap,
            "rp integral subsidy wrapped"
        );
        // Each call's fee is the wrapped released, plus the subsidy, less the payout: within two wei of its exact fee.
        assertApprox(post.feeWrapped, postSteps.feeWrapped, 2 * steps + 2 + incentiveGap, "rp integral fee wrapped");
        // Each call's payout is under two wei below its exact figure, and the exact subsidy it is paid on carries
        // under a wei per call of the reserve's own roundings.
        assertApprox(wrappedReturned, wrappedReturnedSteps, 3 * steps + incentiveGap, "rp integral returned");
    }

    function _mintLeveraged(uint256 wrapped) internal virtual override {
        // MINT LEVERAGED INTEGRAL
        // we don't allow minting leveragedTokens when it's not economically sensible to do so
        if (IMinter(minter).collateralRatio() > 1 ether) {
            if (subsidyLimitRatio > 0) {
                // a reserve sized as a share of the input, so the cap binds on a walk that stays in the subsidy bands
                uint256 reservePoolWrapped = (wrapped * subsidyLimitRatio) / 1e18;
                deal(address(wrappedCollateralToken), reservePool, reservePoolWrapped);
            }

            // a leveraged mint reads the high edge of the price and the low edge of the rate
            (, uint256 p, uint256 r, ) = IWrappedPriceOracle(priceOracle).latestAnswer();
            Measures memory pre = _measure();
            uint256 snap = vm.snapshotState();
            uint256 mintedSteps = 0;
            {
                uint256 base = wrapped / steps;
                uint256 rem = wrapped % steps;
                uint256 acc = rem / 2; // “centre” the bumps
                uint sumpart = 0;
                for (uint256 i = 0; i < steps; ++i) {
                    acc += rem;
                    uint256 bump = 0;
                    if (acc >= steps) {
                        bump = 1;
                        acc -= steps;
                    }
                    uint256 part = base + bump;
                    if (part > 0) {
                        sumpart += part;
                        mintedSteps += _mintLeveragedStep(part, p);
                        // ------------------------------------------------------------------
                    }
                }
                assertEq(sumpart, wrapped, "ml integral step sum");
            }

            Measures memory postSteps = _measure();
            vm.revertToState(snap);
            vm.startPrank(user);
            uint256 minted = IMinter(minter).mintLeveragedToken(wrapped, user, 0);
            vm.stopPrank();
            // ------------------------------------------------------------------

            Measures memory post = _measure();

            assertApprox(post.userPegged, postSteps.userPegged, 0, 0, "ml integral user pegged");
            assertApprox(post.minterPegged, postSteps.minterPegged, 0, 0, "ml integral minter pegged");
            _assertMintLeveragedPath(pre, post, wrapped, minted, r, 1, "ml integral all");
            _assertMintLeveragedPath(pre, postSteps, wrapped, mintedSteps, r, steps, "ml integral steps");
            // The single call mints the record's gain at the residual's price, rounded down, as each split call did.
            assertEq(
                minted,
                Math.mulDiv(
                    (post.minterUnderlying - pre.minterUnderlying) * p,
                    pre.minterLeveraged,
                    pre.minterUnderlying * p - pre.minterPegged * 1 ether
                ),
                "ml integral all minted at the residual's price"
            );

            // The exact incentives of the two paths differ only where they cut the bounds they crossed. A leveraged
            // mint leaves the pegged balance alone. A split call starts from a record that each call before it
            // credited under one wei, plus one wrapped wei's worth (r), short: the kept wrapped and its worth are each
            // rounded down. Where the reserve caps a subsidy, each call before it also left the reserve under a
            // wrapped wei fuller than its exact subsidy would, which moves the cap by under r. The band walk cuts bound
            // B where the collateral offered reaches (B*Z - C*p) / (p * (1 - f)), or (1 + s) for a subsidy, or that
            // with the cap's remainder paid in full. So each of the `steps - 1` calls before a cut moves it by under
            // (1 + 2r) / (1 - f) collateral, f at most the dearest fee. A ratio on a bound is placed in the band
            // above, so no call starts in the wrong band.
            uint256 incentiveGap;
            {
                IMinter.IncentiveConfig memory schedule = IMinter(minter).config().mintLeveragedIncentiveConfig;
                incentiveGap = Math.ceilDiv(
                    Math.mulDiv(
                        _crossedBoundsGapE18(
                            schedule,
                            pre.collateralRatio,
                            Math.max(post.collateralRatio, postSteps.collateralRatio),
                            (steps - 1) * (1 ether + 2 * r),
                            0,
                            false
                        ),
                        1 ether,
                        1 ether - _dearestFee(schedule),
                        Math.Rounding.Ceil
                    ),
                    r
                );
            }
            // Each call's subsidy is its exact subsidy rounded down, or what the reserve has left: under a wei apart
            // per call, beyond the exact gap.
            assertApprox(
                post.reservePoolWrapped,
                postSteps.reservePoolWrapped,
                steps + incentiveGap,
                "ml integral subsidy wrapped"
            );
            // Each call's fee is the offer and the subsidy less the kept wrapped, which is rounded down once: within a
            // wei of its exact fee.
            assertApprox(post.feeWrapped, postSteps.feeWrapped, steps + 1 + incentiveGap, "ml integral fee wrapped");
            // Each call keeps its exact figure rounded down, and the exact subsidy it is kept on carries under a wei
            // per call of the reserve's own roundings.
            assertApprox(
                post.minterWrapped,
                postSteps.minterWrapped,
                2 * steps + incentiveGap,
                "ml integral minter wrapped"
            );
            // Splitting never credits more than the single mint: each step's credit is rounded down, and the lag that
            // leaves is only ever scaled - by the ratio of the collateral per input either side of each bound - so it
            // cannot change sign, and the split walk ends at or behind the single one.
            assertLe(
                postSteps.minterUnderlying,
                post.minterUnderlying,
                "ml integral split credits no more than the single mint"
            );
        }
    }

    /// @dev One call of a split leveraged mint, as the user. It mints what the minter defines: the record's gain at the
    ///      residual's price per leveraged token, at the price `p`, rounded down. Apart from the split loop only so
    ///      that loop fits the stack.
    function _mintLeveragedStep(uint256 part, uint256 p) internal returns (uint256 minted) {
        uint256 record = IMinter(minter).collateralTokenBalance();
        uint256 supply = IERC20(leveragedToken).totalSupply();
        vm.startPrank(user);
        minted = IMinter(minter).mintLeveragedToken(part, user, 0);
        vm.stopPrank();
        assertEq(
            minted,
            Math.mulDiv(
                (IMinter(minter).collateralTokenBalance() - record) * p,
                supply,
                record * p - IPeggedToken_v1(peggedToken).mintedBy(minter) * 1 ether
            ),
            "ml integral step minted at the residual's price"
        );
    }

    /// @dev A leveraged mint, path by path: it always takes the whole offer `wrapped`, delivers the `minted` leveraged
    ///      tokens it mints, and the minter keeps the offer and the subsidy the reserve sent, less the fee.
    function _assertMintLeveragedPath(
        Measures memory pre,
        Measures memory m,
        uint256 wrapped,
        uint256 minted,
        uint256 rate,
        uint256 calls,
        string memory name
    ) internal pure {
        assertEq(pre.userWrapped - m.userWrapped, wrapped, string.concat(name, " user wrapped"));
        assertEq(m.userLeveraged - pre.userLeveraged, minted, string.concat(name, " user leveraged"));
        assertEq(m.minterLeveraged - pre.minterLeveraged, minted, string.concat(name, " minter leveraged"));
        assertEq(
            wrapped + (pre.reservePoolWrapped - m.reservePoolWrapped),
            (m.minterWrapped - pre.minterWrapped) + (m.feeWrapped - pre.feeWrapped),
            string.concat(name, " wrapped conservation")
        );
        _assertCreditedAsKept(pre, m, rate, calls, name);
    }

    /// @dev A leveraged redemption, path by path: the redeemer is paid `returned`, the wrapped the minter released goes
    ///      to the redeemer and the fee receiver, and the supply falls by what the redeemer burned. Each call releases
    ///      its collateral rounded down to whole wrapped and the record gives up that collateral rounded up, so over
    ///      `calls` calls the record gives up at least what the wrapped released is worth at `rate`, and under a wrapped
    ///      wei's worth and a wei more per call.
    function _assertRedeemLeveragedPath(
        Measures memory pre,
        Measures memory m,
        uint256 returned,
        uint256 rate,
        uint256 calls,
        string memory name
    ) internal pure {
        uint256 released = pre.minterWrapped - m.minterWrapped;
        uint256 removed = pre.minterUnderlying - m.minterUnderlying;
        assertEq(m.userWrapped - pre.userWrapped, returned, string.concat(name, " user wrapped"));
        assertEq(released, returned + (m.feeWrapped - pre.feeWrapped), string.concat(name, " wrapped conservation"));
        assertEq(
            pre.userLeveraged - m.userLeveraged,
            pre.minterLeveraged - m.minterLeveraged,
            string.concat(name, " leveraged burned")
        );
        assertGe(
            removed,
            Math.mulDiv(released, rate, 1 ether, Math.Rounding.Ceil),
            string.concat(name, " record gave up less than the wrapped released is worth")
        );
        assertLe(
            removed,
            Math.mulDiv(released, rate, 1 ether) + calls * (Math.ceilDiv(rate, 1 ether) + 1),
            string.concat(name, " record gave up more than the wrapped released is worth, beyond its roundings")
        );
    }

    function redeemLeveragedIgnoreReturnZeroAmount(uint256 wrapped, address user) internal returns (uint256 minted) {
        try IMinter(minter).redeemLeveragedToken(wrapped, user, 0) returns (uint256 m) {
            minted = m;
        } catch (bytes memory reason) {
            // console2.log ("rl revert");
            // console2.logBytes(reason);
            (int256 feeRatio, , , , , ) = IMinter(minter).redeemLeveragedTokenDryRun(0);
            require(
                feeRatio == 1 ether &&
                    keccak256(reason) ==
                        keccak256(abi.encodeWithSelector(IMinter.ReturnZeroAmount.selector, wrappedCollateralToken)),
                "ReturnZeroAmount when redeem leveraged is disallowed is the only permitted revert"
            );
            minted = 0;
        }
    }

    function _redeemLeveraged(uint256 wrapped) internal virtual override {
        // REDEEM LEVERAGED INTEGRAL
        if (IMinter(minter).collateralRatio() > 1 ether) {
            // a leveraged redemption reads the low edge of the price and the high edge of the rate
            (uint256 p, , , uint256 r) = IWrappedPriceOracle(priceOracle).latestAnswer();
            uint256 lp = IMinter(minter).leveragedTokenPrice();
            // console2.log("lp = %s", lp);

            uint256 wrappedReturnedSteps = 0;
            uint256 leveraged = (wrapped * r * p) / (lp * 1e18);
            if (leveraged <= IMinter(minter).leveragedTokenBalance()) {
                Measures memory pre = _measure();
                uint256 snap = vm.snapshotState();
                {
                    uint256 base = leveraged / steps;
                    uint256 rem = leveraged % steps;
                    uint256 acc = rem / 2; // “centre” the bumps
                    uint sumpart = 0;
                    for (uint256 i = 0; i < steps; ++i) {
                        acc += rem;
                        uint256 bump = 0;
                        if (acc >= steps) {
                            bump = 1;
                            acc -= steps;
                        }
                        uint256 part = base + bump;
                        if (part > 0) {
                            sumpart += part;

                            vm.startPrank(user);
                            wrappedReturnedSteps += redeemLeveragedIgnoreReturnZeroAmount(part, user);
                            vm.stopPrank();
                            // ---------------------------------------------------------------------------------
                            // console2.log("lp (after step %s) = %s", i, IMinter(minter).leveragedTokenPrice());
                        }
                    }
                    assertApprox(sumpart, leveraged, 0, 0, "rl integral step sum");
                }

                Measures memory postSteps = _measure();
                vm.revertToState(snap);
                vm.startPrank(user);
                uint256 wrappedReturned = redeemLeveragedIgnoreReturnZeroAmount(leveraged, user);
                vm.stopPrank();
                // -----------------------------------------------------------------------------
                // console2.log("lp (after single step) = %s", IMinter(minter).leveragedTokenPrice());

                Measures memory post = _measure();

                assertApprox(post.userPegged, postSteps.userPegged, 0, 0, "rl integral user pegged");
                assertApprox(post.minterPegged, postSteps.minterPegged, 0, 0, "rl integral minter pegged");
                _assertRedeemLeveragedPath(pre, post, wrappedReturned, r, 1, "rl integral all");
                _assertRedeemLeveragedPath(pre, postSteps, wrappedReturnedSteps, r, steps, "rl integral steps");
                // A path burns less than it was offered only where its walk stopped at the disallowed band. A walk
                // that reaches the bound takes the collateral down to the bound's, which depends on the pegged balance
                // and the price alone. A split call can also find the collateral ratio already rounded down onto the
                // bound, which places it in the disallowed band: that path stops above the bound by under the last
                // digit of the collateral ratio, worth Z/price collateral. So two stopped paths end under that, and a
                // wei, apart.
                if (
                    pre.userLeveraged - post.userLeveraged < leveraged &&
                    pre.userLeveraged - postSteps.userLeveraged < leveraged
                ) {
                    assertApprox(
                        post.minterUnderlying,
                        postSteps.minterUnderlying,
                        Math.ceilDiv(pre.minterPegged, p) + 1,
                        "rl integral stopped paths end at the bound's record"
                    );
                }

                // The collateral the two paths remove differs by under (steps + 1) wei and the last digit of the
                // collateral ratio. Each call is priced at the residual per leveraged token, and the record gives up
                // its collateral rounded up: under a wei more than its claim, which lowers that price for the calls
                // after it. Each such wei falls only on the tokens still to redeem, so the split path's claims sum to
                // under `steps` wei less than the single one's. Where both stop, they stop at the bound's record,
                // under a wei and that last digit apart (above).
                // The exact fees differ by the fee on that collateral, at most the dearest fee, and by where the two
                // paths cut the bounds they crossed. A leveraged redemption leaves the pegged balance alone, so a cut
                // falls where the collateral reaches B*Z/p: each of the `steps - 1` calls before it moves it by under
                // a wei, the record's rounding. A call that starts where the collateral ratio rounds down onto B is
                // walked from the band below, which moves its cut by under the last digit more.
                {
                    // the last digit of the collateral ratio, in collateral at 1e18
                    uint256 lastDigitE18 = Math.mulDiv(pre.minterPegged, 1 ether, p, Math.Rounding.Ceil);
                    uint256 feeGapE18;
                    {
                        IMinter.IncentiveConfig memory schedule = IMinter(minter)
                            .config()
                            .redeemLeveragedIncentiveConfig;
                        feeGapE18 =
                            _crossedBoundsGapE18(
                                schedule,
                                pre.collateralRatio,
                                Math.min(post.collateralRatio, postSteps.collateralRatio),
                                (steps - 1) * 1 ether + lastDigitE18,
                                0,
                                false
                            ) +
                            Math.mulDiv(
                                _dearestFee(schedule),
                                (steps + 1) * 1 ether + lastDigitE18,
                                1 ether,
                                Math.Rounding.Ceil
                            );
                    }
                    // Each call's fee is its collateral and its payout each rounded down to whole wrapped: within a
                    // wei of its exact fee.
                    assertApprox(
                        post.feeWrapped,
                        postSteps.feeWrapped,
                        steps + 1 + Math.ceilDiv(feeGapE18, r),
                        "rl integral fee wrapped"
                    );
                    // Each call's payout is its collateral less its exact fee, rounded down to whole wrapped.
                    assertApprox(
                        wrappedReturned,
                        wrappedReturnedSteps,
                        steps + Math.ceilDiv((steps + 1) * 1 ether + lastDigitE18 + feeGapE18, r),
                        "rl integral returned"
                    );
                }

                // The leveraged price is not an independent quantity — it is read back from the state the
                // assertions above have just bounded, so its tolerance is theirs propagated through
                //   leveragedPrice = (underlyingCollateral * price - peggedBalance * peggedPrice) / leveraged
                // Differentiating: a wei of underlying collateral moves the price by price/leveraged, and a
                // wei of leveraged balance moves it by leveragedPrice/leveraged. That amplification is why a
                // bare wei count cannot hold here: at a 1-billionth price with a leveraged balance of ~1e8
                // the collateral term alone is ~9 wei of price per wei of collateral. The two records differ by
                // under 2 * steps wei - the collateral removed by under `steps`, and each call's record by under a
                // wei more - or, where both stop, by under a wei and the last digit of the collateral ratio, Z/price.
                // The leveraged term uses the MEASURED difference in the supply, which a stopped walk's share
                // rounded up sets. So this check does not test how many tokens a redemption burns: a partial fill's
                // burn is tested call by call in Minter_redeemLeveraged.t.sol. Two further wei cover each path's own
                // floor in leveragedTokenPrice.
                if (lp != 1 ether) {
                    uint256 leveragedPriceTolerance;
                    {
                        uint256 leveragedBalance = Math.max(post.minterLeveraged, 1);
                        leveragedPriceTolerance =
                            Math.ceilDiv((2 * steps + 1) * p + pre.minterPegged, leveragedBalance) +
                            Math.ceilDiv(
                                post.leveragedPrice *
                                    (Math.max(post.minterLeveraged, postSteps.minterLeveraged) -
                                        Math.min(post.minterLeveraged, postSteps.minterLeveraged)),
                                leveragedBalance
                            ) +
                            2;
                    }
                    assertApprox(
                        post.leveragedPrice,
                        postSteps.leveragedPrice,
                        leveragedPriceTolerance,
                        0,
                        "rl integral leveraged price"
                    );
                }
            } else {
                // console2.log ("skip leveraged=%s, balance=%s", leveraged, IMinter(minter).leveragedTokenBalance());
            }
        } else {
            // console2.log ("skip CR=%s", IMinter(minter).collateralRatio());
        }
    }
}

contract TestMinterIntegralFixedFees is TestMinterIntegralFees {
    function setUpConfig() internal virtual override {
        setUp_config_flatWide();
    }
}

contract TestMinterIntegralDisallowSubsidyNoReserve is TestMinterIntegralFees {
    function setUpConfig() internal virtual override {
        setUp_config_flatDisallowSubsidyWide();
    }
}

contract TestMinterIntegralDisallowSubsidyNoReserveCounterexample is TestMinterIntegralDisallowSubsidyNoReserve {
    /// @notice A leveraged redemption, from the widest market, that both paths stop at the disallowed band.
    /// @dev A split call finds the collateral ratio already rounded down onto the bound, 1.1 plus 1e-22, so it is
    ///      walked from the disallowed band and redeems nothing. The split path stops 99,999,917 wei of collateral above
    ///      the single call's, under the ratio's last digit, and its fee is 1,199,999 wrapped wei less: the band's
    ///      1.2% of that collateral.
    function test_redeemLeveragedRange_stoppedOnTheBoundCounterexample() public {
        test_redeemLeveragedRange_(
            855,
            115792089237316195423570985008687907853269984665640564039457584007913129639935,
            115792089237316195423570985008687907853269984665640564039457584007913129639932
        );
    }
}

contract TestMinterIntegralSubsidyNoReserve is TestMinterIntegralFees {
    function setUpConfig() internal virtual override {
        setUp_config_flatSubsidyWide();
    }
}

contract TestMinterIntegralSubsidyLimitedReserve is TestMinterIntegralSubsidyNoReserve {
    function setUp() public virtual override {
        super.setUp();
        subsidyLimitRatio = 0.005 ether;
    }
}

contract TestMinterIntegralSubsidyDisallowForwardLimitedReserve is TestMinterIntegralSubsidyLimitedReserve {
    function setUpConfig() internal virtual override {
        setUp_config_directionalDisallowSubsidyWide();
    }
}

contract TestMinterIntegralSubsidyDisallowReverseLimitedReserve is TestMinterIntegralSubsidyLimitedReserve {
    function setUp() public virtual override {
        super.setUp();
        reverseDirection = true;
    }

    function setUpConfig() internal virtual override {
        setUp_config_reverseDirectionalDisallowSubsidyWide();
    }
}

contract TestMinterIntegralDisallowSubsidyVariableNoReserve is TestMinterIntegralFees {
    function setUpConfig() internal virtual override {
        setUp_config_directionalDisallowSubsidyWide();
    }
}

contract TestMinterIntegralDisallowSubsidyReverseVariableNoReserve is TestMinterIntegralFees {
    function setUp() public virtual override {
        super.setUp();
        reverseDirection = true;
    }

    function setUpConfig() internal virtual override {
        setUp_config_reverseDirectionalDisallowSubsidyWide();
    }
}

contract TestMinterIntegralDisallowSubsidyInexhaustableReserve is TestMinterIntegralFees {
    function setUp() public virtual override {
        super.setUp();
        deal(address(wrappedCollateralToken), reservePool, 1e50);
    }

    function setUpConfig() internal virtual override {
        setUp_config_flatDisallowSubsidyWide();
    }

    function _mintPegged(uint256 wrapped) internal virtual override {
        super._mintPegged(wrapped);
    }

    function _redeemPegged(uint256 wrapped) internal virtual override {
        super._redeemPegged(wrapped);
        assertGt(IERC20(wrappedCollateralToken).balanceOf(reservePool), 0, "rp reserve left");
    }

    function _mintLeveraged(uint256 wrapped) internal virtual override {
        super._mintLeveraged(wrapped);
        assertGt(IERC20(wrappedCollateralToken).balanceOf(reservePool), 0, "ml reserve left");
    }

    function _redeemLeveraged(uint256 wrapped) internal virtual override {
        super._redeemLeveraged(wrapped);
    }
}

contract TestMinterIntegralVariableFees is TestMinterIntegralFees {
    function setUpConfig() internal virtual override {
        setUp_config_directionalWide();
    }
}

contract TestMinterIntegralReverseVariableFees is TestMinterIntegralFees {
    function setUp() public virtual override {
        super.setUp();
        reverseDirection = true;
    }

    function setUpConfig() internal virtual override {
        setUp_config_reverseDirectionalWide();
    }
}

// -------- Directional + limited reserve under extreme p/r (integral) --------

contract TestMinterIntegralDisallowSubsidyForwardLimitedReserveRate1Million is TestMinterIntegralFees {
    function setUp() public virtual override {
        super.setUp();
        subsidyLimitRatio = 0.005 ether;

        // p=1e18, r=1e12
        price = measurePrice = 1e18;
        rate = measureRate = 1e12;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
    function setUpConfig() internal virtual override {
        setUp_config_directionalDisallowSubsidyWide();
    }
}

/// @notice A mint in the 1-million-rate regime that runs to completion instead of reaching the disallow.
contract TestMinterIntegralDisallowSubsidyForwardLimitedReserveRate1MillionCounterexample is
    TestMinterIntegralDisallowSubsidyForwardLimitedReserveRate1Million
{
    function test_mintPeggedRange_freeIntegralCounterexample() public {
        test_mintPeggedRange_(1, 47330819957767311596, 249077380139801647028);
    }
}

contract TestMinterIntegralDisallowSubsidyReverseLimitedReservePrice1Billionth is TestMinterIntegralFees {
    function setUp() public virtual override {
        super.setUp();
        subsidyLimitRatio = 0.005 ether;

        // p = 1e9, r = 1e18
        price = measurePrice = 1e9;
        rate = measureRate = 1e18;
        MockWrappedPriceOracle(priceOracle).setLatestAnswer(price, rate);
    }
    function setUpConfig() internal virtual override {
        setUp_config_reverseDirectionalDisallowSubsidyWide();
    }
}

/// @notice A mint that the disallow band cuts short, pinned as a concrete case in the 1-billionth price regime.
/// @dev At price = 1e9 the whole pegged balance is of order 100 wei, so the single pegged token each call
///      floors away is a ~1% effect on the collateral ratio, and the band formula's 1/(collateralRatio - 1)
///      amplifies it roughly tenfold into collateral space. The one-shot and stepped paths therefore end more
///      than 2x apart on every collateral quantity while both sit correctly just above the boundary — the case
///      that shows why the two paths must be measured against the boundary rather than against each other.
contract TestMinterIntegralDisallowSubsidyReverseLimitedReservePrice1BillionthCounterexample is
    TestMinterIntegralDisallowSubsidyReverseLimitedReservePrice1Billionth
{
    function test_mintPeggedRange_fuzzerCounterexample() public {
        test_mintPeggedRange_(
            1100000000,
            7000000000000000000000000000000,
            31339120015659977296301540324318937502835777748535408418239164074840765235199
        );
    }

    /// @notice A mint in the same regime that runs to completion instead of reaching the disallow.
    function test_mintPeggedRange_freeIntegralCounterexample() public {
        test_mintPeggedRange_(1, 47330819957767311596, 249077380139801647028);
    }

    /// @notice A mint in the same regime that runs to completion across a fee band's bound.
    /// @dev One of the split mint's calls rounds away a pegged wei before the call that crosses the bound. That moves
    ///      the fee by 3.5 million wrapped wei, a quarter of a billionth of it: the cut shift `_crossedBoundsGapE18`
    ///      bounds, which no bound in proportion to the state admits.
    function test_mintPeggedRange_bandCrossingCounterexample() public {
        test_mintPeggedRange_(123456789000000000000, 50000000000000000000, 1599999999999999999);
    }

    /// @notice A mint so small in this regime that the pegged it yields is a handful of wei.
    function test_mintPeggedRange_dustPeggedCounterexample() public {
        test_mintPeggedRange_(20000000000000000000, 4000000000000000000, 3004348331);
    }

    /// @notice A leveraged redeem in the same regime, where the leveraged price is the sensitive quantity.
    function test_redeemLeveragedRange_counterexample() public {
        test_redeemLeveragedRange_(18172277342277, 213875265989267128, 1);
    }
}

// --------------------------- Dust rounding stress ---------------------------

contract TestMinterIntegralDustRounding_ is TestMinterIntegralFees {
    function setUp() public virtual override {
        super.setUp();
        // Increase granularity to stress rounding in integral vs single-shot
        steps *= 20;
    }
    function setUpConfig() internal virtual override {
        setUp_config_directionalWide();
    }
}
