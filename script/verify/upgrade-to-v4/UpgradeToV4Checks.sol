// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";

import {DeployedCodeLib} from "@bao-script/snap/DeployedCodeLib.sol";
import {DeploymentCheckLib} from "@bao-script/snap/DeploymentCheckLib.sol";
import {DeploymentSnapLib} from "@bao-script/snap/DeploymentSnapLib.sol";
import {NodeCheck} from "@bao-script/snap/NodeCheck.sol";

import {IBurnableRole} from "@bao/interfaces/IBurnableRole.sol";
import {IMintableRole} from "@bao/interfaces/IMintableRole.sol";

import {IMinter} from "@harbor/interfaces/IMinter.sol";
import {IMinter_v3} from "@harbor/interfaces/IMinter_v3.sol";
import {IMultipleRewardDistributor} from "@harbor/interfaces/IMultipleRewardDistributor.sol";
import {IReservePool} from "@harbor/interfaces/IReservePool.sol";
import {IStabilityPool_v3} from "@harbor/interfaces/IStabilityPool_v3.sol";
import {Config_v3} from "@harbor/minter/library/Config_v3.sol";
import {ConfigIncentiveLib} from "@harbor/minter/library/ConfigIncentiveLib.sol";

import {Config_MinterMarket} from "@harbor-script/config/ConfigBase.sol";
import {IHarborConfig} from "@harbor-script/config/IHarborConfig.sol";
import {pegNamed} from "@harbor-script/src/AllMintersConfig.sol";
import {HarborDeployer} from "@harbor-script/src/HarborDeployer.sol";
import {MarketAddresses} from "@harbor-script/src/MarketAddresses.sol";

import {EmptyAnchorsUpgradeSetUp} from "@harbor-script/verify/upgrade-to-v4/EmptyAnchorsUpgradeSetUp.sol";
import {EmptyMarketsOpenOnV4Checks} from "@harbor-script/verify/upgrade-to-v4/EmptyMarketsOpenOnV4Checks.sol";
import {
    UpgradedMarketsMatchANativeDeployChecks
} from "@harbor-script/verify/upgrade-to-v4/UpgradedMarketsMatchANativeDeployChecks.sol";

