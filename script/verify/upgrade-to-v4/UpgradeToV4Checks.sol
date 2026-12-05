// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {DeployedCodeLib} from "@bao-script/snap/DeployedCodeLib.sol";
import {DeploymentCheckLib} from "@bao-script/snap/DeploymentCheckLib.sol";
import {DeploymentSnapLib} from "@bao-script/snap/DeploymentSnapLib.sol";
import {NodeCheck} from "@bao-script/snap/NodeCheck.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {CheckNamesLib} from "@harbor-script/verify/CheckNamesLib.sol";
import {AnchorsUpgradeSetUp} from "@harbor-script/verify/upgrade-to-v4/AnchorsUpgradeSetUp.sol";
import {EmptyMarketsOpenOnV4Checks} from "@harbor-script/verify/upgrade-to-v4/EmptyMarketsOpenOnV4Checks.sol";
import {
    UpgradedMarketsMatchANativeDeployChecks
} from "@harbor-script/verify/upgrade-to-v4/UpgradedMarketsMatchANativeDeployChecks.sol";

/// @title UpgradeToV4NodeChecks
/// @notice What the checks of an anchor's 1.4 upgrade read on a node share: the anchor's contracts, the addresses their
///         entries are read at, the block of mainnet they are compared with, and the upgrades the batch makes.
/// @dev Each check reads the node and mainnet at `_referenceBlock()`, a block before the upgrade's deploy, at which the
///      anchor's contracts read as they do until the batch; the runner compares the node's readings with the file the
///      reviewer approved beside the check.
abstract contract UpgradeToV4NodeChecks is AnchorsUpgradeSetUp, NodeCheck {
    /// @dev An upgrade the batch makes, as the builder queues it: the contract's key, its proxy, and the 1.4 type it
    ///      upgrades to.
    struct Expected {
        string key;
        address proxy;
        string contractType;
    }

    /// @dev The block of mainnet each check compares the node with.
    function _referenceBlock() internal pure virtual returns (uint256);

    /// @dev Select the fork the checks start on: mainnet at the reference block.
    function _fork() internal virtual override {
        createSelectFork("mainnet", _referenceBlock());
    }

    /// @dev The check of the proxies under the anchor's key, read at the multisig's and the treasury's addresses beside
    ///      those the check finds, with the names `CheckNamesLib` gives the anchor's markets, its readings in a folder
    ///      named after the anchor.
    function _pointCheck() internal returns (DeploymentCheckLib.PointCheck memory) {
        address[] memory known = new address[](2);
        (known[0], known[1]) = (upgrade.owner(), upgrade.treasury());
        return
            DeploymentCheckLib.PointCheck({
                listing: _listing(),
                prefix: string.concat(_peg(), "::"),
                known: known,
                named: CheckNamesLib.named(upgrade, _markets()),
                folder: string.concat(_checksFolder(), "/", _peg())
            });
    }

    /// @dev Each upgrade the batch makes, in the order the builder queues them: the anchor token to PeggedToken_v1,
    ///      then, for each market in the peg's order, its leveraged token, reserve pool, minter, collateral pool,
    ///      leveraged pool, manager and genesis.
    function _expectedUpgrades() internal returns (Expected[] memory expected) {
        string memory peg = _peg();
        (, Config_MinterMarket[] memory markets) = pegNamed(peg);
        expected = new Expected[](1 + 7 * markets.length);
        expected[0] = Expected(upgrade.peggedTokenKey(peg), upgrade.peggedTokenAddress(peg), "PeggedToken_v1");
        for (uint256 i = 0; i < markets.length; ++i) {
            Config_MinterMarket market = markets[i];
            MarketAddresses memory a = upgrade.marketAddresses(market);
            uint256 at = 1 + 7 * i;
            expected[at] = Expected(upgrade.leveragedTokenKey(market), a.leveraged, "MintableBurnableERC20_v2");
            expected[at + 1] = Expected(
                upgrade.reservePoolKey(market),
                upgrade.reservePoolAddress(market),
                "ReservePool_v2"
            );
            expected[at + 2] = Expected(upgrade.minterKey(market), a.minter, "Minter_v4");
            expected[at + 3] = Expected(
                upgrade.stabilityPoolKey(market, HarborDeployer.StabilityPoolType.Collateral),
                a.collateralPool,
                "StabilityPool_v3"
            );
            expected[at + 4] = Expected(
                upgrade.stabilityPoolKey(market, HarborDeployer.StabilityPoolType.Leveraged),
                a.leveragedPool,
                "StabilityPool_v3"
            );
            expected[at + 5] = Expected(upgrade.stabilityPoolManagerKey(market), a.manager, "StabilityPoolManager_v3");
            expected[at + 6] = Expected(upgrade.genesisKey(market), upgrade.genesisAddress(market), "Genesis_v2");
        }
    }
}

