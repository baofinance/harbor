// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {Script} from "forge-std/Script.sol";

import {HarborDeployStack} from "@harbor-script/src/HarborDeployStack.sol";
import {ConfigPeg} from "@harbor-script/config/pegs/ConfigPeg.sol";
import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";

/// @notice One Harbor deployment run: who owns it, where its fees go, its salt namespace, the salt namespace the price
///         oracles it reads were deployed under, and its network.
/// @dev An INSTANCE is a run, and its user HOLDS one - `new HarborDeployRun(owner, treasury, "prefix", "oracles",
///      "mainnet")` - and drives it from outside: construct it, then tell it to deploy. A check holds one to deploy
///      markets beside the ones it checks; a test holds `HarborTestDeployRun`, which adds what a test needs. Two
///      things follow from the run being an object rather than a base of its user:
///
///      **Independent deployments.** A user needing MORE THAN ONE - two pegs, or two minter markets whose salt
///      namespaces must not collide - holds two. Each carries its own `FactoryDeployer` state, so each is a
///      separate run, exactly as they are in production.
///
///      **Compiled once.** The deploy framework is a large body of code. Inherited, it is compiled into every
///      contract that inherits it and the optimizer processes each copy; held, it is compiled into the run alone, and
///      its user carries only the run's creation code.
///
///      The deploy it runs is production logic, and neither it nor `HarborDeployStack` inherits test code.
///
///      The five constructor values are IDENTITY: what this run IS, fixed before it starts and constant throughout.
///      None of them is a per-call choice, so none of them belongs in a deploy signature. Because they are inputs
///      rather than invented here, two runs cannot accidentally share an owner, a fee receiver, or a salt namespace.
///
///      The run calls `factory.deploy`, so it must be a factory operator before it deploys: a test's run registers
///      itself (`HarborTestDeployRun.ensureFactory`), and a check registers the run it holds
///      (`BaoFactoryForkLib.registerOperator`).
///
///      `Script` marks it, for forge, as code scripts and tests run and nothing deploys, so `forge build --sizes` omits it.
contract HarborDeployRun is Script, HarborDeployStack {
    /// @dev Who owns every proxy this run deploys, and who its `onlyOwner` calls must come from once the run
    ///      has handed ownership over. Production returns the Harbor multisig; a test names its own so it can
    ///      prank as it.
    address private immutable _owner;

    /// @dev Where this run's deployments send fees. Distinct from `_owner` by construction - production
    ///      returns the same address for both, which would leave a test measuring one balance for two
    ///      purposes: fees arriving, and the owner's own holdings.
    address private immutable _treasury;

    /// @dev Strings cannot be immutable, so these are set once in the constructor and never written again.
    string private _saltPrefix;
    string private _network;

    constructor(
        address owner_,
        address treasury_,
        string memory saltPrefix_,
        string memory oracleSaltPrefix_,
        string memory network_
    ) {
        _owner = owner_;
        _treasury = treasury_;
        _saltPrefix = saltPrefix_;
        _network = network_;
        _setOracleSaltPrefix(oracleSaltPrefix_);
    }

    function owner() public view override returns (address) {
        return _owner;
    }

    function treasury() public view override returns (address) {
        return _treasury;
    }

    /// @dev Overrides `FactoryDeployer`'s accessor, which is `virtual` for exactly this. Answering from
    ///      constructor state means every address prediction resolves before any deploy call has run, so a
    ///      user can take a predicted address the moment it has an instance.
    function saltPrefix() public view override returns (string memory) {
        return _saltPrefix;
    }

    /// @dev The counterpart of `saltPrefix()`, which lives in `FactoryDeployer`. This one has no base to
    ///      override yet because `network` is still a deploy-call parameter there.
    function network() public view returns (string memory) {
        return _network;
    }

    /// @notice Run this deployment: the peg's pegged token if asked for, then each market named.
    /// @dev The public face of `deployHarborForPeg`, which is `internal`. A run is driven from OUTSIDE -
    ///      construct it, then tell it to deploy - and an internal function cannot be reached that way, so
    ///      without this an instance could be built but never used.
    ///
    ///      Identity is not a parameter here: the salt prefixes and network came from the constructor, so the
    ///      only inputs are what this particular run deploys.
    function deploy(
        ConfigPeg peg,
        Config_MinterMarket[] memory allMarkets,
        bool deployPeg,
        Config_MinterMarket[] memory marketsToDeploy
    ) public {
        deployHarborForPeg(saltPrefix(), peg, allMarkets, network(), deployPeg, marketsToDeploy);
    }
}
