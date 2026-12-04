// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {CollateralVault} from "../../src/CollateralVault.sol";
import {VaultUSD} from "../../src/VaultUSD.sol";
import {MockPriceOracle} from "../mocks/MockPriceOracle.sol";

/// @notice Formal verification with Halmos of access control and core vault rules.
/// Run: halmos --contract SymbolicVaultTest
/// A borrow/LTV property was attempted but did not finish in over 40 minutes: OpenZeppelin's
/// 512-bit mulDiv makes the arithmetic non-linear, which SMT solvers handle poorly. It is
/// covered by fuzzing instead (testFuzz_BorrowWithinLtvIsAlwaysHealthy and the
/// UserActionsKeepCallerHealthy invariant). See docs/security/03-verificacion-formal.md.
contract SymbolicVaultTest is Test {
    MockPriceOracle internal oracle;
    CollateralVault internal vault;
    VaultUSD internal vusd;
    address internal constant TREASURY = address(0xBEEF);

    function setUp() public {
        oracle = new MockPriceOracle(3000e18);
        vault = new CollateralVault(address(oracle), 1_000_000e18, 200, TREASURY);
        vusd = vault.stablecoin();
    }

    // ---------------------------------------------------------------- access control

    /// @notice No account other than the vault can ever mint or burn vUSD.
    function check_OnlyVaultMintsOrBurns(address caller, address to, uint256 amount, bool mint) public {
        vm.assume(caller != address(vault));
        vm.prank(caller);
        if (mint) {
            try vusd.mint(to, amount) {
                assert(false);
            } catch {}
        } else {
            try vusd.burn(to, amount) {
                assert(false);
            } catch {}
        }
    }

    /// @notice No account other than the owner can call any admin function.
    function check_AdminOnlyOwner(address caller, uint256 value, address account, uint8 which) public {
        vm.assume(caller != vault.owner());
        vm.prank(caller);
        bool ok;
        if (which == 0) (ok,) = address(vault).call(abi.encodeCall(CollateralVault.setDebtCeiling, (value)));
        else if (which == 1) (ok,) = address(vault).call(abi.encodeCall(CollateralVault.setStabilityFee, (value)));
        else if (which == 2) (ok,) = address(vault).call(abi.encodeCall(CollateralVault.setGuardian, (account)));
        else if (which == 3) (ok,) = address(vault).call(abi.encodeWithSignature("transferOwnership(address)", account));
        else (ok,) = address(vault).call(abi.encodeCall(CollateralVault.unpause, ()));
        assert(!ok);
    }

    /// @notice Only the owner or the guardian can pause.
    function check_PauseOnlyOwnerOrGuardian(address caller, address guardian) public {
        vault.setGuardian(guardian);
        vm.assume(caller != vault.owner() && caller != guardian);
        vm.prank(caller);
        try vault.pause() {
            assert(false);
        } catch {}
    }

    // ---------------------------------------------------------------- vault rules

    /// @notice Withdrawing can never take more ETH than the user deposited.
    function check_WithdrawBoundedByDeposit(uint96 deposited, uint256 amount) public {
        address user = address(0xA11CE);
        vm.deal(user, deposited);
        vm.prank(user);
        try vault.deposit{value: deposited}() {}
        catch {
            return;
        }
        uint256 vaultBefore = address(vault).balance;
        vm.prank(user);
        try vault.withdraw(amount) {
            assert(amount <= deposited);
            assert(address(vault).balance == vaultBefore - amount);
            assert(vault.collateralOf(user) == deposited - amount);
        } catch {
            assert(amount == 0 || amount > deposited);
        }
    }
}
