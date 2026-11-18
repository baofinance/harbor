// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {UnsafeUpgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IBaoOwnable} from "@bao/interfaces/IBaoOwnable.sol";
import {IBaoRoles} from "@bao/interfaces/IBaoRoles.sol";

import {IStabilityPool} from "@harbor/interfaces/IStabilityPool.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {StabilityPool_v2} from "@harbor/minter/StabilityPool_v2.sol";

import {TestStabilityPoolSetUp} from "@harbor-test/StabilityPool.t.sol";
import {StabilityPoolActions} from "@harbor-test/harness/StabilityPoolActions.sol";

/// @title TestStabilityPoolV2SetUp
/// @notice The pool suites' setup with the collateral pool on StabilityPool_v2, the implementation the mainnet pools
///         ran before they were paused, for the suites that start from a v2 pool.
abstract contract TestStabilityPoolV2SetUp is TestStabilityPoolSetUp {
    /// @dev Liquidates the pool as its rebalancer, with the amounts each test states.
    StabilityPoolActions internal poolActions;

    /// @dev Builds a pool on StabilityPool_v2, what the mainnet proxies ran. Deliberately a hand-built fixture rather
    ///      than a deploy: the deploy stands up the current version, and nothing in production produces a v2 pool any
    ///      more.
    function _setupStabilityPoolV2(address liquidationToken) internal returns (address stabilityPool) {
        stabilityPool = UnsafeUpgrades.deployUUPSProxy(
            address(
                new StabilityPool_v2(
                    minter,
                    liquidationToken,
                    marketConfig.stabilityPoolWithdrawalDelay(),
                    marketConfig.stabilityPoolWithdrawalPeriod(),
                    marketConfig.aboutADollarInPegged()
                )
            ),
            abi.encodeCall(
                StabilityPool_v2.initialize,
                (owner(), marketConfig.stabilityPoolEarlyWithdrawalFeeRatio(), treasury())
            )
        );

        IBaoRoles(stabilityPool).grantRoles(
            rewardManager,
            IMultipleRewardDistributor(stabilityPool).REWARD_MANAGER_ROLE()
        );
        IBaoRoles(stabilityPool).grantRoles(
            rewardDepositor,
            IMultipleRewardDistributor(stabilityPool).REWARD_DEPOSITOR_ROLE()
        );
        IBaoRoles(stabilityPool).grantRoles(rebalancer, IStabilityPool(stabilityPool).REBALANCER_ROLE());

        IMultipleRewardDistributor(stabilityPool).registerRewardToken(liquidationToken);
        IMultipleRewardDistributor(stabilityPool).registerRewardToken(steam);
        if (liquidationToken != wrappedCollateralToken) {
            IMultipleRewardDistributor(stabilityPool).registerRewardToken(wrappedCollateralToken);
        }

        IBaoOwnable(stabilityPool).transferOwnership(owner());
    }

    function setUp() public virtual override {
        super.setUp();

        // The suites start FROM v2, so the pool under test has to BE a v2. The deploy above stands up a current one;
        // replace it, and re-point the depositor approvals the base granted against the old address.
        stabilityPoolCollateral = _setupStabilityPoolV2(wrappedCollateralToken);
        vm.label(stabilityPoolCollateral, "stabilityPoolCollateral(v2)");

        vm.startPrank(user1);
        IERC20(peggedToken).approve(stabilityPoolCollateral, type(uint256).max);
        vm.stopPrank();
        vm.startPrank(user2);
        IERC20(peggedToken).approve(stabilityPoolCollateral, type(uint256).max);
        vm.stopPrank();

        poolActions = new StabilityPoolActions(stabilityPoolCollateral, rebalancer);
    }

    /// @dev Liquidate the pool while it is v2: `assets` of its pegged taken and `returned` of wrapped collateral paid,
    ///      then v2's two-argument `notifyLiquidation`, which credits the pool's own LIQUIDATION_TOKEN. The sweep and the
    ///      payment go through the driver, whose calls v2 carries too.
    function _liquidateOnV2(uint256 assets, uint256 returned) internal {
        poolActions.sweepAndFund(wrappedCollateralToken, assets, returned);
        vm.startPrank(rebalancer);
        IStabilityPool(stabilityPoolCollateral).notifyLiquidation(assets, returned);
        vm.stopPrank();
    }

    /// @dev Deposit `amount` of `token` as a reward, as the pool's reward depositor: deal it, approve, `depositReward`.
    function _depositReward(address token, uint256 amount) internal {
        deal(token, rewardDepositor, amount);
        vm.startPrank(rewardDepositor);
        IERC20(token).approve(stabilityPoolCollateral, amount);
        IMultipleRewardDistributor(stabilityPoolCollateral).depositReward(token, amount);
        vm.stopPrank();
    }

    /// @dev Deposit pegged tokens into the stability pool for a user, through the base `IStabilityPool`, whose
    ///      `deposit` v2 implements and every later version carries.
    function _deposit(address user, uint256 amount) internal {
        deal(peggedToken, user, amount);
        vm.startPrank(user);
        IStabilityPool(stabilityPoolCollateral).deposit(amount, user, 0);
        vm.stopPrank();
    }
}
