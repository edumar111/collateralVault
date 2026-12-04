// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../../script/Deploy.s.sol";
import {ISafe} from "../../script/safe/ISafe.sol";
import {CollateralVault} from "../../src/CollateralVault.sol";
import {ChainlinkOracle} from "../../src/oracles/ChainlinkOracle.sol";

/// @notice Dress rehearsal of the Arbitrum One deployment with the project's real Safe:
/// runs the deploy script on a mainnet fork, then plays the Safe accepting ownership.
/// Skipped without ARBITRUM_RPC_URL.
contract MainnetRehearsalForkTest is Test {
    address internal constant DEPLOYER = 0x5A685864f789f24d81a8a98D3629B1FaeD820cdB;
    address internal constant SAFE = 0x14aAD59c9451e179fbe1c9537655E6157424b051;
    address internal constant SAFE_SIGNER = 0xf7C8844af922e15b2867680747905bd009EC918A;
    address internal constant SEQUENCER_FEED = 0xFdB631F5EE196F0ed6FAa767959853A9F217697D;

    Deploy.Deployment internal d;
    address internal alice = makeAddr("alice");

    function setUp() public {
        string memory rpc = vm.envOr("ARBITRUM_RPC_URL", string(""));
        if (bytes(rpc).length == 0) vm.skip(true);
        vm.createSelectFork(rpc);

        Deploy script = new Deploy();
        uint256 ceiling = script.networkConfig(block.chainid).defaultDebtCeiling; // mainnet default
        d = script.deploy(DEPLOYER, Deploy.Params(SAFE, SAFE, DEPLOYER, ceiling));
    }

    function test_Rehearsal_SafeIsTheRealOne() public view {
        assertGt(SAFE.code.length, 0);
        assertEq(ISafe(SAFE).VERSION(), "1.5.0");
        assertEq(ISafe(SAFE).getThreshold(), 2);
        assertEq(ISafe(SAFE).getOwners().length, 3);
        assertTrue(ISafe(SAFE).isOwner(SAFE_SIGNER));
    }

    function test_Rehearsal_MainnetConfig() public view {
        CollateralVault vault = d.vault;
        ChainlinkOracle oracle = d.oracle;
        assertEq(address(oracle.sequencerUptimeFeed()), SEQUENCER_FEED); // L2 check active
        assertEq(oracle.maxPriceAge(), 1755 + 5 minutes);
        assertEq(oracle.gracePeriod(), 1 hours);
        assertEq(vault.debtCeiling(), 1_000e18); // low mainnet cap
        assertEq(vault.stabilityFeeBps(), 200);
        assertEq(vault.treasury(), SAFE);
        assertEq(vault.guardian(), DEPLOYER);
        assertEq(vault.owner(), DEPLOYER);
        assertEq(vault.pendingOwner(), SAFE);
        assertGt(vault.getEthPrice(), 100e18);
    }

    function test_Rehearsal_SafeAcceptsAndAdministers() public {
        CollateralVault vault = d.vault;
        // What the Safe's 2-of-3 transaction executes: a call from the Safe itself.
        vm.prank(SAFE);
        vault.acceptOwnership();
        assertEq(vault.owner(), SAFE);

        vm.prank(DEPLOYER);
        vm.expectRevert();
        vault.setDebtCeiling(2_000e18); // the deployer is no longer admin

        vm.prank(DEPLOYER);
        vault.pause(); // ...but can still pause as guardian
        vm.prank(SAFE);
        vault.unpause();

        vm.prank(SAFE);
        vault.setDebtCeiling(2_000e18);
        assertEq(vault.debtCeiling(), 2_000e18);
    }

    function test_Rehearsal_DebtCeilingCapsBorrowing() public {
        CollateralVault vault = d.vault;
        vm.deal(alice, 10 ether);
        vm.startPrank(alice);
        vault.deposit{value: 10 ether}(); // far more collateral than the cap allows to borrow

        vault.borrow(1_000e18); // exactly the cap
        vm.expectRevert(CollateralVault.DebtCeilingExceeded.selector);
        vault.borrow(10e18);
        vm.stopPrank();
    }
}