/// @title UpgradeToV4DeployChecks
/// @notice An anchor's 1.4 upgrade deployed, read on the node as the deploy left it: the anchor's contracts for
///         approval, the batch upgrading each of them to the build's code of its 1.4 type, and the markets as the batch
///         expects them.
/// @dev verify-script runs `UpgradeMarketsToV4_<PEG>_mainnet_Deploy` (README.md).
abstract contract UpgradeToV4DeployChecks is UpgradeToV4NodeChecks {
    function _fork() internal override {
        selectTheDeployBlock();
    }

    // The anchor's contracts, read at the reference block and as the deploy left the node, for the runner to compare
    // with the approved file: the deploy writes none of them. Each implementation the batch installs is the build's
    // code of its type, and so is each library it links, as the node holds them, but one each proxy ran at the
    // reference block.
    function test_readsTheAnchorsContracts() public {
        checkTheDeploy(_pointCheck(), _referenceBlock(), _referenceBlock());
    }

    // The batch upgrades each of the anchor's contracts once, in the order the builder queues them, each to an
    // implementation the listing names by the contract's 1.4 type.
    function test_upgradesEachContractToIts14Type() public {
        Expected[] memory expected = _expectedUpgrades();
        DeploymentSnapLib.Listing memory listing = DeploymentSnapLib.parse(_listing());
        DeployedCodeLib.Upgrade[] memory made = DeployedCodeLib.upgrades(_batch());
        assertEq(made.length, expected.length, "the upgrades the batch makes");
        for (uint256 i = 0; i < made.length; ++i) {
            assertEq(made[i].proxy, expected[i].proxy, string.concat(expected[i].key, ": the proxy upgraded"));
            (bool named, string memory contractType) = DeploymentSnapLib.typeOf(listing, made[i].implementation);
            assertTrue(named, string.concat(expected[i].key, ": the listing names its implementation"));
            assertEq(
                contractType,
                expected[i].contractType,
                string.concat(expected[i].key, ": its implementation's type")
            );
        }
    }

    // The anchor's markets are as the batch expects them there: the read the batch is built from passes there, the
    // anchor holding nothing with each genesis not ended, or each minter and manager on release 1.3.
    function test_findsTheMarketsAsTheBatchExpects() public {
        (, Config_MinterMarket[] memory markets) = pegNamed(_peg());
        assertEq(upgrade.read(_peg(), markets).markets.length, markets.length, "the read names each market of the peg");
    }
}

/// @title UpgradeToV4BatchChecks
/// @notice An anchor's 1.4 upgrade executed, read on the node just after the batch's execution: the end state CI
///         checks - each market refuses retail before its genesis ends, opens through it, mints, redeems and harvests
///         at its config's terms, and holds a native 1.4 deploy's settings - and the anchor's contracts with the
///         execution's transfers, role updates and ether, for the runner to compare with the approved file.
/// @dev verify-batch runs `UpgradeMarketsToV4_<PEG>_mainnet_Batch` (README.md). The end-state checks reach the state
///      after the batch by selecting the node just after its execution (`_upgraded`).
abstract contract UpgradeToV4BatchChecks is
    EmptyMarketsOpenOnV4Checks,
    UpgradedMarketsMatchANativeDeployChecks,
    UpgradeToV4NodeChecks
{
    function setUp() public override(AnchorsUpgradeSetUp, EmptyMarketsOpenOnV4Checks) {
        super.setUp();
    }

    function _fork() internal override(AnchorsUpgradeSetUp, UpgradeToV4NodeChecks) {
        super._fork();
    }

    /// @dev The state after the batch: the node just after its execution.
    function _upgraded() internal override returns (Config_MinterMarket[] memory) {
        selectAfterTheBatch();
        return _markets();
    }

    // The anchor's contracts, read at the reference block and just after the batch's execution, with each slot the
    // execution wrote, for the runner to compare with the approved file. Each implementation the batch installs, and
    // each library it links, is the build's code. The execution, replayed, writes each slot as the node holds it.
    function test_readsTheAnchorsContracts() public {
        checkTheBatch(_pointCheck(), _referenceBlock(), _referenceBlock());
    }
}
