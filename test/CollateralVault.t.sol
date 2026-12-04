// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {CollateralVault} from "../src/CollateralVault.sol";
import {VaultUSD} from "../src/VaultUSD.sol";
import {MockPriceOracle} from "./mocks/MockPriceOracle.sol";

/// @dev Contract without receive/fallback, so ETH transfers to it fail.
contract RejectsEth {
    function deposit(CollateralVault vault) external payable {
        vault.deposit{value: msg.value}();
    }

    function withdraw(CollateralVault vault, uint256 amount) external {
        vault.withdraw(amount);
    }
}

contract CollateralVaultTest is Test {
    uint256 internal constant ETH_PRICE = 3000e18;
    uint256 internal constant CEILING = 100_000e18;

    MockPriceOracle internal oracle;
    CollateralVault internal vault;
    VaultUSD internal vusd;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob"); // liquidator

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event Borrowed(address indexed user, uint256 amount);
    event Repaid(address indexed user, uint256 amount);
    event Liquidated(address indexed user, address indexed liquidator, uint256 debtCovered, uint256 collateralSeized);
    event DebtCeilingUpdated(uint256 oldCeiling, uint256 newCeiling);

    function setUp() public {
        oracle = new MockPriceOracle(ETH_PRICE);
        vault = new CollateralVault(address(oracle), CEILING);
        vusd = vault.stablecoin();
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
    }

    // ---------- helpers ----------

    function _open(address user, uint256 collateral, uint256 debt) internal {
        vm.startPrank(user);
        vault.deposit{value: collateral}();
        if (debt > 0) vault.borrow(debt);
        vm.stopPrank();
    }

    /// @dev Alice: 2 ETH at $3000 ($6000) and $3000 debt (max LTV). Bob gets vUSD to liquidate.
    function _openAliceAtMaxAndFundBob() internal {
        _open(alice, 2 ether, 3000e18);
        _open(bob, 10 ether, 10_000e18);
    }

    // ---------- constructor / admin ----------

    function test_Constructor_SetsState() public view {
        assertEq(address(vault.oracle()), address(oracle));
        assertEq(vusd.vault(), address(vault));
        assertEq(vault.debtCeiling(), CEILING);
        assertEq(vault.owner(), address(this));
    }

    function test_Constructor_RevertsOnZeroOracle() public {
        vm.expectRevert(CollateralVault.InvalidAddress.selector);
        new CollateralVault(address(0), CEILING);
    }

    function test_Constructor_RevertsOnCeilingAboveMax() public {
        uint256 tooHigh = vault.MAX_DEBT_CEILING() + 1;
        vm.expectRevert(CollateralVault.InvalidDebtCeiling.selector);
        new CollateralVault(address(oracle), tooHigh);
    }

    function test_SetDebtCeiling() public {
        vm.expectEmit(address(vault));
        emit DebtCeilingUpdated(CEILING, 500e18);
        vault.setDebtCeiling(500e18);
        assertEq(vault.debtCeiling(), 500e18);
    }

    function test_SetDebtCeiling_RevertsForNonOwner() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vault.setDebtCeiling(1);
    }

    function test_SetDebtCeiling_RevertsAboveMax() public {
        uint256 tooHigh = vault.MAX_DEBT_CEILING() + 1;
        vm.expectRevert(CollateralVault.InvalidDebtCeiling.selector);
        vault.setDebtCeiling(tooHigh);
    }

    function test_OwnershipTransferIsTwoStep() public {
        vault.transferOwnership(alice);
        assertEq(vault.owner(), address(this)); // not transferred yet
        vm.prank(alice);
        vault.acceptOwnership();
        assertEq(vault.owner(), alice);
    }

    // ---------- deposit ----------

    function test_Deposit_IncreasesCollateral() public {
        vm.expectEmit(address(vault));
        emit Deposited(alice, 1 ether);

        vm.prank(alice);
        vault.deposit{value: 1 ether}();

        assertEq(vault.collateralOf(alice), 1 ether);
        assertEq(address(vault).balance, 1 ether);
    }

    function test_Deposit_RevertsOnZero() public {
        vm.prank(alice);
        vm.expectRevert(CollateralVault.ZeroAmount.selector);
        vault.deposit();
    }

    // ---------- withdraw ----------

    function test_Withdraw_WithoutDebt() public {
        _open(alice, 2 ether, 0);

        vm.expectEmit(address(vault));
        emit Withdrawn(alice, 0.5 ether);
        vm.prank(alice);
        vault.withdraw(0.5 ether);

        assertEq(vault.collateralOf(alice), 1.5 ether);
        assertEq(alice.balance, 98.5 ether);
    }

    function test_Withdraw_WithoutDebtWorksWhenPriceIsStale() public {
        _open(alice, 1 ether, 0);
        vm.warp(block.timestamp + 1 days);

        vm.prank(alice);
        vault.withdraw(1 ether);
        assertEq(vault.collateralOf(alice), 0);
    }

    function test_Withdraw_RevertsOnZero() public {
        vm.prank(alice);
        vm.expectRevert(CollateralVault.ZeroAmount.selector);
        vault.withdraw(0);
    }

    function test_Withdraw_RevertsWhenAmountExceedsCollateral() public {
        _open(alice, 1 ether, 0);
        vm.prank(alice);
        vm.expectRevert(CollateralVault.InsufficientCollateral.selector);
        vault.withdraw(1 ether + 1);
    }

    function test_Withdraw_WithDebtUpToLtvLimit() public {
        // $1500 debt needs $3000 of collateral at 50% LTV = 1 ETH.
        _open(alice, 2 ether, 1500e18);

        vm.prank(alice);
        vault.withdraw(1 ether);
        assertEq(vault.collateralOf(alice), 1 ether);
    }

    function test_Withdraw_RevertsWhenItBreaksLtv() public {
        _open(alice, 2 ether, 1500e18);

        vm.prank(alice);
        vm.expectRevert(CollateralVault.BorrowLimitExceeded.selector);
        vault.withdraw(1 ether + 1);
    }

    function test_Withdraw_RevertsWhenTransferFails() public {
        RejectsEth user = new RejectsEth();
        user.deposit{value: 1 ether}(vault);

        vm.expectRevert(CollateralVault.TransferFailed.selector);
        user.withdraw(vault, 1 ether);
        assertEq(vault.collateralOf(address(user)), 1 ether);
    }

    // ---------- borrow ----------

    function test_Borrow_MintsVusdAndRecordsDebt() public {
        _open(alice, 2 ether, 0);

        vm.expectEmit(address(vault));
        emit Borrowed(alice, 1000e18);
        vm.prank(alice);
        vault.borrow(1000e18);

        assertEq(vault.debtOf(alice), 1000e18);
        assertEq(vault.totalDebt(), 1000e18);
        assertEq(vusd.balanceOf(alice), 1000e18);
        assertEq(vault.availableToBorrow(alice), 2000e18);
    }

    function test_Borrow_ExactlyAtLtvLimit() public {
        _open(alice, 2 ether, 3000e18);
        assertEq(vault.debtOf(alice), 3000e18);
        assertEq(vault.availableToBorrow(alice), 0);
    }

    function test_Borrow_RevertsAboveLtvLimit() public {
        _open(alice, 2 ether, 0);
        vm.prank(alice);
        vm.expectRevert(CollateralVault.BorrowLimitExceeded.selector);
        vault.borrow(3000e18 + 1);
    }

    function test_Borrow_RevertsOnZero() public {
        vm.prank(alice);
        vm.expectRevert(CollateralVault.ZeroAmount.selector);
        vault.borrow(0);
    }

    function test_Borrow_RevertsBelowMinDebt() public {
        _open(alice, 2 ether, 0);
        vm.prank(alice);
        vm.expectRevert(CollateralVault.DebtBelowMinimum.selector);
        vault.borrow(10e18 - 1);
    }

    function test_Borrow_RevertsAboveDebtCeiling() public {
        vault.setDebtCeiling(1000e18);
        _open(alice, 2 ether, 1000e18);

        vm.prank(alice);
        vm.expectRevert(CollateralVault.DebtCeilingExceeded.selector);
        vault.borrow(10e18);
    }

    function test_Borrow_RevertsWhenPriceIsStale() public {
        _open(alice, 2 ether, 0);
        vm.warp(block.timestamp + vault.MAX_PRICE_AGE() + 1);

        vm.prank(alice);
        vm.expectRevert(CollateralVault.StalePrice.selector);
        vault.borrow(100e18);
    }

    function test_Borrow_RevertsWhenPriceIsZero() public {
        _open(alice, 2 ether, 0);
        oracle.setPrice(0);

        vm.prank(alice);
        vm.expectRevert(CollateralVault.InvalidPrice.selector);
        vault.borrow(100e18);
    }

    // ---------- repay ----------

    function test_Repay_Partial() public {
        _open(alice, 2 ether, 1000e18);

        vm.expectEmit(address(vault));
        emit Repaid(alice, 400e18);
        vm.prank(alice);
        vault.repay(400e18);

        assertEq(vault.debtOf(alice), 600e18);
        assertEq(vault.totalDebt(), 600e18);
        assertEq(vusd.balanceOf(alice), 600e18);
    }

    function test_Repay_AllWithMaxUint() public {
        _open(alice, 2 ether, 1000e18);

        vm.prank(alice);
        vault.repay(type(uint256).max);

        assertEq(vault.debtOf(alice), 0);
        assertEq(vusd.totalSupply(), 0);
        assertEq(vault.healthFactor(alice), type(uint256).max);
    }

    function test_Repay_WorksWhenPriceIsStale() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 1 days);

        vm.prank(alice);
        vault.repay(1000e18);
        assertEq(vault.debtOf(alice), 0);
    }

    function test_Repay_RevertsWhenExceedsDebt() public {
        _open(alice, 2 ether, 1000e18);
        vm.prank(alice);
        vm.expectRevert(CollateralVault.RepayExceedsDebt.selector);
        vault.repay(1000e18 + 1);
    }

    function test_Repay_RevertsOnZeroOrNoDebt() public {
        vm.startPrank(alice);
        vm.expectRevert(CollateralVault.ZeroAmount.selector);
        vault.repay(0);
        vm.expectRevert(CollateralVault.ZeroAmount.selector);
        vault.repay(type(uint256).max); // no debt
        vm.stopPrank();
    }

    function test_Repay_RevertsWhenLeavingDust() public {
        _open(alice, 2 ether, 100e18);
        vm.prank(alice);
        vm.expectRevert(CollateralVault.DebtBelowMinimum.selector);
        vault.repay(95e18); // would leave 5 vUSD
    }

    function test_Repay_RevertsWithoutEnoughVusd() public {
        _open(alice, 2 ether, 1000e18);
        vm.prank(alice);
        vusd.transfer(bob, 500e18);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, 500e18, 1000e18));
        vault.repay(1000e18);
    }

    // ---------- health factor & views ----------

    function test_Views() public {
        _open(alice, 2 ether, 3000e18);

        assertEq(vault.getEthPrice(), ETH_PRICE);
        assertEq(vault.collateralValueUsd(alice), 6000e18);
        assertEq(vault.maxBorrowUsd(alice), 3000e18);
        // 6000 * 65% / 3000 = 1.3
        assertEq(vault.healthFactor(alice), 1.3e18);
    }

    function test_HealthFactor_DropsWithPrice() public {
        _open(alice, 2 ether, 3000e18);
        oracle.setPrice(2000e18);
        // 4000 * 65% / 3000 = 0.8666...
        assertEq(vault.healthFactor(alice), uint256(4000e18) * 6500 * 1e18 / (10_000 * 3000e18));
        assertLt(vault.healthFactor(alice), 1e18);
    }

    function test_GetEthPrice_AcceptsPriceExactlyMaxAge() public {
        vm.warp(block.timestamp + vault.MAX_PRICE_AGE());
        assertEq(vault.getEthPrice(), ETH_PRICE);
    }

    function test_GetEthPrice_RevertsWhenStale() public {
        vm.warp(block.timestamp + vault.MAX_PRICE_AGE() + 1);
        vm.expectRevert(CollateralVault.StalePrice.selector);
        vault.getEthPrice();
    }

    // ---------- liquidation ----------

    function test_Liquidate_RevertsWhenHealthy() public {
        _openAliceAtMaxAndFundBob();
        vm.prank(bob);
        vm.expectRevert(CollateralVault.PositionHealthy.selector);
        vault.liquidate(alice, 1000e18);
    }

    function test_Liquidate_RevertsWithoutDebt() public {
        _open(alice, 1 ether, 0);
        vm.prank(bob);
        vm.expectRevert(CollateralVault.PositionHealthy.selector);
        vault.liquidate(alice, 1);
    }

    function test_Liquidate_AfterPriceDrop() public {
        _openAliceAtMaxAndFundBob();
        oracle.setPrice(2000e18); // alice HF = 0.866

        uint256 bobEthBefore = bob.balance;
        // 1500 * 1.05 / 2000 = 0.7875 ETH
        uint256 expectedSeized = 0.7875 ether;

        vm.expectEmit(address(vault));
        emit Liquidated(alice, bob, 1500e18, expectedSeized);
        vm.prank(bob);
        vault.liquidate(alice, 1500e18);

        assertEq(bob.balance - bobEthBefore, expectedSeized);
        assertEq(vusd.balanceOf(bob), 10_000e18 - 1500e18);
        assertEq(vault.debtOf(alice), 1500e18);
        assertEq(vault.collateralOf(alice), 2 ether - expectedSeized);
        assertEq(vault.totalDebt(), vusd.totalSupply());
        // Remaining: 1.2125 ETH = $2425; 2425 * 65% / 1500 = 1.05 -> healthy again
        assertGt(vault.healthFactor(alice), 1e18);
    }

    function test_Liquidate_RevertsAboveCloseFactor() public {
        _openAliceAtMaxAndFundBob();
        oracle.setPrice(2000e18);

        vm.prank(bob);
        vm.expectRevert(CollateralVault.CloseFactorExceeded.selector);
        vault.liquidate(alice, 1500e18 + 1);
    }

    function test_Liquidate_SmallPositionCanBeClosedFully() public {
        // 0.01 ETH ($30) and 15 vUSD debt (< 2 * MIN_DEBT)
        _open(alice, 0.01 ether, 15e18);
        _open(bob, 10 ether, 1000e18);
        oracle.setPrice(2000e18); // HF = 20 * 0.65 / 15 = 0.867

        vm.prank(bob);
        vault.liquidate(alice, 15e18);

        assertEq(vault.debtOf(alice), 0);
        // 15 * 1.05 / 2000 = 0.007875 ETH
        assertEq(vault.collateralOf(alice), 0.01 ether - 0.007875 ether);
    }

    function test_Liquidate_RevertsWhenLeavingDust() public {
        _open(alice, 0.01 ether, 15e18);
        _open(bob, 10 ether, 1000e18);
        oracle.setPrice(2000e18);

        vm.prank(bob);
        vm.expectRevert(CollateralVault.DebtBelowMinimum.selector);
        vault.liquidate(alice, 10e18); // would leave 5 vUSD
    }

    function test_Liquidate_BadDebtSeizesAllCollateral() public {
        _openAliceAtMaxAndFundBob();
        oracle.setPrice(500e18); // 2 ETH = $1000 < $3000 debt

        // 1500 * 1.05 / 500 = 3.15 ETH > 2 ETH available -> capped
        vm.prank(bob);
        vault.liquidate(alice, 1500e18);

        assertEq(vault.collateralOf(alice), 0);
        assertEq(vault.debtOf(alice), 1500e18); // unbacked (bad debt)
        assertEq(vault.totalDebt(), vusd.totalSupply());
    }

    function test_Liquidate_RevertsWhenLiquidatorLacksVusd() public {
        _open(alice, 2 ether, 3000e18);
        oracle.setPrice(2000e18);

        address carol = makeAddr("carol");
        vm.prank(carol);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, carol, 0, 1000e18));
        vault.liquidate(alice, 1000e18);
    }

    function test_Liquidate_RevertsWhenPriceIsStale() public {
        _openAliceAtMaxAndFundBob();
        oracle.setPrice(2000e18);
        vm.warp(block.timestamp + vault.MAX_PRICE_AGE() + 1);

        vm.prank(bob);
        vm.expectRevert(CollateralVault.StalePrice.selector);
        vault.liquidate(alice, 1000e18);
    }

    // ---------- fuzz ----------

    function testFuzz_BorrowWithinLtvIsAlwaysHealthy(uint256 collateral, uint256 price, uint256 amount) public {
        vault.setDebtCeiling(vault.MAX_DEBT_CEILING());
        collateral = bound(collateral, 0.01 ether, 100 ether);
        price = bound(price, 100e18, 100_000e18);
        oracle.setPrice(price);

        _open(alice, collateral, 0);
        uint256 maxDebt = vault.maxBorrowUsd(alice);
        vm.assume(maxDebt >= vault.MIN_DEBT());
        amount = bound(amount, vault.MIN_DEBT(), maxDebt);

        vm.prank(alice);
        vault.borrow(amount);

        assertGe(vault.healthFactor(alice), 1e18);
        assertEq(vault.totalDebt(), vusd.totalSupply());
    }

    function testFuzz_DepositThenWithdraw(uint96 depositAmount, uint96 withdrawAmount) public {
        vm.assume(depositAmount > 0);
        withdrawAmount = uint96(bound(withdrawAmount, 1, depositAmount));
        vm.deal(alice, depositAmount);

        vm.startPrank(alice);
        vault.deposit{value: depositAmount}();
        vault.withdraw(withdrawAmount);
        vm.stopPrank();

        assertEq(vault.collateralOf(alice), uint256(depositAmount) - withdrawAmount);
        assertEq(alice.balance, withdrawAmount);
    }

    function testFuzz_LiquidationKeepsAccountingConsistent(uint256 newPrice, uint256 cover) public {
        _openAliceAtMaxAndFundBob();
        newPrice = bound(newPrice, 100e18, 2300e18); // HF < 1 below ~$2307
        oracle.setPrice(newPrice);
        cover = bound(cover, 1, 1500e18);

        vm.prank(bob);
        vault.liquidate(alice, cover);

        assertEq(vault.totalDebt(), vusd.totalSupply());
        assertEq(address(vault).balance, vault.collateralOf(alice) + vault.collateralOf(bob));
    }
}
