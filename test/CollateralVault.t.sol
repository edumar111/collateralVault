// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, Vm} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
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

/// @dev Re-enters the vault when it receives ETH and records the revert reason.
contract ReentrantAttacker {
    CollateralVault internal immutable vault;
    bytes public reentryCall;
    bytes4 public caughtError;

    constructor(CollateralVault vault_) {
        vault = vault_;
    }

    function setReentryCall(bytes calldata data) external {
        reentryCall = data;
    }

    function deposit() external payable {
        vault.deposit{value: msg.value}();
    }

    function borrow(uint256 amount) external {
        vault.borrow(amount);
    }

    function withdraw(uint256 amount) external {
        vault.withdraw(amount);
    }

    function liquidate(address user, uint256 amount) external {
        vault.liquidate(user, amount);
    }

    receive() external payable {
        if (reentryCall.length == 0) return;
        (bool ok, bytes memory reason) = address(vault).call(reentryCall);
        require(!ok, "reentry succeeded");
        caughtError = bytes4(reason);
    }
}

contract CollateralVaultTest is Test {
    uint256 internal constant ETH_PRICE = 3000e18;
    uint256 internal constant CEILING = 100_000e18;
    uint256 internal constant FEE_BPS = 200; // 2% per year

    MockPriceOracle internal oracle;
    CollateralVault internal vault;
    VaultUSD internal vusd;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob"); // liquidator
    address internal treasury = makeAddr("treasury");

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event Borrowed(address indexed user, uint256 amount);
    event Repaid(address indexed user, uint256 amount);
    event Liquidated(address indexed user, address indexed liquidator, uint256 debtCovered, uint256 collateralSeized);
    event DebtCeilingUpdated(uint256 oldCeiling, uint256 newCeiling);
    event StabilityFeeUpdated(uint256 oldFeeBps, uint256 newFeeBps);
    event InterestAccrued(uint256 newRateIndex, uint256 interest);
    event GuardianUpdated(address indexed oldGuardian, address indexed newGuardian);

    function setUp() public {
        oracle = new MockPriceOracle(ETH_PRICE);
        vault = new CollateralVault(address(oracle), CEILING, FEE_BPS, treasury);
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

    /// @dev Moves time forward (the mock oracle never goes stale).
    function _skip(uint256 seconds_) internal {
        vm.warp(block.timestamp + seconds_);
    }

    /// @dev Gives `user` vUSD from the treasury's accrued interest (to repay interest).
    function _fundFromTreasury(address user, uint256 amount) internal {
        vault.accrue();
        vm.prank(treasury);
        vusd.transfer(user, amount);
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
        assertEq(vault.stabilityFeeBps(), FEE_BPS);
        assertEq(vault.treasury(), treasury);
        assertEq(vault.rateIndex(), 1e27);
        assertEq(vault.lastAccrual(), block.timestamp);
        assertEq(vault.owner(), address(this));
    }

    function test_Constructor_RevertsOnZeroAddresses() public {
        vm.expectRevert(CollateralVault.InvalidAddress.selector);
        new CollateralVault(address(0), CEILING, FEE_BPS, treasury);
        vm.expectRevert(CollateralVault.InvalidAddress.selector);
        new CollateralVault(address(oracle), CEILING, FEE_BPS, address(0));
    }

    function test_Constructor_RevertsOnCeilingAboveMax() public {
        uint256 tooHigh = vault.MAX_DEBT_CEILING() + 1;
        vm.expectRevert(CollateralVault.InvalidDebtCeiling.selector);
        new CollateralVault(address(oracle), tooHigh, FEE_BPS, treasury);
    }

    function test_Constructor_RevertsOnFeeAboveMax() public {
        uint256 tooHigh = vault.MAX_STABILITY_FEE_BPS() + 1;
        vm.expectRevert(CollateralVault.InvalidStabilityFee.selector);
        new CollateralVault(address(oracle), CEILING, tooHigh, treasury);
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

    function test_Withdraw_WithoutDebtWorksWhenOracleIsDown() public {
        _open(alice, 1 ether, 0);
        oracle.setDown(true);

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

    function test_Borrow_RevertsWhenOracleIsDown() public {
        _open(alice, 2 ether, 0);
        oracle.setDown(true);

        vm.prank(alice);
        vm.expectRevert(MockPriceOracle.OracleDown.selector);
        vault.borrow(100e18);
    }

    function test_Withdraw_WithDebtRevertsWhenOracleIsDown() public {
        _open(alice, 2 ether, 1000e18);
        oracle.setDown(true);

        vm.prank(alice);
        vm.expectRevert(MockPriceOracle.OracleDown.selector);
        vault.withdraw(0.1 ether);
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

    function test_Repay_WorksWhenOracleIsDown() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 1 days);
        oracle.setDown(true);

        vm.prank(alice);
        vault.repay(500e18);
        assertLt(vault.debtOf(alice), 501e18);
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

    function test_GetEthPrice_BubblesUpOracleRevert() public {
        oracle.setDown(true);
        vm.expectRevert(MockPriceOracle.OracleDown.selector);
        vault.getEthPrice();
    }

    function test_Views_WithoutDebtDoNotNeedOracle() public {
        _open(alice, 1 ether, 0);
        oracle.setDown(true);
        assertEq(vault.healthFactor(alice), type(uint256).max);
        assertEq(vault.debtOf(alice), 0);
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

    function test_Liquidate_RevertsWhenOracleIsDown() public {
        _openAliceAtMaxAndFundBob();
        oracle.setPrice(2000e18);
        oracle.setDown(true);

        vm.prank(bob);
        vm.expectRevert(MockPriceOracle.OracleDown.selector);
        vault.liquidate(alice, 1000e18);
    }

    // ---------- interest ----------

    function test_Interest_OneYearAtTwoPercent() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 365 days);

        assertEq(vault.debtOf(alice), 1020e18);
        assertEq(vault.totalDebt(), 1020e18);
        // Nothing minted until someone calls accrue().
        assertEq(vusd.balanceOf(treasury), 0);
    }

    function test_Interest_AccrueMintsToTreasury() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 365 days);

        vm.expectEmit(address(vault));
        emit InterestAccrued(1.02e27, 20e18);
        vault.accrue();

        assertEq(vault.rateIndex(), 1.02e27);
        assertEq(vusd.balanceOf(treasury), 20e18);
        assertEq(vusd.totalSupply(), vault.totalDebt());
    }

    function test_Interest_CompoundsAcrossAccruals() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 365 days / 2);
        vault.accrue();
        vm.warp(block.timestamp + 365 days / 2);

        // 1000 * 1.01 * 1.01 = 1020.1
        assertEq(vault.debtOf(alice), 1020.1e18);
    }

    function test_Interest_AccrueTwiceInSameBlockIsNoOp() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 30 days);
        vault.accrue();
        uint256 supply = vusd.totalSupply();
        vault.accrue();
        assertEq(vusd.totalSupply(), supply);
    }

    function test_Interest_ZeroFeeMeansNoInterest() public {
        vault.setStabilityFee(0);
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 365 days);
        assertEq(vault.debtOf(alice), 1000e18);
    }

    function test_Interest_IsAddedToBorrowedAmount() public {
        _open(alice, 2 ether, 1000e18);
        _skip(365 days);

        vm.prank(alice);
        vault.borrow(500e18);
        // The new normalized amount rounds up, so the debt may be 1 wei higher (favors the protocol).
        assertApproxEqAbs(vault.debtOf(alice), 1520e18, 1);
        assertGe(vault.debtOf(alice), 1520e18);
    }

    function test_Interest_RepayAllIncludingInterest() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 365 days);
        _fundFromTreasury(alice, 20e18);

        vm.prank(alice);
        vault.repay(type(uint256).max);

        assertEq(vault.debtOf(alice), 0);
        assertEq(vault.totalNormalizedDebt(), 0);
        assertEq(vusd.totalSupply(), 0);
    }

    function test_Interest_CountsTowardsDebtCeiling() public {
        vault.setDebtCeiling(1000e18);
        _open(alice, 2 ether, 1000e18);
        _skip(30 days);

        vm.prank(alice);
        vm.expectRevert(CollateralVault.DebtCeilingExceeded.selector);
        vault.borrow(10e18);
    }

    function test_Interest_CanMakePositionLiquidatable() public {
        vault.setStabilityFee(vault.MAX_STABILITY_FEE_BPS()); // 20%
        _openAliceAtMaxAndFundBob(); // HF 1.3 at a constant price

        _skip(2 * 365 days); // debt 3000 -> ~4200
        assertLt(vault.healthFactor(alice), 1e18);

        vm.prank(bob);
        vault.liquidate(alice, 1000e18);
    }

    function test_SetStabilityFee_AccruesAtOldRateFirst() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 365 days);

        vm.expectEmit(address(vault));
        emit StabilityFeeUpdated(FEE_BPS, 1000);
        vault.setStabilityFee(1000); // 10%

        assertEq(vault.debtOf(alice), 1020e18); // first year at 2%
        vm.warp(block.timestamp + 365 days);
        assertEq(vault.debtOf(alice), 1122e18); // second year at 10%
    }

    function test_SetStabilityFee_RevertsForNonOwner() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vault.setStabilityFee(100);
    }

    function test_SetStabilityFee_RevertsAboveMax() public {
        uint256 tooHigh = vault.MAX_STABILITY_FEE_BPS() + 1;
        vm.expectRevert(CollateralVault.InvalidStabilityFee.selector);
        vault.setStabilityFee(tooHigh);
    }

    // ---------- pause & guardian ----------

    function _pausedWithAliceDebt() internal {
        _open(alice, 2 ether, 1000e18);
        vault.pause();
    }

    function test_Pause_ByOwnerAndGuardian() public {
        address guardian = makeAddr("guardian");
        vault.setGuardian(guardian);

        vm.prank(guardian);
        vault.pause();
        assertTrue(vault.paused());

        vault.unpause();
        vault.pause(); // owner can pause too
        assertTrue(vault.paused());
    }

    function test_Pause_RevertsForOthers() public {
        vm.prank(alice);
        vm.expectRevert(CollateralVault.NotOwnerOrGuardian.selector);
        vault.pause();
    }

    function test_Unpause_OnlyOwnerNotGuardian() public {
        address guardian = makeAddr("guardian");
        vault.setGuardian(guardian);
        vault.pause();

        vm.prank(guardian);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, guardian));
        vault.unpause();

        vault.unpause();
        assertFalse(vault.paused());
    }

    function test_SetGuardian_EmitsAndCanBeRemoved() public {
        address guardian = makeAddr("guardian");
        vm.expectEmit(address(vault));
        emit GuardianUpdated(address(0), guardian);
        vault.setGuardian(guardian);
        assertEq(vault.guardian(), guardian);

        vault.setGuardian(address(0));
        vm.prank(guardian);
        vm.expectRevert(CollateralVault.NotOwnerOrGuardian.selector);
        vault.pause();
    }

    function test_SetGuardian_RevertsForNonOwner() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vault.setGuardian(alice);
    }

    function test_RenounceOwnership_IsDisabled() public {
        vm.expectRevert(CollateralVault.RenounceDisabled.selector);
        vault.renounceOwnership();
        assertEq(vault.owner(), address(this));

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vault.renounceOwnership();
    }

    function test_Paused_BlocksBorrowAndDebtWithdraw() public {
        _pausedWithAliceDebt();

        vm.startPrank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vault.borrow(100e18);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vault.withdraw(0.1 ether);
        vm.stopPrank();
    }

    function test_Paused_UsersCanStillExitByRepaying() public {
        _pausedWithAliceDebt();

        vm.startPrank(alice);
        vault.repay(type(uint256).max);
        vault.withdraw(2 ether); // debt-free withdraw ignores the pause
        vm.stopPrank();

        assertEq(vault.collateralOf(alice), 0);
        assertEq(alice.balance, 100 ether);
    }

    function test_Paused_DebtFreeWithdrawWorks() public {
        _open(alice, 1 ether, 0);
        vault.pause();
        vm.prank(alice);
        vault.withdraw(1 ether);
        assertEq(vault.collateralOf(alice), 0);
    }

    function test_Paused_LiquidationsStillWork() public {
        _openAliceAtMaxAndFundBob();
        vault.pause();
        oracle.setPrice(2000e18);

        vm.prank(bob);
        vault.liquidate(alice, 1500e18);
        assertEq(vault.debtOf(alice), 1500e18);
    }

    /// @dev F-02: liquidations run during a pause, so users must be able to add collateral.
    function test_Paused_DepositStillWorksToDefendPosition() public {
        _openAliceAtMaxAndFundBob(); // HF 1.3
        vault.pause();
        oracle.setPrice(2000e18); // HF 0.87: liquidatable

        vm.prank(alice);
        vault.deposit{value: 1 ether}(); // allowed while paused
        assertGe(vault.healthFactor(alice), 1e18); // 3 ETH * $2000 * 65% / $3000 = 1.3

        vm.prank(bob);
        vm.expectRevert(CollateralVault.PositionHealthy.selector);
        vault.liquidate(alice, 1000e18);
    }

    // ---------- rounding tolerance (F-01) ----------

    /// @dev Builds the F-01 scenario: Alice holds every vUSD in existence, which is 1 wei
    /// less than her debt because debts round up and minted interest rounds down.
    function _aliceHoldsAllVusdButOneWeiShort() internal returns (uint256 debt) {
        _open(alice, 1 ether, 1000e18);
        vm.warp(block.timestamp + 37 days + 13 hours + 7 seconds);
        vault.accrue();
        uint256 interest = vusd.balanceOf(treasury);
        vm.prank(treasury);
        vusd.transfer(alice, interest);

        debt = vault.debtOf(alice);
        assertEq(vusd.balanceOf(alice), vusd.totalSupply());
        assertEq(debt - vusd.totalSupply(), 1);
    }

    function test_RoundingTolerance_LastBorrowerCanFullyRepay() public {
        _aliceHoldsAllVusdButOneWeiShort();

        vm.startPrank(alice);
        vault.repay(type(uint256).max);
        vault.withdraw(1 ether); // all the collateral comes back
        vm.stopPrank();

        assertEq(vault.debtOf(alice), 0);
        assertEq(vault.totalNormalizedDebt(), 0);
        assertEq(vusd.totalSupply(), 0);
        assertEq(vault.collateralOf(alice), 0);
    }

    /// @dev Beyond the rounding tolerance the treasury must cover the shortfall; here it has
    /// already handed all its vUSD to Alice, so there is nothing left to cover it with.
    function test_RoundingTolerance_RevertsWhenTreasuryCannotCover() public {
        _aliceHoldsAllVusdButOneWeiShort();
        uint256 shortfall = vault.ROUNDING_TOLERANCE() + 1;
        vm.prank(alice);
        vusd.transfer(bob, shortfall - 1); // now short by more than the tolerance

        vm.prank(alice);
        vm.expectRevert(CollateralVault.InsufficientTreasuryVusd.selector);
        vault.repay(type(uint256).max);
    }

    function test_RoundingTolerance_PartialRepayForgivesOnlyDust() public {
        _open(alice, 2 ether, 1000e18);
        uint256 tolerance = vault.ROUNDING_TOLERANCE();

        // Leaving one wei more than the tolerance is still dust: rejected.
        vm.prank(alice);
        vm.expectRevert(CollateralVault.DebtBelowMinimum.selector);
        vault.repay(1000e18 - tolerance - 1);

        // Leaving at most the tolerance closes the position.
        vm.prank(alice);
        vault.repay(1000e18 - tolerance);
        assertEq(vault.debtOf(alice), 0);
        assertEq(vusd.balanceOf(alice), tolerance); // she keeps the unpaid wei
    }

    function test_RoundingTolerance_LiquidationClosesDust() public {
        // 0.01 ETH ($30) and 15 vUSD: under 2 * MIN_DEBT, so it can be closed fully.
        _open(alice, 0.01 ether, 15e18);
        _open(bob, 10 ether, 1000e18);
        oracle.setPrice(2000e18);

        vm.prank(bob);
        vault.liquidate(alice, 15e18 - 500); // leaves 500 wei: forgiven
        assertEq(vault.debtOf(alice), 0);
    }

    // ---------- v2: shortfall covered by the treasury for collateral ----------

    event ShortfallCoveredByTreasury(address indexed user, uint256 vusdFromTreasury, uint256 ethToTreasury);

    /// @dev The scenario that broke v1: the sole borrower holds every vUSD in existence, but
    /// repays in a later block, so interest accrued in between is owed and not yet minted.
    function test_V2_SoleBorrowerClosesAcrossBlocks() public {
        _open(alice, 0.02 ether, 10e18);
        vm.warp(block.timestamp + 1 hours);
        vault.accrue();
        uint256 interest = vusd.balanceOf(treasury);
        vm.prank(treasury);
        vusd.transfer(alice, interest); // Alice holds all vUSD that exists

        vm.warp(block.timestamp + 3); // ~12 Arbitrum blocks later
        assertGt(vault.debtOf(alice), vusd.balanceOf(alice) + vault.ROUNDING_TOLERANCE()); // v1 would revert

        vm.prank(alice);
        vault.repay(type(uint256).max);

        assertEq(vault.debtOf(alice), 0);
        assertEq(vault.totalNormalizedDebt(), 0);
        uint256 paidEth = vault.collateralOf(treasury);
        assertGt(paidEth, 0);
        assertEq(vault.collateralOf(alice), 0.02 ether - paidEth);
        assertLe(vusd.totalSupply(), vault.ROUNDING_TOLERANCE());

        uint256 rest = vault.collateralOf(alice); // read before the prank
        vm.prank(alice);
        vault.withdraw(rest); // everything else comes back
        assertEq(vault.collateralOf(alice), 0);
    }

    /// @dev The usual case: the borrower kept only the principal; interest comes from the treasury.
    function test_V2_RepayAllCoversInterestWithCollateral() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 30 days); // interest: 1000 * 2% * 30/365
        uint256 shortfall = vault.debtOf(alice) - vusd.balanceOf(alice);

        vm.recordLogs();
        vm.prank(alice);
        vault.repay(type(uint256).max);
        (uint256 fromTreasury, uint256 ethPaid) = _shortfallEvent(alice);

        // Debt rounds up and minted interest rounds down: the treasury covers all but <= 1,000 wei.
        assertLe(fromTreasury, shortfall);
        assertLe(shortfall - fromTreasury, vault.ROUNDING_TOLERANCE());
        assertEq(ethPaid, (fromTreasury * 1e18 + ETH_PRICE - 1) / ETH_PRICE); // rounded up
        assertGe(ethPaid * ETH_PRICE / 1e18, fromTreasury); // treasury never underpaid

        assertEq(vault.debtOf(alice), 0);
        assertEq(vusd.balanceOf(alice), 0);
        assertEq(vusd.balanceOf(treasury), 0); // its interest was used and paid for in ETH
        assertEq(vault.collateralOf(treasury), ethPaid);
        assertEq(vault.collateralOf(alice), 2 ether - ethPaid);
        assertEq(vusd.totalSupply(), 0);
    }

    bytes32 internal constant SHORTFALL_SIG = keccak256("ShortfallCoveredByTreasury(address,uint256,uint256)");
    bytes32 internal constant TRANSFER_SIG = keccak256("Transfer(address,address,uint256)");

    /// @dev Decodes the ShortfallCoveredByTreasury event and checks it names `user`.
    function _shortfallEvent(address user) internal returns (uint256 fromTreasury, uint256 ethPaid) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(vault) && logs[i].topics[0] == SHORTFALL_SIG) {
                assertEq(logs[i].topics[1], bytes32(uint256(uint160(user))));
                return abi.decode(logs[i].data, (uint256, uint256));
            }
        }
        revert("ShortfallCoveredByTreasury not emitted");
    }

    /// @dev No ShortfallCoveredByTreasury event and no zero-value vUSD transfers (empty burns).
    function _assertNoShortfallEventOrEmptyBurns(Vm.Log[] memory logs) internal view {
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != SHORTFALL_SIG, "unexpected ShortfallCoveredByTreasury");
            if (logs[i].emitter == address(vusd) && logs[i].topics[0] == TRANSFER_SIG) {
                assertGt(abi.decode(logs[i].data, (uint256)), 0, "zero-value vUSD transfer");
            }
        }
    }

    /// @dev Alice owes exactly 10 vUSD and holds none; Bob funds the treasury with `treasuryVusd`.
    /// Everything happens in one block, so no interest is pending.
    function _aliceOwesTenHoldsNone(uint256 aliceEth, uint256 treasuryVusd) internal {
        _open(alice, aliceEth, 10e18);
        _open(bob, 10 ether, 1000e18);
        vm.prank(alice);
        vusd.transfer(bob, 10e18);
        vm.prank(bob);
        vusd.transfer(treasury, treasuryVusd);
    }

    function test_V2_Boundary_CanSpendExactlyAllCollateral() public {
        _aliceOwesTenHoldsNone(0.02 ether, 10e18);
        oracle.setPrice(500e18); // 10 vUSD now costs exactly 0.02 ETH

        vm.recordLogs();
        vm.prank(alice);
        vault.repay(type(uint256).max);
        _assertNoZeroValueTransfers(vm.getRecordedLogs());

        assertEq(vault.debtOf(alice), 0);
        assertEq(vault.collateralOf(alice), 0);
        assertEq(vault.collateralOf(treasury), 0.02 ether);
    }

    function test_V2_Boundary_TreasuryShortByExactlyTheTolerance() public {
        uint256 tolerance = vault.ROUNDING_TOLERANCE();
        _aliceOwesTenHoldsNone(1 ether, 10e18 - tolerance);
        vm.prank(alice);
        vault.repay(type(uint256).max); // the last 1,000 wei are forgiven
        assertEq(vault.debtOf(alice), 0);
        assertEq(vusd.balanceOf(treasury), 0);
    }

    function test_V2_Boundary_TreasuryShortByOneMoreReverts() public {
        _aliceOwesTenHoldsNone(1 ether, 10e18 - vault.ROUNDING_TOLERANCE() - 1);
        vm.prank(alice);
        vm.expectRevert(CollateralVault.InsufficientTreasuryVusd.selector);
        vault.repay(type(uint256).max);
    }

    /// @dev Short by exactly the tolerance: forgiven, without touching the treasury or collateral.
    function test_V2_Boundary_OwnShortfallAtToleranceIsForgiven() public {
        _open(alice, 1 ether, 10e18);
        _open(bob, 10 ether, 1000e18);
        vm.prank(bob);
        vusd.transfer(treasury, 5e18); // the treasury could cover, but must not be used
        uint256 tolerance = vault.ROUNDING_TOLERANCE(); // read before the prank
        vm.prank(alice);
        vusd.transfer(bob, tolerance);

        vm.prank(alice);
        vault.repay(type(uint256).max);
        assertEq(vault.debtOf(alice), 0);
        assertEq(vault.collateralOf(alice), 1 ether);
        assertEq(vault.collateralOf(treasury), 0);
        assertEq(vusd.balanceOf(treasury), 5e18);
    }

    function _assertNoZeroValueTransfers(Vm.Log[] memory logs) internal view {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(vusd) && logs[i].topics[0] == TRANSFER_SIG) {
                assertGt(abi.decode(logs[i].data, (uint256)), 0, "zero-value vUSD transfer");
            }
        }
    }

    function test_V2_TreasuryCanWithdrawItsEth() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 30 days);
        vm.prank(alice);
        vault.repay(type(uint256).max);

        uint256 owed = vault.collateralOf(treasury);
        vm.prank(treasury);
        vault.withdraw(owed);
        assertEq(treasury.balance, owed);
        assertEq(address(vault).balance, vault.collateralOf(alice));
    }

    function test_V2_UsesOwnVusdFirst() public {
        _open(alice, 2 ether, 1000e18);
        _open(bob, 10 ether, 1000e18);
        vm.warp(block.timestamp + 30 days);
        vm.prank(bob);
        vusd.transfer(alice, 50e18); // Alice now holds more than she owes

        vm.recordLogs();
        vm.prank(alice);
        vault.repay(type(uint256).max);
        _assertNoShortfallEventOrEmptyBurns(vm.getRecordedLogs());
        assertEq(vault.collateralOf(alice), 2 ether); // no collateral used
        assertEq(vault.collateralOf(treasury), 0);
        assertEq(vault.debtOf(alice), 0);
    }

    function test_V2_ShortfallNeedsTheOracle() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 30 days);
        oracle.setDown(true);
        vm.prank(alice);
        vm.expectRevert(MockPriceOracle.OracleDown.selector);
        vault.repay(type(uint256).max);
    }

    function test_V2_FullRepayWithOwnFundsDoesNotNeedTheOracle() public {
        _open(alice, 2 ether, 1000e18);
        _open(bob, 10 ether, 1000e18);
        vm.warp(block.timestamp + 30 days);
        vm.prank(bob);
        vusd.transfer(alice, 50e18);
        oracle.setDown(true);
        vm.prank(alice);
        vault.repay(type(uint256).max);
        assertEq(vault.debtOf(alice), 0);
    }

    function test_V2_WorksWhilePaused() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 30 days);
        vault.pause();
        vm.prank(alice);
        vault.repay(type(uint256).max);
        assertEq(vault.debtOf(alice), 0);
    }

    function test_V2_RevertsWhenCollateralCannotPay() public {
        _open(alice, 0.02 ether, 10e18);
        _open(bob, 10 ether, 1000e18);
        vm.prank(alice);
        vusd.transfer(bob, 10e18); // Alice holds no vUSD: the whole debt is the shortfall
        vm.prank(bob);
        vusd.transfer(treasury, 20e18); // the treasury could cover it
        oracle.setPrice(400e18); // but 0.02 ETH is now worth only $8 < 10 vUSD

        vm.prank(alice);
        vm.expectRevert(CollateralVault.InsufficientCollateral.selector);
        vault.repay(type(uint256).max);
    }

    /// @dev Whatever the elapsed time, a borrower who kept the principal can always close,
    /// the treasury is paid at least the value it covers, and no ETH is created or lost.
    function testFuzz_V2_RepayAllAlwaysCloses(uint256 elapsed, uint256 price) public {
        elapsed = bound(elapsed, 1, 5 * 365 days);
        price = bound(price, 1000e18, 10_000e18);
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + elapsed);
        oracle.setPrice(price);

        uint256 shortfall = vault.debtOf(alice) - vusd.balanceOf(alice);
        vm.prank(alice);
        vault.repay(type(uint256).max);

        assertEq(vault.debtOf(alice), 0);
        uint256 paidEth = vault.collateralOf(treasury);
        assertGe(paidEth * price / 1e18 + 1, shortfall); // treasury not underpaid (1 wei of rounding)
        assertEq(vault.collateralOf(alice) + paidEth, 2 ether);
        assertEq(address(vault).balance, 2 ether);
        assertLe(vusd.totalSupply(), vault.ROUNDING_TOLERANCE());
    }

    // ---------- gaps found by mutation testing ----------

    /// @dev Each debt-changing function must mint the interest accrued since the last update.
    /// The invariant handler always calls accrue() first, which hid a missing mint.
    function test_Mutation_BorrowMintsAccruedInterest() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 365 days); // no accrue() in between
        vm.prank(alice);
        vault.borrow(100e18);
        assertEq(vusd.balanceOf(treasury), 20e18); // 2% of 1000
    }

    function test_Mutation_RepayMintsAccruedInterest() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 365 days);
        vm.prank(alice);
        vault.repay(100e18);
        assertEq(vusd.balanceOf(treasury), 20e18);
    }

    function test_Mutation_LiquidateMintsAccruedInterest() public {
        _openAliceAtMaxAndFundBob(); // 3000 + 10000 vUSD of debt
        vm.warp(block.timestamp + 365 days);
        oracle.setPrice(2000e18);
        vm.prank(bob);
        vault.liquidate(alice, 1000e18);
        assertEq(vusd.balanceOf(treasury), 260e18); // 2% of 13000
    }

    function test_Mutation_SetStabilityFeeMintsAccruedInterest() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 365 days);
        vault.setStabilityFee(500);
        assertEq(vusd.balanceOf(treasury), 20e18);
    }

    function test_Mutation_LiquidateRevertsOnZero() public {
        _openAliceAtMaxAndFundBob();
        oracle.setPrice(2000e18);
        vm.prank(bob);
        vm.expectRevert(CollateralVault.ZeroAmount.selector);
        vault.liquidate(alice, 0);
    }

    function test_Mutation_AvailableToBorrowIsZeroWhenUnderwater() public {
        _open(alice, 2 ether, 3000e18);
        oracle.setPrice(2000e18); // max debt drops to 2000 < 3000
        assertEq(vault.availableToBorrow(alice), 0);
    }

    function test_Mutation_WithdrawWithDebtWellWithinLtv() public {
        _open(alice, 2 ether, 1000e18); // needs only 0.667 ETH
        vm.prank(alice);
        vault.withdraw(0.1 ether);
        assertEq(vault.collateralOf(alice), 1.9 ether);
    }

    function test_Mutation_NotLiquidatableAtExactlyHealthFactorOne() public {
        _open(alice, 1 ether, 1300e18);
        oracle.setPrice(2000e18); // 2000 * 65% / 1300 = exactly 1.0
        assertEq(vault.healthFactor(alice), 1e18);
        _open(bob, 10 ether, 1000e18);
        vm.prank(bob);
        vm.expectRevert(CollateralVault.PositionHealthy.selector);
        vault.liquidate(alice, 100e18);
    }

    function test_Mutation_RepayCanLeaveExactlyMinDebt() public {
        _open(alice, 2 ether, 100e18);
        vm.prank(alice);
        vault.repay(90e18);
        assertEq(vault.debtOf(alice), vault.MIN_DEBT());
    }

    /// @dev Long idle period: the index more than doubles between two accruals.
    function test_Mutation_InterestWhenIndexMoreThanDoubles() public {
        vault.setStabilityFee(vault.MAX_STABILITY_FEE_BPS()); // 20%
        _open(alice, 100 ether, 1000e18);
        vm.warp(block.timestamp + 6 * 365 days); // 1 + 20% * 6 = 2.2x
        vault.accrue();
        assertEq(vault.rateIndex(), 2.2e27);
        assertEq(vusd.balanceOf(treasury), 1200e18);
        assertEq(vusd.totalSupply(), vault.totalDebt());
    }

    function test_Mutation_SetGuardianEmitsPreviousGuardian() public {
        address first = makeAddr("first");
        address second = makeAddr("second");
        vault.setGuardian(first);
        vm.expectEmit(address(vault));
        emit GuardianUpdated(first, second);
        vault.setGuardian(second);
    }

    function test_Mutation_AccrueTwiceInSameBlockEmitsNothing() public {
        _open(alice, 2 ether, 1000e18);
        vm.warp(block.timestamp + 1 days);
        vault.accrue();
        vm.recordLogs();
        vault.accrue();
        assertEq(vm.getRecordedLogs().length, 0);
    }

    function test_Mutation_AccrueWithoutDebtMintsNothing() public {
        vm.warp(block.timestamp + 365 days);
        vm.recordLogs();
        vault.accrue();
        assertEq(vm.getRecordedLogs().length, 1); // InterestAccrued only, no vUSD Transfer
        assertEq(vusd.totalSupply(), 0);
    }

    // ---------- reentrancy ----------

    function test_Reentrancy_WithdrawCannotReenterWithdraw() public {
        ReentrantAttacker attacker = new ReentrantAttacker(vault);
        attacker.deposit{value: 2 ether}();
        attacker.setReentryCall(abi.encodeCall(CollateralVault.withdraw, (1 ether)));

        attacker.withdraw(1 ether);

        assertEq(attacker.caughtError(), ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        assertEq(vault.collateralOf(address(attacker)), 1 ether);
        assertEq(address(vault).balance, 1 ether);
    }

    function test_Reentrancy_WithdrawCannotReenterBorrow() public {
        ReentrantAttacker attacker = new ReentrantAttacker(vault);
        attacker.deposit{value: 2 ether}();
        attacker.setReentryCall(abi.encodeCall(CollateralVault.borrow, (1000e18)));

        attacker.withdraw(1 ether);

        assertEq(attacker.caughtError(), ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        assertEq(vault.debtOf(address(attacker)), 0);
    }

    function test_Reentrancy_LiquidationPayoutCannotReenter() public {
        ReentrantAttacker attacker = new ReentrantAttacker(vault);
        attacker.deposit{value: 10 ether}();
        attacker.borrow(5000e18); // vUSD to liquidate with
        _open(alice, 2 ether, 3000e18);
        oracle.setPrice(2000e18);

        attacker.setReentryCall(abi.encodeCall(CollateralVault.liquidate, (alice, 100e18)));
        attacker.liquidate(alice, 1000e18);

        assertEq(attacker.caughtError(), ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        assertEq(vault.debtOf(alice), 2000e18); // only the outer liquidation applied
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

    function testFuzz_InterestKeepsSupplyBackedByDebt(uint256 elapsed, uint256 repayAmount) public {
        _open(alice, 10 ether, 5000e18);
        _open(bob, 10 ether, 3333e18);
        elapsed = bound(elapsed, 1, 10 * 365 days);
        vm.warp(block.timestamp + elapsed);
        vault.accrue();

        repayAmount = bound(repayAmount, 1, 5000e18 - vault.MIN_DEBT());
        vm.prank(alice);
        vault.repay(repayAmount);

        // Debts round up, so vUSD supply never exceeds what users owe (by at most a few wei).
        uint256 supply = vusd.totalSupply();
        uint256 debt = vault.totalDebt();
        assertLe(supply, debt);
        assertLe(debt - supply, 3);
        assertLe(vault.debtOf(alice) + vault.debtOf(bob) - debt, 1);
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
