// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Vm} from "forge-std/Vm.sol";

import {BaoFactoryTestLib} from "@bao-test/BaoFactoryTestLib.sol";
import {DeploymentState} from "@bao-script/deployment/DeploymentState.sol";
import {DeploymentTypes} from "@bao-script/deployment/DeploymentTypes.sol";
import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {ConfigPeg} from "@harbor-script/config/pegs/ConfigPeg.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {HarborDeployRun} from "@harbor-script/src/HarborDeployRun.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";
import {MockWrappedPriceOracle} from "@harbor-test/mocks/MockWrappedPriceOracle.sol";

/// @notice A Harbor deployment run held by a test: a `HarborDeployRun`, cut to what the test asks for, with what a test
///         needs once it has run - the factory made usable, the addresses of a market it built, and a settable mock in
///         place of the one dependency it does not deploy, the price oracle.
/// @dev A test HOLDS one - `new HarborTestDeployRun(owner, treasury, "prefix", "mainnet", cut)`, or a subclass that fixes
///      the identity and states what it deploys (`MarketDeployRun`) - as `HarborDeployRun` describes.
///
///      This is deliberately NOT a `BaoTest`: `new` on a `BaoTest` would instantiate a whole test contract per run.
///
///      The cut is IDENTITY too, the least of all a per-call choice: the deploy's phases are fixed and only the middle
///      one is open to it, so a cut chosen by a call could reach that phase only through state one call leaves for the
///      next. The price oracles a test's run reads are its own: it gives its salt prefix as theirs.
contract HarborTestDeployRun is HarborDeployRun {
    // The well-known forge cheatcode address, referenced directly: this is not a test contract.
    Vm private constant _vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    /// @notice Which of a market's contracts a run deploys: the cut of production's deploy a test asks for, so that it
    ///         stands up what it needs and builds nothing by hand. Each cut names its contracts outright - it is not
    ///         "everything up to here", which is what lets one skip contracts production deploys before others.
    ///         With each, the peg's pegged token when the deploy is asked for it.
    enum Cut {
        Minter, // the market's leveraged token, its reserve pool and its minter
        MinterAndGenesis, // ... and its genesis contract, without the stability pools or their manager
        CollateralPool, // the minter's cut and the stability pool that takes wrapped collateral
        BothPools, // ... and the one that takes the leveraged token
        Market, // ... and the manager that coordinates the two
        Whole // production's own deploy: whatever production deploys
    }

    /// @notice What this run deploys of each market it is given.
    Cut public immutable cut;

    constructor(
        address owner_,
        address treasury_,
        string memory saltPrefix_,
        string memory network_,
        Cut cut_
    ) HarborDeployRun(owner_, treasury_, saltPrefix_, saltPrefix_, network_) {
        cut = cut_;
    }

    /// @dev Phase 2 of the deploy run, cut to this run's `cut` - the only phase a run may change, so the state it
    ///      starts from and the handover of ownership after it are production's whatever the cut. `Whole` is
    ///      production's own phase 2. Every other cut deploys, for each market, the contracts it names by the
    ///      framework's own deploy functions in production's order, each of which configures its contract and grants
    ///      its roles; the one order that matters is a constructor reading another contract, which is why the minter
    ///      comes before Genesis and the pools.
    function _deployAndConfigure(
        DeploymentTypes.State memory state,
        ConfigPeg peg,
        Config_MinterMarket[] memory allMarkets,
        bool deployPeg,
        Config_MinterMarket[] memory marketsToDeploy
    ) internal virtual override {
        if (cut == Cut.Whole) {
            super._deployAndConfigure(state, peg, allMarkets, deployPeg, marketsToDeploy);
        } else {
            if (deployPeg) {
                deployPeggedTokenWithMarkets(state, peg, allMarkets);
            }
            for (uint256 i = 0; i < marketsToDeploy.length; i++) {
                Config_MinterMarket market = marketsToDeploy[i];
                _deployLeveragedTokenWithRoles(state, market);
                deployReservePool(state, market);
                deployMinter(state, market);
                if (cut == Cut.MinterAndGenesis) {
                    deployGenesis(state, market);
                }
                if (cut == Cut.CollateralPool || cut == Cut.BothPools || cut == Cut.Market) {
                    deployStabilityPool(StabilityPoolType.Collateral, state, market);
                }
                if (cut == Cut.BothPools || cut == Cut.Market) {
                    deployStabilityPool(StabilityPoolType.Leveraged, state, market);
                }
                if (cut == Cut.Market) {
                    deployStabilityPoolManager(state, market);
                }
            }
        }
    }

    /// @notice Deploy the repayment contract for the rebalance dilution exploits, with `debts` owed to `accounts` in
    ///         `token`, and hand it to the run's owner.
    /// @dev The public face of the `Repayment` mixin's `deployRepayment`, for the same reason `deploy` exists: a run is
    ///      driven from outside. It is not part of a peg's deployment, so it builds its own fresh state, as a run with
    ///      nothing to persist does.
    function deployRepayment(
        address token,
        string memory name_,
        string memory symbol_,
        address[] memory accounts,
        uint256[] memory debts
    ) public returns (address repayment) {
        DeploymentTypes.State memory state = DeploymentState.fresh(saltPrefix(), network());
        state.baoFactory = baoFactory();
        repayment = deployRepayment(state, rebalanceDilutionRepaymentKey(), token, name_, symbol_, accounts, debts);
        _transferAllOwnerships();
    }

    /// @notice Deploy the singleton BaoFactory if needed and register THIS run as a factory operator.
    /// @dev Idempotent, and called by the run itself, which is what will call `factory.deploy`:
    ///      `BaoFactoryTestLib.ensureBaoFactory` is `internal`, so it inlines and `address(this)` is this run.
    ///
    ///      Call it AFTER selecting a fork: a fork switch resets the operator registration.
    function ensureFactory() public returns (address factory) {
        return BaoFactoryTestLib.ensureBaoFactory();
    }

    /// @notice The market's minter holds no code: this run has not deployed it.
    error MinterNotDeployed(address minter);

    /// @notice The market's minter reads its price from an address other than the one this run predicts for its
    ///         oracle.
    error MinterReadsAnotherOracle(address minter, address wired, address predicted);

    /// @notice The addresses of `config`'s market, which this run has deployed: the deploy's own (`marketAddresses`),
    ///         from which it built the market. Reverts on a market this run has not deployed.
    function deployedMarketAddresses(Config_MinterMarket config) public returns (MarketAddresses memory addresses) {
        _deployedMinter(config);
        addresses = marketAddresses(config);
    }

    /// @notice Put a settable mock price oracle where this run wired `config`'s minter to read its price, and return
    ///         its address.
    /// @dev The price oracle is the one dependency a run does not deploy - production deploys it separately - and the
    ///      deploy wires the minter to its predicted address while that address is still codeless. So this is called
    ///      AFTER the deploy, and checks it: the minter must be deployed, and must read exactly the predicted address,
    ///      or a mock put there would never be read.
    ///
    ///      `vm.etch` copies code, not storage, so the mock would arrive answering zeros and an empty quote name, its
    ///      constructor never having run. Its state is restored from a mock constructed here, so the two cannot drift.
    function installMockPriceOracle(Config_MinterMarket config) public returns (address oracle) {
        address minter = _deployedMinter(config);
        oracle = wrappedPriceOracleAddress(config);
        address wired = IMinter(minter).priceOracle();
        if (wired != oracle) {
            revert MinterReadsAnotherOracle(minter, wired, oracle);
        }

        MockWrappedPriceOracle template = new MockWrappedPriceOracle();
        _vm.etch(oracle, address(template).code);
        (uint256 minPrice, uint256 maxPrice, uint256 minRate, uint256 maxRate) = template.latestAnswer();
        MockWrappedPriceOracle(oracle).setLatestAnswer(minPrice, maxPrice, minRate, maxRate);
        MockWrappedPriceOracle(oracle).setQuoteName(template.quoteName());
    }

    /// @dev `config`'s minter; reverts if this run has not deployed it.
    function _deployedMinter(Config_MinterMarket config) private returns (address minter) {
        minter = minterAddress(config);
        if (minter.code.length == 0) {
            revert MinterNotDeployed(minter);
        }
    }
}
