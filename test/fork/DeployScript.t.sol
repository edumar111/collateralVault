// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../../script/Deploy.s.sol";
import {CollateralVault} from "../../src/CollateralVault.sol";
import {VaultUSD} from "../../src/VaultUSD.sol";

/// @notice Runs the real deploy script on an Arbitrum Sepolia fork, accepts ownership as
/// the Safe would, and uses the vault end to end. Skipped without ARBITRUM_SEPOLIA_RPC_URL.
contract DeployScriptForkTest is Test {
    address internal deployer = makeAddr("deployer");
    address internal safe = makeAddr("safe");
    address internal alice = makeAddr("alice");

    function setUp() public {
        string memory rpc = vm.envOr("ARBITRUM_SEPOLIA_RPC_URL", string(""));
        if (bytes(rpc).length == 0) vm.skip(true);
        vm.createSelectFork(rpc);
    }

    function _deploy() internal returns (Deploy.Deployment memory d) {
        Deploy script = new Deploy();
        uint256 ceiling = script.networkConfig(block.chainid).defaultDebtCeiling;
        d = script.deploy(deployer, Deploy.Params(safe, safe, deployer, ceiling));
    }

    function test_DeployScript_WiresEverything() public {
        Deploy.Deployment memory d = _deploy();
        CollateralVault vault = d.vault;

        assertEq(address(vault.oracle()), address(d.oracle));
        assertEq(vault.stablecoin().vault(), address(vault));
        assertEq(vault.treasury(), safe);
        assertEq(vault.guardian(), deployer);
        assertEq(vault.debtCeiling(), 100_000e18);
        assertEq(vault.stabilityFeeBps(), 200);
        assertEq(address(d.oracle.sequencerUptimeFeed()), address(0)); // none on Sepolia
        assertEq(d.oracle.maxPriceAge(), 120 + 5 minutes); // Sepolia heartbeat + margin
        assertGt(vault.getEthPrice(), 100e18);

        // Two-step transfer: deployer stays owner until the Safe accepts.
        assertEq(vault.owner(), deployer);
        assertEq(vault.pendingOwner(), safe);
        vm.prank(safe);
        vault.acceptOwnership();
        assertEq(vault.owner(), safe);
    }

    function test_DeployScript_DebtCeilingOverride() public {
        CollateralVault vault = new Deploy().deploy(deployer, Deploy.Params(safe, safe, deployer, 2500e18)).vault;
        assertEq(vault.debtCeiling(), 2500e18);
    }

    function test_DeployScript_DebtCeilingEnvParsing() public {
        Deploy script = new Deploy();
        Deploy.NetworkConfig memory config = script.networkConfig(block.chainid);
        // Only this test touches DEBT_CEILING, so the parallel-run race does not apply.
        vm.setEnv("DEBT_CEILING", "2500");
        assertEq(script.debtCeiling(config), 2500e18);
        vm.setEnv("DEBT_CEILING", "");
        assertEq(script.debtCeiling(config), 100_000e18); // Sepolia default
    }

    function test_DeployScript_DeployerLosesAdminAfterAcceptance() public {
        CollateralVault vault = _deploy().vault;
        vm.prank(safe);
        vault.acceptOwnership();

        vm.prank(deployer);
        vm.expectRevert();
        vault.setStabilityFee(0);

        // ...but as guardian it can still pause, and only the Safe can unpause.
        vm.prank(deployer);
        vault.pause();
        vm.prank(safe);
        vault.unpause();
    }

    function test_DeployScript_EndToEndOnRealSepoliaPrice() public {
        CollateralVault vault = _deploy().vault;
        VaultUSD vusd = vault.stablecoin();
        vm.deal(alice, 1 ether);

        vm.startPrank(alice);
        vault.deposit{value: 1 ether}();
        uint256 maxDebt = vault.maxBorrowUsd(alice);
        vault.borrow(maxDebt / 2);
        vm.stopPrank();

        assertEq(vusd.balanceOf(alice), maxDebt / 2);
        assertGe(vault.healthFactor(alice), 2e18 - 1e15); // ~2x safety at half the limit
    }
}
