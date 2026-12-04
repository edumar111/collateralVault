// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../../script/Deploy.s.sol";
import {CreateSafe} from "../../script/CreateSafe.s.sol";
import {SafeExec} from "../../script/SafeExec.s.sol";
import {ISafe} from "../../script/safe/ISafe.sol";
import {CollateralVault} from "../../src/CollateralVault.sol";

/// @notice Full ownership flow on an Arbitrum Sepolia fork with the official Safe contracts:
/// create Safe -> deploy vault with OWNER = Safe -> Safe accepts -> Safe administers.
contract SafeFlowForkTest is Test {
    address internal deployer = makeAddr("deployer");
    address internal signer = makeAddr("metamask"); // Safe owner
    ISafe internal safe;
    CollateralVault internal vault;
    SafeExec internal safeExec;

    function setUp() public {
        string memory rpc = vm.envOr("ARBITRUM_SEPOLIA_RPC_URL", string(""));
        if (bytes(rpc).length == 0) vm.skip(true);
        vm.createSelectFork(rpc);

        address[] memory owners = new address[](1);
        owners[0] = signer;
        safe = new CreateSafe().create(deployer, owners, 1, uint256(keccak256("test")));

        vm.setEnv("OWNER", vm.toString(address(safe)));
        vm.setEnv("TREASURY", vm.toString(address(safe)));
        vm.setEnv("GUARDIAN", vm.toString(deployer));
        vault = new Deploy().deploy(deployer).vault;
        safeExec = new SafeExec();
    }

    function test_SafeIsRealSafe() public view {
        assertEq(safe.VERSION(), "1.4.1");
        assertEq(safe.getThreshold(), 1);
        assertTrue(safe.isOwner(signer));
        assertEq(vault.pendingOwner(), address(safe));
    }

    function test_SafeAcceptsOwnership() public {
        safeExec.execAs(signer, safe, address(vault), abi.encodeWithSignature("acceptOwnership()"));
        assertEq(vault.owner(), address(safe));
        assertEq(safe.nonce(), 1);
    }

    function test_SafeAdministersVault() public {
        safeExec.execAs(signer, safe, address(vault), abi.encodeWithSignature("acceptOwnership()"));
        safeExec.execAs(signer, safe, address(vault), abi.encodeCall(CollateralVault.setStabilityFee, (300)));
        assertEq(vault.stabilityFeeBps(), 300);
    }

    function test_NonOwnerCannotUseSafe() public {
        vm.expectRevert(bytes("SafeExec: sender is not a Safe owner"));
        safeExec.execAs(deployer, safe, address(vault), abi.encodeWithSignature("acceptOwnership()"));
    }

    function test_SignerCannotAdministerDirectly() public {
        safeExec.execAs(signer, safe, address(vault), abi.encodeWithSignature("acceptOwnership()"));
        vm.prank(signer);
        vm.expectRevert(); // only the Safe contract itself is the owner
        vault.setStabilityFee(300);
    }
}
