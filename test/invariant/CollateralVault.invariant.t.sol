// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, console} from "forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CollateralVault} from "../../src/CollateralVault.sol";
import {VaultUSD} from "../../src/VaultUSD.sol";
import {MockPriceOracle} from "../mocks/MockPriceOracle.sol";
import {Handler} from "./Handler.sol";

/// @notice Stateful fuzzing: random sequences of deposits, withdrawals, loans, repayments,
/// liquidations, price moves and time jumps must never break the vault's accounting.
/// @dev fail-on-revert: the handler only sends valid calls, so any revert is a bug.
/// forge-config: default.invariant.fail-on-revert = true
contract CollateralVaultInvariantTest is Test {
    CollateralVault internal vault;
    VaultUSD internal vusd;
    MockPriceOracle internal oracle;
    Handler internal handler;

    function setUp() public {
        oracle = new MockPriceOracle(3000e18);
        vault = new CollateralVault(address(oracle), 1_000_000e18, 500, makeAddr("treasury")); // 5% fee
        vusd = vault.stablecoin();
        handler = new Handler(vault, oracle);

        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](9);
        selectors[0] = Handler.deposit.selector;
        selectors[1] = Handler.withdraw.selector;
        selectors[2] = Handler.borrow.selector;
        selectors[3] = Handler.repay.selector;
        selectors[4] = Handler.liquidate.selector;
        selectors[5] = Handler.changePrice.selector;
        selectors[6] = Handler.skipTime.selector;
        selectors[7] = Handler.accrue.selector;
        selectors[8] = Handler.fundFromTreasury.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @notice The vault holds exactly the ETH users deposited and have not withdrawn or lost.
    function invariant_EthBalanceMatchesCollateral() public view {
        uint256 sum = vault.collateralOf(vault.treasury()); // ETH received for covering shortfalls
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            sum += vault.collateralOf(handler.actors(i));
        }
        assertEq(address(vault).balance, sum);
    }

    /// @notice The treasury's ETH is exactly what it was paid for covering shortfalls.
    function invariant_TreasuryEthMatchesPayments() public view {
        assertEq(vault.collateralOf(vault.treasury()), handler.ghostEthToTreasury());
    }

    /// @notice Covering a shortfall never pays the treasury less ETH than the vUSD it gives up.
    function invariant_TreasuryNeverUnderpaid() public view {
        assertFalse(handler.ghostTreasuryUnderpaid());
    }

    /// @notice Every vUSD in circulation is backed by debt, including interest not yet minted,
    /// except for the rounding dust forgiven when positions are closed (ROUNDING_TOLERANCE).
    function invariant_SupplyNeverExceedsDebt() public view {
        assertLe(vusd.totalSupply(), vault.totalDebt() + handler.ghostForgiven());
    }

    /// @notice Up to the last accrual, supply and debt differ only by rounding: debt can exceed
    /// supply by at most 1 wei per rounding operation, and supply can exceed debt only by the
    /// forgiven dust. (Interest after the last accrual is owed but not minted yet.)
    function invariant_SupplyMatchesAccruedDebt() public view {
        uint256 accruedDebt = Math.mulDiv(vault.totalNormalizedDebt(), vault.rateIndex(), 1e27, Math.Rounding.Ceil);
        uint256 supply = vusd.totalSupply();
        assertLe(supply, accruedDebt + handler.ghostForgiven());
        if (accruedDebt > supply) {
            assertLe(accruedDebt - supply, handler.ghostRoundingOps() + handler.actorCount());
        }
    }

    /// @notice Forgiveness is bounded: each closed position forgives at most ROUNDING_TOLERANCE.
    function invariant_ForgivenDustIsBounded() public view {
        uint256 closures = handler.calls(keccak256("repay:full")) + handler.calls(keccak256("liquidate"));
        assertLe(handler.ghostForgiven(), closures * vault.ROUNDING_TOLERANCE());
    }

    /// @notice The global normalized debt is exactly the sum of the users' normalized debt.
    function invariant_NormalizedDebtSumsUp() public view {
        uint256 sum;
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            sum += vault.normalizedDebtOf(handler.actors(i));
        }
        assertEq(vault.totalNormalizedDebt(), sum);
    }

    /// @notice totalDebt matches the sum of individual debts (each rounds up by at most 1 wei).
    function invariant_TotalDebtMatchesUserDebts() public view {
        uint256 sum;
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            sum += vault.debtOf(handler.actors(i));
        }
        uint256 total = vault.totalDebt();
        assertGe(sum, total);
        assertLe(sum - total, handler.actorCount());
    }

    /// @notice Non-zero debts never fall below MIN_DEBT (no dust positions).
    function invariant_NoDustDebt() public view {
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            uint256 debt = vault.debtOf(handler.actors(i));
            assertTrue(debt == 0 || debt >= vault.MIN_DEBT());
        }
    }

    /// @notice Interest only ever increases debt.
    function invariant_RateIndexNeverDecreases() public view {
        assertFalse(handler.ghostRateIndexDecreased());
        assertGe(vault.rateIndex(), 1e27);
    }

    /// @notice Borrowing or withdrawing can never leave the caller liquidatable.
    function invariant_UserActionsKeepCallerHealthy() public view {
        assertFalse(handler.ghostUserLeftUnhealthy());
    }

    /// @dev Prints how many calls of each kind succeeded (run with -vv).
    function afterInvariant() external view {
        string[11] memory names = [
            "deposit",
            "withdraw",
            "withdraw:rejected",
            "borrow",
            "repay",
            "repay:full",
            "liquidate",
            "changePrice",
            "skipTime",
            "accrue",
            "fundFromTreasury"
        ];
        for (uint256 i = 0; i < names.length; i++) {
            console.log(names[i], handler.calls(keccak256(bytes(names[i]))));
        }
    }
}
