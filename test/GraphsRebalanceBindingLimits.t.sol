// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {IHarborRoles} from "@bao/interfaces/IHarborRoles.sol";

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IPeggedToken_v1} from "@harbor/interfaces/IPeggedToken_v1.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {IStabilityPoolManager_v2} from "@harbor/interfaces/IStabilityPoolManager_v2.sol";

import {GraphTestBase} from "@bao-test/GraphTestBase.t.sol";
import {TestStabilityPoolManagerSetUp} from "@harbor-test/StabilityPoolManager.t.sol";

/// @notice Graphs what stops a rebalance short, against the size of the stability pools.
///
/// A rebalance asks the minter how much pegged it must give up to bring the collateral ratio back to the
/// rebalance threshold, and then three things can make it give up less: a pool's `maxAssetLoss`, its deposits
/// above its minimum supply; a pool's `maxLiquidationReward`, the most reward it can credit in one liquidation;
/// and neither pool can hand over pegged it does not hold. This graph sweeps
/// the pools' pegged holdings over a four-hundredfold range and records, at each size, what was asked
/// for, what the pools could lose, what was actually taken, and where the collateral ratio ended up.
///
/// The market starts each point below the floor, `MINIMUM_COLLATERAL_RATIO`, a collateral ratio of `K/(K-1)`,
/// where it sells no leverage. So every rebalance first takes both pools' pegged by the collateral route towards
/// the floor, and converts towards the threshold only from the floor. What it answers is how large the pools must
/// be for one rebalance to lift the market out from below the floor: until they are, `maxAssetLoss` binds and the
/// market is left below the floor, where the next rebalance starts the same way.
///
/// The ask recorded is the minter's answer for both legs from the start (`redeemPeggedForCollateralRatio`).
/// Below the floor the rebalance cannot convert, so by the collateral route it takes more than that ask.
/// Every number is measured: the amounts come from the contracts' own views before the call and from the
/// call's own return afterwards.
contract TestGraphsRebalanceBindingLimits is GraphTestBase, TestStabilityPoolManagerSetUp {
    /// @dev Collateral behind each side at deployment. Large against the pools' minimum supply, so that
    ///      pool size has a four-hundredfold range to be swept over rather than the tenfold one a small
    ///      market would allow.
    uint256 private constant COLLATERAL_EACH_SIDE = 1000 ether;

    uint256 private constant FIRST_POOL_SHARE = 0.002 ether;
    uint256 private constant LAST_POOL_SHARE = 1 ether;

    string private file;

    function setUpConfig() internal virtual override {
        setUp_config_likely();
    }

    function setUp() public virtual override {
        super.setUp();
        setUp_collateral(COLLATERAL_EACH_SIDE, COLLATERAL_EACH_SIDE, address(this));
        deal(address(wrappedCollateralToken), address(this), 100_000 ether);
        IERC20(wrappedCollateralToken).approve(minter, type(uint256).max);
        IERC20(peggedToken).approve(minter, type(uint256).max);
        IERC20(peggedToken).approve(stabilityPoolCollateral, type(uint256).max);
        IERC20(peggedToken).approve(stabilityPoolLeveraged, type(uint256).max);
        vm.startPrank(owner());
        IHarborRoles(minter).grantRoles(address(this), zeroFeeRole);
        vm.stopPrank();

        file = openFile(
            "rebalance_binding_limits",
            sa(
                "pool anchor holdings per anchor token outstanding",
                "anchor needed to reach the threshold",
                "anchor the pools are allowed to lose",
                "anchor actually taken",
                "collateral ratio after the rebalance"
            )
        );
    }

    function test_whatStopsARebalanceShort() public {
        // Four tenths of the way from the peg to the floor: the leverage ratio here is about two and a half times
        // `MAX_LEVERAGE_RATIO`, so every rebalance graphed starts where the market sells none.
        uint256 distressedCollateralRatio = marketActions.collateralRatioBandsAboveThePeg(0.4 ether);

        for (uint256 share = FIRST_POOL_SHARE; share <= LAST_POOL_SHARE; share = (share * 3) / 2) {
            uint256 snapshot = vm.snapshotState();

            uint256 peggedOutstanding = IPeggedToken_v1(peggedToken).mintedBy(minter);
            uint256 perPool = Math.mulDiv(peggedOutstanding, share, 2 ether);
            IStabilityPool_v3(stabilityPoolCollateral).deposit(perPool, address(this), 0);
            IStabilityPool_v3(stabilityPoolLeveraged).deposit(perPool, address(this), 0);

            marketActions.setCollateralRatioByPrice(distressedCollateralRatio);
            assertFalse(IMinter_v3(minter).leveragedMintable(), "each point starts where the market sells no leverage");

            // What the threshold asks for, with the pools' own limits taken off: the same view the
            // rebalance uses, against the manager's own threshold, with the `maxCollateralPegged` and
            // `maxLeveragedPegged` arguments opened up so the answer is the full ask.
            (uint256 askCollateral, uint256 askLeveraged) = IMinter_v3(minter).redeemPeggedForCollateralRatio(
                IStabilityPoolManager_v2(stabilityPoolManager).rebalanceThreshold(),
                type(uint256).max,
                type(uint256).max,
                IERC20(peggedToken).balanceOf(stabilityPoolCollateral),
                IERC20(peggedToken).balanceOf(stabilityPoolLeveraged)
            );
            uint256 allowedToLose = IStabilityPool_v3(stabilityPoolCollateral).maxAssetLoss() +
                IStabilityPool_v3(stabilityPoolLeveraged).maxAssetLoss();

            uint256 taken = IStabilityPoolManager_v2(stabilityPoolManager).rebalance(bountyReceiver, 0);

            writeLine(
                file,
                ua(
                    Math.mulDiv(
                        IERC20(peggedToken).balanceOf(stabilityPoolCollateral) +
                            IERC20(peggedToken).balanceOf(stabilityPoolLeveraged) +
                            taken,
                        1 ether,
                        peggedOutstanding
                    ),
                    askCollateral + askLeveraged,
                    allowedToLose,
                    taken,
                    IMinter(minter).collateralRatio()
                )
            );

            vm.revertToStateAndDelete(snapshot);
        }
        vm.closeFile(file);
    }
}