/// @title UpgradeToV4NodeChecks
/// @notice What the checks of an anchor's 1.4 upgrade read on a node share: the anchor's contracts, the addresses their
///         entries are read at, the block of mainnet they are compared with, and the upgrades the batch makes.
/// @dev Each check compares the node with mainnet at `_referenceBlock()`, a block before the upgrade's deploy, at which
///      the anchor's contracts read as they do until the batch.
abstract contract UpgradeToV4NodeChecks is EmptyAnchorsUpgradeSetUp, NodeCheck {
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

    /// @dev The check of the proxies under the anchor's key with `claims` and the role updates `roleUpdates`, read at the
    ///      multisig's and the treasury's addresses beside those the check finds, the multisig's transfers checked, its
    ///      readings in a folder named after the anchor. The upgrade moves no token.
    function _pointCheck(
        DeploymentCheckLib.Claim[] memory claims,
        DeploymentCheckLib.RoleUpdate[] memory roleUpdates
    ) internal returns (DeploymentCheckLib.PointCheck memory) {
        address[] memory accounts = new address[](1);
        accounts[0] = upgrade.owner();
        address[] memory known = new address[](2);
        (known[0], known[1]) = (upgrade.owner(), upgrade.treasury());
        return
            DeploymentCheckLib.PointCheck({
                listing: _listing(),
                prefix: string.concat(_peg(), "::"),
                known: known,
                claims: claims,
                accounts: accounts,
                transfers: new DeploymentCheckLib.Transfer[](0),
                roleUpdates: roleUpdates,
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
/// @notice An anchor's 1.4 upgrade deployed, read at the node's head: the deploy changed none of the anchor's contracts,
///         the batch upgrades each of them to the build's code of its 1.4 type, and the markets are as the batch
///         expects them.
/// @dev verify-script runs `UpgradeMarketsToV4_<PEG>_mainnet_Deploy` (README.md).
abstract contract UpgradeToV4DeployChecks is UpgradeToV4NodeChecks {
    function _fork() internal override {
        selectTheNodeHead();
    }

    // Nothing of the anchor's contracts differs from the reference block: the deploy writes none of them. Each
    // implementation the batch installs is the build's code of its type, and so is each library it links, as the node
    // holds them.
    function test_changesNothingOfTheAnchorsContracts() public {
        checkTheDeploy(
            _pointCheck(new DeploymentCheckLib.Claim[](0), new DeploymentCheckLib.RoleUpdate[](0)),
            _referenceBlock()
        );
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

    // The anchor's markets are as the batch expects them at the head: the read the batch is built from passes there,
    // each market of the peg holding nothing and its genesis not ended.
    function test_findsTheMarketsAsTheBatchExpects() public {
        (, Config_MinterMarket[] memory markets) = pegNamed(_peg());
        assertEq(upgrade.read(_peg(), markets).markets.length, markets.length, "the read names each market of the peg");
    }
}

/// @title UpgradeToV4BatchChecks
/// @notice An anchor's 1.4 upgrade executed, read at the batch's block on the node: the end state CI checks - each
///         market refuses retail before its genesis ends, opens through it, mints, redeems and harvests at its config's
///         terms, and holds a native 1.4 deploy's settings - every change to the anchor's contracts claimed with the
///         value it ends with, the code it installs the build's, and every role it grants one the deploy grants.
/// @dev verify-batch runs `UpgradeMarketsToV4_<PEG>_mainnet_Batch` (README.md). The end-state checks reach the state
///      after the batch by selecting the block it ran in (`_upgraded`). The claims are built at the reference block:
///      each proxy's implementation from the batch's upgrades, and each setting from the market's config through the
///      functions the deploy writes it with. The batch writes each setting whatever the contract holds, and a write of
///      the value it holds changes nothing: a setting is claimed where the reference holds another value. The role
///      updates are built at the batch's block, where each role is read from its contract.
abstract contract UpgradeToV4BatchChecks is
    EmptyMarketsOpenOnV4Checks,
    UpgradedMarketsMatchANativeDeployChecks,
    UpgradeToV4NodeChecks
{
    /// @dev The claims as they are built: the listing the reference is read by, the list, and its length so far.
    struct Claims {
        DeploymentSnapLib.Listing listing;
        DeploymentCheckLib.Claim[] items;
        uint256 count;
    }

    function setUp() public override(EmptyAnchorsUpgradeSetUp, EmptyMarketsOpenOnV4Checks) {
        super.setUp();
    }

    function _fork() internal override(EmptyAnchorsUpgradeSetUp, UpgradeToV4NodeChecks) {
        super._fork();
    }

    /// @dev The state after the batch: the node at the block the batch ran in.
    function _upgraded() internal override returns (Config_MinterMarket[] memory) {
        selectTheBatchBlock();
        return _markets();
    }

    // Every change the batch makes to the anchor's contracts is claimed with the value it ends with, and every claim
    // claims a change. Each implementation it installs is the build's code, with each library it links, as the node
    // holds them. Every role its execution grants on the anchor's contracts is one the deploy's write functions grant,
    // and each of those is granted. No token moves.
    function test_claimsEveryChange() public {
        DeploymentCheckLib.Claim[] memory claims = _claims();
        DeploymentCheckLib.RoleUpdate[] memory roleUpdates = _roleUpdates();
        checkTheBatch(_pointCheck(claims, roleUpdates), _referenceBlock());
    }

    /// @dev The role updates the batch's execution logs, as the deploy's write functions grant them, each role read from
    ///      its contract at the batch's block as the deploy reads it from the implementation. A `RolesUpdated` gives the
    ///      roles the holder has after the grant: a holder with other roles besides fails, as a fresh deploy's holds only
    ///      those. Selects the batch's block.
    function _roleUpdates() internal returns (DeploymentCheckLib.RoleUpdate[] memory updates) {
        selectTheBatchBlock();
        // made on the fork selected, the configs exist on it
        (, Config_MinterMarket[] memory markets) = pegNamed(_peg());
        updates = new DeploymentCheckLib.RoleUpdate[](6 * markets.length);
        for (uint256 i = 0; i < markets.length; ++i) {
            MarketAddresses memory a = upgrade.marketAddresses(markets[i]);
            address reservePool = upgrade.reservePoolAddress(markets[i]);
            uint256 at = 6 * i;
            // writeLeveragedTokenSettings: the minter mints and burns the leveraged token
            updates[at] = DeploymentCheckLib.RoleUpdate(
                a.leveraged,
                a.minter,
                IMintableRole(a.leveraged).MINTER_ROLE() | IBurnableRole(a.leveraged).BURNER_ROLE()
            );
            // writeReservePoolSettings: the minter draws on the reserve pool
            updates[at + 1] = DeploymentCheckLib.RoleUpdate(
                reservePool,
                a.minter,
                IReservePool(reservePool).REQUESTER_ROLE()
            );
            // writeMinterSettings: the manager harvests and mints fee-free; the genesis mints fee-free
            updates[at + 2] = DeploymentCheckLib.RoleUpdate(
                a.minter,
                a.manager,
                IMinter(a.minter).HARVESTER_ROLE() | IMinter(a.minter).ZERO_FEE_ROLE()
            );
            updates[at + 3] = DeploymentCheckLib.RoleUpdate(
                a.minter,
                upgrade.genesisAddress(markets[i]),
                IMinter(a.minter).ZERO_FEE_ROLE()
            );
            // writeStabilityPoolSettings: the manager rebalances into each pool and deposits its rewards
            updates[at + 4] = DeploymentCheckLib.RoleUpdate(
                a.collateralPool,
                a.manager,
                IStabilityPool_v3(a.collateralPool).REBALANCER_ROLE() |
                    IMultipleRewardDistributor(a.collateralPool).REWARD_DEPOSITOR_ROLE()
            );
            updates[at + 5] = DeploymentCheckLib.RoleUpdate(
                a.leveragedPool,
                a.manager,
                IStabilityPool_v3(a.leveragedPool).REBALANCER_ROLE() |
                    IMultipleRewardDistributor(a.leveragedPool).REWARD_DEPOSITOR_ROLE()
            );
        }
    }

    /// @dev The claims of the batch, the reference block selected: each contract on the implementation the batch
    ///      installs in it, of its 1.4 type, and off the pauser where it was paused; the anchor token listing each
    ///      market, allowed to mint; and each setting the deploy's functions write, where the reference holds another
    ///      value. Each block of what follows keeps its locals to itself, which the stack holds no more of.
    function _claims() internal returns (DeploymentCheckLib.Claim[] memory built) {
        (, Config_MinterMarket[] memory markets) = pegNamed(_peg());
        // the anchor token's implementation and pause and the anchor's two settings; per market, its seven contracts'
        // implementations and pauses, the anchor's two entries, the minter's eleven settings, the pools' four and the
        // manager's eight
        Claims memory claims = Claims(
            DeploymentSnapLib.parse(_listing()),
            new DeploymentCheckLib.Claim[](4 + 39 * markets.length),
            0
        );
        {
            Expected[] memory expected = _expectedUpgrades();
            DeployedCodeLib.Upgrade[] memory made = DeployedCodeLib.upgrades(_batch());
            assertEq(made.length, expected.length, "the upgrades the batch makes");
            for (uint256 i = 0; i < expected.length; ++i) {
                assertEq(made[i].proxy, expected[i].proxy, string.concat(expected[i].key, ": the proxy upgraded"));
                claims.items[claims.count++] = DeploymentCheckLib.becomes(
                    expected[i].key,
                    "ERC-1967 implementation",
                    string.concat(vm.toString(made[i].implementation), " (", expected[i].contractType, ")")
                );
                // a contract on a pauser at the reference is read there with the implementation it ran before the
                // pause; off the pauser, it has none
                address before = address(
                    uint160(uint256(vm.load(expected[i].proxy, ERC1967Utils.IMPLEMENTATION_SLOT)))
                );
                (bool named, string memory beforeType) = DeploymentSnapLib.typeOf(claims.listing, before);
                if (named && DeploymentSnapLib.isPauser(beforeType)) {
                    claims.items[claims.count++] = DeploymentCheckLib.becomes(
                        expected[i].key,
                        "ERC-1967 implementation before the pause",
                        DeploymentCheckLib.NONE
                    );
                }
            }
        }

        // The anchor token: PeggedToken_v1's `initializeMarkets`, its reinitializer(2), counting no market, then each
        // market listed and allowed to mint (`_addMarket`). `initializeMarkets` refuses a token that lists a market, so
        // at the reference each entry is unset.
        {
            string memory anchor = upgrade.peggedTokenKey(_peg());
            address token = upgrade.peggedTokenAddress(_peg());
            string memory contractType = "PeggedToken_v1";
            _addWhereItDiffers(
                claims,
                anchor,
                token,
                contractType,
                "openzeppelin.storage.Initializable._initialized",
                "2"
            );
            _addWhereItDiffers(
                claims,
                anchor,
                token,
                contractType,
                "bao.storage.PeggedToken.markets.length",
                vm.toString(markets.length)
            );
            for (uint256 i = 0; i < markets.length; ++i) {
                string memory entry = string.concat(
                    "bao.storage.PeggedToken.marketByAddress[",
                    vm.toString(upgrade.minterAddress(markets[i])),
                    "]"
                );
                claims.items[claims.count++] = DeploymentCheckLib.becomes(
                    anchor,
                    string.concat(entry, ".listed"),
                    true
                );
                claims.items[claims.count++] = DeploymentCheckLib.becomes(anchor, string.concat(entry, ".mints"), true);
            }
        }

        for (uint256 i = 0; i < markets.length; ++i) {
            _addMarketSettings(claims, markets[i]);
        }

        built = claims.items;
        uint256 count = claims.count;
        assembly ("memory-safe") {
            mstore(built, count)
        }
    }

    /// @dev Add the claims of the settings the deploy's functions write for `market`, where the reference holds another
    ///      value. Split from `_claims`, which is otherwise too deep for the stack.
    function _addMarketSettings(Claims memory claims, Config_MinterMarket market) private {
        string memory treasury = vm.toString(upgrade.treasury());
        IHarborConfig config = IHarborConfig(address(market));
        MarketAddresses memory a = upgrade.marketAddresses(market);

        // The minter (writeMinterSettings): its incentive config as its own loader stores it, its reserve pool, its fee
        // receiver and its oracle. The config's type is the minter's by its encoding, as the batch's call passes it.
        {
            string memory minter = upgrade.minterKey(market);
            bytes32[8] memory words = this.incentiveWords(
                abi.decode(abi.encode(config.minterConfig()), (IMinter_v3.Config))
            );
            for (uint256 w = 0; w < words.length; ++w) {
                _addWhereItDiffers(
                    claims,
                    minter,
                    a.minter,
                    "Minter_v4",
                    string.concat(
                        "bao.storage.Minter.incentiveConfig[",
                        vm.toString(w / 2),
                        "].slot",
                        vm.toString(w % 2)
                    ),
                    vm.toString(words[w])
                );
            }
            string memory reservePool = vm.toString(upgrade.reservePoolAddress(market));
            _addWhereItDiffers(claims, minter, a.minter, "Minter_v4", "bao.storage.Minter.reservePool", reservePool);
            _addWhereItDiffers(claims, minter, a.minter, "Minter_v4", "bao.storage.Minter.feeReceiver", treasury);
            string memory oracle = vm.toString(a.oracle);
            _addWhereItDiffers(claims, minter, a.minter, "Minter_v4", "bao.storage.Minter.priceOracle", oracle);
        }

        // Each pool (writeStabilityPoolSettings): its fee receiver and its early-withdrawal fee. The reward tokens it
        // registers are only those it has not, and an empty market's pools have both.
        for (uint256 p = 0; p < 2; ++p) {
            string memory pool = upgrade.stabilityPoolKey(market, HarborDeployer.StabilityPoolType(p));
            address poolAddress = p == 0 ? a.collateralPool : a.leveragedPool;
            string memory fee = vm.toString(config.stabilityPoolEarlyWithdrawalFeeRatio());
            _addWhereItDiffers(
                claims,
                pool,
                poolAddress,
                "StabilityPool_v3",
                "bao.storage.StabilityPool.feePayment.feeAddress",
                treasury
            );
            _addWhereItDiffers(
                claims,
                pool,
                poolAddress,
                "StabilityPool_v3",
                "bao.storage.StabilityPool.feePayment.earlyWithdrawalFee",
                fee
            );
        }

        // The manager (writeStabilityPoolManagerSettings): its rebalance threshold, its rebalance and harvest terms, and
        // its fee receiver.
        {
            string memory manager = upgrade.stabilityPoolManagerKey(market);
            string[8] memory labels = [
                "rebalanceThreshold",
                "rebalanceBountyRatio",
                "rebalanceBountyCeiling",
                "rebalanceCutRatio",
                "harvestBountyRatio",
                "harvestBountyCeiling",
                "harvestCutRatio",
                "feeReceiver"
            ];
            string[8] memory values = [
                vm.toString(config.rebalanceThreshold()),
                vm.toString(config.rebalanceBountyRatio()),
                vm.toString(config.rebalanceBountyCeiling()),
                vm.toString(config.rebalanceCutRatio()),
                vm.toString(config.harvestBountyRatio()),
                vm.toString(config.harvestBountyCeiling()),
                vm.toString(config.harvestCutRatio()),
                treasury
            ];
            for (uint256 s = 0; s < labels.length; ++s) {
                _addWhereItDiffers(
                    claims,
                    manager,
                    a.manager,
                    "StabilityPoolManager_v3",
                    string.concat("bao.storage.StabilityPoolManager.", labels[s]),
                    values[s]
                );
            }
        }
    }

    /// @dev Add the claim that the field `label` of the contract keyed `key`, at `proxy`, becomes `value`, where at the
    ///      reference it holds another, read by the layout of `contractType`, the 1.4 type the batch upgrades it to.
    function _addWhereItDiffers(
        Claims memory claims,
        string memory key,
        address proxy,
        string memory contractType,
        string memory label,
        string memory value
    ) private view {
        if (!DeploymentSnapLib.same(DeploymentSnapLib.fieldValue(claims.listing, proxy, contractType, label), value)) {
            claims.items[claims.count++] = DeploymentCheckLib.becomes(key, label, value);
        }
    }

    /// @dev The eight words the minter stores for the incentive config `config`, by its own loader: each action's two,
    ///      in the loader's order of the actions. The four calls are `Config_v3.checkAndCopyIncentives`'s, whose flags
    ///      only refuse a config. External, as the loader reads a config from calldata.
    function incentiveWords(IMinter_v3.Config calldata config) external pure returns (bytes32[8] memory words) {
        ConfigIncentiveLib.ActionIncentive[4] memory actions;
        actions[Config_v3.MINT_PEGGED] = Config_v3.checkAndCopyBands(
            "mint pegged",
            config.mintPeggedIncentiveConfig,
            true,
            false
        );
        actions[Config_v3.REDEEM_PEGGED] = Config_v3.checkAndCopyBands(
            "redeem pegged",
            config.redeemPeggedIncentiveConfig,
            false,
            true
        );
        actions[Config_v3.MINT_LEVERAGED] = Config_v3.checkAndCopyBands(
            "mint leveraged",
            config.mintLeveragedIncentiveConfig,
            false,
            false
        );
        actions[Config_v3.REDEEM_LEVERAGED] = Config_v3.checkAndCopyBands(
            "redeem leveraged",
            config.redeemLeveragedIncentiveConfig,
            true,
            false
        );
        for (uint256 a = 0; a < actions.length; ++a) {
            (words[2 * a], words[2 * a + 1]) = (actions[a].slot0, actions[a].slot1);
        }
    }
}
