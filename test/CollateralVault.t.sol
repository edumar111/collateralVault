// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {CollateralVault} from "../src/CollateralVault.sol";
import {PriceOracle} from "../src/PriceOracle.sol";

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
    PriceOracle internal oracle;
    CollateralVault internal vault;
    address internal alice = makeAddr("alice");

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);

    function setUp() public {
        oracle = new PriceOracle(3000);
        vault = new CollateralVault(address(oracle));
        vm.deal(alice, 10 ether);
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

    function test_Withdraw_SendsEthBack() public {
        vm.startPrank(alice);
        vault.deposit{value: 2 ether}();

        vm.expectEmit(address(vault));
        emit Withdrawn(alice, 0.5 ether);
        vault.withdraw(0.5 ether);
        vm.stopPrank();

        assertEq(vault.collateralOf(alice), 1.5 ether);
        assertEq(alice.balance, 8.5 ether);
    }

    function test_Withdraw_RevertsOnZero() public {
        vm.prank(alice);
        vm.expectRevert(CollateralVault.ZeroAmount.selector);
        vault.withdraw(0);
    }

    function test_Withdraw_RevertsWhenAmountExceedsCollateral() public {
        vm.startPrank(alice);
        vault.deposit{value: 1 ether}();
        vm.expectRevert(CollateralVault.InsufficientCollateral.selector);
        vault.withdraw(1 ether + 1);
        vm.stopPrank();
    }

    function test_Withdraw_RevertsWhenTransferFails() public {
        RejectsEth user = new RejectsEth();
        user.deposit{value: 1 ether}(vault);

        vm.expectRevert(CollateralVault.TransferFailed.selector);
        user.withdraw(vault, 1 ether);

        // The revert rolls back the balance update.
        assertEq(vault.collateralOf(address(user)), 1 ether);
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

    // ---------- oracle integration ----------

    function test_GetEthPrice_ReadsFromOracle() public {
        assertEq(vault.getEthPrice(), 3000);
        oracle.setPrice(4200);
        assertEq(vault.getEthPrice(), 4200);
    }

    function test_GetEthPrice_AcceptsPriceExactlyMaxAge() public {
        vm.warp(block.timestamp + vault.MAX_PRICE_AGE());
        assertEq(vault.getEthPrice(), 3000);
    }

    function test_GetEthPrice_RevertsWhenStale() public {
        vm.warp(block.timestamp + vault.MAX_PRICE_AGE() + 1);
        vm.expectRevert(CollateralVault.StalePrice.selector);
        vault.getEthPrice();
    }

    function test_GetEthPrice_FreshAgainAfterUpdate() public {
        vm.warp(block.timestamp + 2 hours);
        oracle.setPrice(3100);
        assertEq(vault.getEthPrice(), 3100);
    }

    function test_CollateralValueAndMaxBorrow() public {
        vm.prank(alice);
        vault.deposit{value: 2 ether}();

        // 2 ETH * 3000 USD = 6000 USD; 50% LTV = 3000 USD
        assertEq(vault.collateralValueUsd(alice), 6000);
        assertEq(vault.maxBorrowUsd(alice), 3000);
    }

    function test_CollateralValue_TruncatesSmallAmounts() public {
        vm.prank(alice);
        vault.deposit{value: 0.0001 ether}();

        // 0.0001 ETH * 3000 = 0.3 USD -> truncated to 0 (whole-dollar prices)
        assertEq(vault.collateralValueUsd(alice), 0);
    }

    function test_CollateralValue_RevertsWhenStale() public {
        vm.prank(alice);
        vault.deposit{value: 1 ether}();

        vm.warp(block.timestamp + 2 hours);
        vm.expectRevert(CollateralVault.StalePrice.selector);
        vault.maxBorrowUsd(alice);
    }
}
