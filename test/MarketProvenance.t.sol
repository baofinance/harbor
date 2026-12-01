// SPDX-License-Identifier: MIT
pragma solidity >=0.8.28 <0.9.0;

import {LocalMarket} from "@harbor-test/harness/LocalMarket.sol";
import {TestMinterMarketConfig_rebalanceThreshold130} from "@harbor-test/config/TestMinterMarketConfig_rebalanceThreshold130.sol";
import {HarborTestDeployRun} from "@harbor-test/HarborTestDeployRun.sol";
import {MarketDeployRun} from "@harbor-test/harness/MarketDeployRun.sol";
import {MockStabilityPoolMarketDeployRun} from "@harbor-test/harness/MockStabilityPoolMarketDeployRun.sol";

// The provenance record a market writes beside its data says which contract answers at each of its addresses
// and which one sits behind it. It NAMES them, so the record changes when what a market is built from changes
// and at no other time: not when a test moves an address, and not when a build compiles the same source to
// different bytecode. Code this tree did not build - what was on chain at the pinned block - has no name here
// and is recorded as its address, which the block pins.
//
// One test to a contract: each stands its own market up and writes its own file.

contract LocalMarketProvenanceTest is LocalMarket {
    /// A market built by this tree's deploy chain is recorded by contract name throughout, and the wrapped
    /// collateral - the one address in it this tree did not build - as that address.
    function test_aLocalMarketsRecordNamesTheContractBehindEveryProxy() public {
        string memory runName = string.concat(marketLabel(), "_provenanceTest");
        standUpMarket(0.4 ether, 0.4 ether, runName);

        string memory expected = string.concat("lineage,", reader.lineage(), ",\n");
        expected = string.concat(expected, "contract,code at the address,implementation\n");
        expected = string.concat(expected, "minter,BaoERC1967Proxy,Minter_v4\n");
        expected = string.concat(expected, "manager,BaoERC1967Proxy,StabilityPoolManager_v3\n");
        expected = string.concat(expected, "collateralPool,BaoERC1967Proxy,StabilityPool_v3\n");
        expected = string.concat(expected, "leveragedPool,BaoERC1967Proxy,StabilityPool_v3\n");
        expected = string.concat(expected, "pegged,BaoERC1967Proxy,PeggedToken_v1\n");
        expected = string.concat(expected, "leveraged,BaoERC1967Proxy,MintableBurnableERC20_v2\n");
        expected = string.concat(
            expected,
            "wrappedCollateral,",
            vm.toString(market.wrappedCollateral),
            ",(not-a-proxy)\n"
        );
        expected = string.concat(expected, "oracle,MockWrappedPriceOracle,(not-a-proxy)\n");

        assertEq(
            vm.readFile(string.concat("results/provenance", runName, ".csv")),
            expected,
            "the record names what the deploy chain built"
        );
    }
}

contract MockPoolMarketProvenanceTest is LocalMarket {
    function newDeployRun() internal override returns (MarketDeployRun) {
        return
            new MockStabilityPoolMarketDeployRun(
                owner(),
                treasury(),
                HarborTestDeployRun.Cut.Market,
                new TestMinterMarketConfig_rebalanceThreshold130()
            );
    }

    /// A mock standing in for a contract it inherits from is recorded as the mock. The two differ by a handful
    /// of accessors, and a record that called both by the real contract's name would hide the substitution it
    /// exists to show.
    function test_aMockIsNamedAsTheMockNotAsTheContractItInherits() public {
        string memory runName = string.concat(marketLabel(), "_provenanceTest_mockPools");
        standUpMarket(0.4 ether, 0.4 ether, runName);

        string memory expected = string.concat("lineage,", reader.lineage(), ",\n");
        expected = string.concat(expected, "contract,code at the address,implementation\n");
        expected = string.concat(expected, "minter,BaoERC1967Proxy,Minter_v4\n");
        expected = string.concat(expected, "manager,BaoERC1967Proxy,StabilityPoolManager_v3\n");
        expected = string.concat(expected, "collateralPool,BaoERC1967Proxy,MockStabilityPool\n");
        expected = string.concat(expected, "leveragedPool,BaoERC1967Proxy,MockStabilityPool\n");
        expected = string.concat(expected, "pegged,BaoERC1967Proxy,PeggedToken_v1\n");
        expected = string.concat(expected, "leveraged,BaoERC1967Proxy,MintableBurnableERC20_v2\n");
        expected = string.concat(
            expected,
            "wrappedCollateral,",
            vm.toString(market.wrappedCollateral),
            ",(not-a-proxy)\n"
        );
        expected = string.concat(expected, "oracle,MockWrappedPriceOracle,(not-a-proxy)\n");

        assertEq(
            vm.readFile(string.concat("results/provenance", runName, ".csv")),
            expected,
            "the pools are recorded as the mock that answers for them"
        );
    }
}
