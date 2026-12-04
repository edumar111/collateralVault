// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {CollateralVault} from "../../src/CollateralVault.sol";
import {VaultUSD} from "../../src/VaultUSD.sol";
import {MockPriceOracle} from "../mocks/MockPriceOracle.sol";

/// @notice Drives the vault with random but mostly valid actions from a fixed set of actors.
/// Inputs are bounded so most calls succeed; ghost variables record what the invariants need.
contract Handler is Test {
    CollateralVault public immutable vault;
    VaultUSD public immutable vusd;
    MockPriceOracle public immutable oracle;

    address[] public actors;

    // Ghost state
    uint256 public ghostRoundingOps; // operations that can each add 1 wei of rounding gap
    uint256 public ghostForgiven; // debt forgiven by ROUNDING_TOLERANCE when closing positions
    uint256 public ghostEthToTreasury; // collateral paid to the treasury for covering shortfalls
    bool public ghostTreasuryUnderpaid; // a shortfall was covered for less ETH than its value
    uint256 public ghostLastRateIndex;
    bool public ghostRateIndexDecreased;
    bool public ghostUserLeftUnhealthy; // a borrow/withdraw left its own caller with HF < 1

    mapping(bytes32 => uint256) internal callCount;

    function calls(bytes32 key) external view returns (uint256) {
        return callCount[key];
    }

    constructor(CollateralVault vault_, MockPriceOracle oracle_) {
        vault = vault_;
        vusd = vault_.stablecoin();
        oracle = oracle_;
        ghostLastRateIndex = vault_.rateIndex();
        for (uint256 i = 0; i < 4; i++) {
            actors.push(makeAddr(string.concat("actor", vm.toString(i))));
        }
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    // ---------------------------------------------------------------------
    // Actions
    // ---------------------------------------------------------------------

    function deposit(uint256 actorSeed, uint256 amount) external {
        address actor = _actor(actorSeed);
        amount = bound(amount, 1, 100 ether);
        vm.deal(actor, actor.balance + amount);

        vm.prank(actor);
        vault.deposit{value: amount}();
        callCount[keccak256("deposit")]++;
    }

    function withdraw(uint256 actorSeed, uint256 amount) external {
        address actor = _actor(actorSeed);
        uint256 collateral = vault.collateralOf(actor);
        if (collateral == 0) return;
        amount = bound(amount, 1, collateral);

        vm.prank(actor);
        try vault.withdraw(amount) {
            callCount[keccak256("withdraw")]++;
            _checkCallerHealthy(actor);
        } catch {
            callCount[keccak256("withdraw:rejected")]++;
        }
    }

    function borrow(uint256 actorSeed, uint256 amount) external {
        address actor = _actor(actorSeed);
        _accrueAndTrack();

        uint256 debt = vault.debtOf(actor);
        uint256 maxDebt = vault.maxBorrowUsd(actor);
        uint256 totalDebt = vault.totalDebt();
        uint256 ceiling = vault.debtCeiling();

        // Leave a few wei of room: the normalized amount and the debt both round up.
        if (maxDebt <= debt + 3 || ceiling <= totalDebt + 3) return;
        uint256 room = _min(maxDebt - debt, ceiling - totalDebt) - 3;
        uint256 minAmount = debt >= vault.MIN_DEBT() ? 1 : vault.MIN_DEBT() - debt;
        if (room < minAmount) return;
        // Borrow the max half the time, so price drops make positions liquidatable often.
        amount = amount % 2 == 0 ? room : bound(amount, minAmount, room);

        vm.prank(actor);
        vault.borrow(amount);
        ghostRoundingOps++;
        callCount[keccak256("borrow")]++;
        _checkCallerHealthy(actor);
    }

    function repay(uint256 actorSeed, uint256 amount) external {
        address actor = _actor(actorSeed);
        _accrueAndTrack();

        uint256 debt = vault.debtOf(actor);
        uint256 balance = vusd.balanceOf(actor);
        if (debt == 0) return;

        uint256 minDebt = vault.MIN_DEBT();
        bool full = amount % 3 == 0 && _canCloseFully(actor, debt, balance);
        if (!full && balance == 0) return;
        if (full) {
            amount = type(uint256).max; // repay everything a third of the time it is possible
        } else {
            if (debt <= minDebt) return; // only a full repay is allowed
            uint256 maxPartial = _min(balance, debt - minDebt);
            amount = bound(amount, 1, maxPartial);
        }

        address treasury = vault.treasury();
        uint256 treasuryVusd = vusd.balanceOf(treasury);
        uint256 treasuryEth = vault.collateralOf(treasury);
        vm.prank(actor);
        vault.repay(amount);

        // Paid by the actor plus covered by the treasury (accrue ran above, so no mint inside).
        uint256 fromTreasury = treasuryVusd - vusd.balanceOf(treasury);
        uint256 ethPaid = vault.collateralOf(treasury) - treasuryEth;
        ghostEthToTreasury += ethPaid;
        if (ethPaid * oracle.price() / 1e18 + 1 < fromTreasury) ghostTreasuryUnderpaid = true;
        _trackForgiven(debt, balance - vusd.balanceOf(actor) + fromTreasury, vault.debtOf(actor));
        ghostRoundingOps++;
        callCount[keccak256(full ? bytes("repay:full") : bytes("repay"))]++;
    }

    function liquidate(uint256 userSeed, uint256 liquidatorSeed, uint256 amount) external {
        address user = _actor(userSeed);
        address liquidator = _actor(liquidatorSeed);
        if (user == liquidator) return;
        _accrueAndTrack();

        uint256 debt = vault.debtOf(user);
        if (debt == 0 || vault.healthFactor(user) >= 1e18) return;

        uint256 minDebt = vault.MIN_DEBT();
        uint256 maxCover = debt < 2 * minDebt ? debt : debt * vault.CLOSE_FACTOR_BPS() / 10_000;
        uint256 balance = vusd.balanceOf(liquidator);
        uint256 cap = _min(maxCover, balance);
        if (cap == 0) return;
        amount = bound(amount, 1, cap);

        // Never leave dust: close fully if possible, otherwise leave exactly MIN_DEBT.
        uint256 remaining = debt - amount;
        if (remaining != 0 && remaining < minDebt) {
            if (cap >= debt) amount = debt;
            else if (debt > minDebt) amount = debt - minDebt;
            else return;
        }

        uint256 liquidatorBalance = vusd.balanceOf(liquidator);
        vm.prank(liquidator);
        vault.liquidate(user, amount);
        _trackForgiven(debt, liquidatorBalance - vusd.balanceOf(liquidator), vault.debtOf(user));
        ghostRoundingOps++;
        callCount[keccak256("liquidate")]++;
    }

    /// @dev Moves the ETH price by up to ±30% per step, within $200–$20,000.
    function changePrice(uint256 seed) external {
        uint256 price = oracle.price();
        uint256 bps = bound(seed, 7_000, 13_000);
        uint256 newPrice = price * bps / 10_000;
        newPrice = _min(_max(newPrice, 200e18), 20_000e18);
        oracle.setPrice(newPrice);
        callCount[keccak256("changePrice")]++;
    }

    function skipTime(uint256 seconds_) external {
        vm.warp(block.timestamp + bound(seconds_, 1, 30 days));
        oracle.setPrice(oracle.price()); // keep the mock's timestamp current
        callCount[keccak256("skipTime")]++;
    }

    /// @dev Moves the treasury's interest to an actor, so full repayments (and the rounding
    /// tolerance) are reachable: otherwise borrowers never hold enough vUSD to cover interest.
    function fundFromTreasury(uint256 actorSeed) external {
        address treasury = vault.treasury();
        uint256 amount = vusd.balanceOf(treasury);
        if (amount == 0) return;
        vm.prank(treasury);
        vusd.transfer(_actor(actorSeed), amount);
        callCount[keccak256("fundFromTreasury")]++;
    }

    function accrue() external {
        _accrueAndTrack();
        callCount[keccak256("accrue")]++;
    }

    // ---------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------

    function _accrueAndTrack() internal {
        vault.accrue();
        ghostRoundingOps++;
        uint256 index = vault.rateIndex();
        if (index < ghostLastRateIndex) ghostRateIndexDecreased = true;
        ghostLastRateIndex = index;
    }

    /// @dev Mirrors repay(type(uint256).max): own vUSD first, then the treasury's vUSD paid
    /// for with collateral at the oracle price, with up to ROUNDING_TOLERANCE forgiven.
    function _canCloseFully(address actor, uint256 debt, uint256 balance) internal view returns (bool) {
        uint256 tolerance = vault.ROUNDING_TOLERANCE();
        if (balance + tolerance >= debt) return true;
        uint256 shortfall = debt - balance;
        uint256 available = vusd.balanceOf(vault.treasury());
        uint256 covered = shortfall < available ? shortfall : available;
        if (shortfall - covered > tolerance) return false;
        uint256 price = oracle.price();
        uint256 ethCost = (covered * 1e18 + price - 1) / price;
        return ethCost <= vault.collateralOf(actor);
    }

    /// @dev Debt that disappeared beyond what was paid is forgiven dust.
    function _trackForgiven(uint256 debtBefore, uint256 paid, uint256 debtAfter) internal {
        if (debtBefore > paid + debtAfter) ghostForgiven += debtBefore - paid - debtAfter;
    }

    function _checkCallerHealthy(address actor) internal {
        if (vault.debtOf(actor) == 0) return;
        if (vault.healthFactor(actor) < 1e18) ghostUserLeftUnhealthy = true;
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[bound(seed, 0, actors.length - 1)];
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }

    function _max(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a : b;
    }
}
