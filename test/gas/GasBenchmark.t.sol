// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {CollateralVault} from "../../src/CollateralVault.sol";
import {VaultUSD} from "../../src/VaultUSD.sol";
import {ChainlinkOracle} from "../../src/oracles/ChainlinkOracle.sol";
import {MockAggregator} from "../mocks/MockAggregator.sol";

/// @notice Realistic user flows for gas measurement. Run with:
///   forge test --match-path test/gas/GasBenchmark.t.sol --gas-report --isolate
/// `--isolate` executes every top-level call as its own transaction, so the report
/// includes the 21,000 base cost, calldata and cold storage, as on-chain.
contract GasBenchmarkTest is Test {
    MockAggregator internal feed;
    MockAggregator internal sequencer;
    ChainlinkOracle internal oracle;
    CollateralVault internal vault;
    VaultUSD internal vusd;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal treasury = makeAddr("treasury");

    function setUp() public {
        vm.warp(1_000_000);
        feed = new MockAggregator(8);
        sequencer = new MockAggregator(0);
        feed.setRound(3000e8, block.timestamp, block.timestamp);
        sequencer.setRound(0, block.timestamp - 2 days, block.timestamp - 2 days);
        // Production-like oracle (sequencer check on, as on Arbitrum One).
        oracle = new ChainlinkOracle(address(feed), address(sequencer), 24 hours, 1 hours);
        vault = new CollateralVault(address(oracle), 100_000e18, 200, treasury);
        vusd = vault.stablecoin();
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
    }

    function _refreshPrice(int256 answer) internal {
        feed.setRound(answer, block.timestamp, block.timestamp);
    }

    /// @dev deposit -> borrow -> (1 day) borrow more -> repay part -> repay all -> withdraw all
    function test_Gas_UserLifecycle() public {
        vm.startSnapshotGas("deposit_first");
        vm.prank(alice);
        vault.deposit{value: 2 ether}(); // first deposit (zero -> non-zero storage)
        vm.stopSnapshotGas();
        vm.startSnapshotGas("deposit_again");
        vm.prank(alice);
        vault.deposit{value: 1 ether}(); // second deposit (non-zero -> non-zero)
        vm.stopSnapshotGas();

        vm.startSnapshotGas("borrow_first");
        vm.prank(alice);
        vault.borrow(1000e18); // first borrow: mints vUSD to a new holder
        vm.stopSnapshotGas();

        vm.warp(block.timestamp + 1 days);
        _refreshPrice(3000e8);
        vm.startSnapshotGas("borrow_with_accrual");
        vm.prank(alice);
        vault.borrow(500e18); // later borrow: accrues interest, mints to treasury
        vm.stopSnapshotGas();

        vm.startSnapshotGas("repay_partial");
        vm.prank(alice);
        vault.repay(400e18); // partial repay
        vm.stopSnapshotGas();

        uint256 interest = vusd.balanceOf(treasury); // computed before the prank
        vm.prank(treasury);
        vusd.transfer(alice, interest); // cover accrued interest
        // Debt rounds up and minted interest rounds down: top up the last wei.
        deal(address(vusd), alice, vault.debtOf(alice));
        vm.startSnapshotGas("repay_full");
        vm.prank(alice);
        vault.repay(type(uint256).max); // full repay
        vm.stopSnapshotGas();

        vm.startSnapshotGas("withdraw_no_debt");
        vm.prank(alice);
        vault.withdraw(3 ether); // withdraw without debt (no oracle call)
        vm.stopSnapshotGas();
    }

    function test_Gas_WithdrawWithDebt() public {
        vm.prank(alice);
        vault.deposit{value: 3 ether}();
        vm.prank(alice);
        vault.borrow(1000e18);
        vm.startSnapshotGas("withdraw_with_debt");
        vm.prank(alice);
        vault.withdraw(1 ether); // needs the oracle + LTV check
        vm.stopSnapshotGas();
    }

    function test_Gas_Liquidation() public {
        vm.prank(alice);
        vault.deposit{value: 2 ether}();
        vm.prank(alice);
        vault.borrow(3000e18);
        vm.prank(bob);
        vault.deposit{value: 10 ether}();
        vm.prank(bob);
        vault.borrow(5000e18);

        _refreshPrice(2000e8); // alice HF < 1
        vm.startSnapshotGas("liquidate");
        vm.prank(bob);
        vault.liquidate(alice, 1500e18);
        vm.stopSnapshotGas();
    }

    function test_Gas_ViewsAndAccrue() public {
        vm.prank(alice);
        vault.deposit{value: 2 ether}();
        vm.prank(alice);
        vault.borrow(1000e18);
        vm.warp(block.timestamp + 1 days);
        _refreshPrice(3000e8);

        vault.healthFactor(alice);
        vault.debtOf(alice);
        vault.getEthPrice();
        vm.startSnapshotGas("accrue_after_1_day");
        vault.accrue();
        vm.stopSnapshotGas();
    }
}
