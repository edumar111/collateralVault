// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {ChainlinkOracle} from "../src/oracles/ChainlinkOracle.sol";
import {MockAggregator} from "./mocks/MockAggregator.sol";

contract ChainlinkOracleTest is Test {
    uint256 internal constant MAX_AGE = 24 hours;
    uint256 internal constant GRACE = 1 hours;

    MockAggregator internal feed;
    MockAggregator internal sequencer;
    ChainlinkOracle internal oracle;

    function setUp() public {
        vm.warp(1_000_000); // realistic timestamp so subtractions below don't underflow
        feed = new MockAggregator(8);
        sequencer = new MockAggregator(0);
        feed.setRound(3000e8, block.timestamp, block.timestamp);
        sequencer.setRound(0, block.timestamp - 2 days, block.timestamp - 2 days); // up for 2 days
        oracle = new ChainlinkOracle(address(feed), address(sequencer), MAX_AGE, GRACE);
    }

    // ---------- constructor ----------

    function test_Constructor_SetsConfig() public view {
        assertEq(address(oracle.priceFeed()), address(feed));
        assertEq(address(oracle.sequencerUptimeFeed()), address(sequencer));
        assertEq(oracle.maxPriceAge(), MAX_AGE);
        assertEq(oracle.gracePeriod(), GRACE);
    }

    function test_Constructor_RevertsOnZeroFeed() public {
        vm.expectRevert(ChainlinkOracle.InvalidAddress.selector);
        new ChainlinkOracle(address(0), address(sequencer), MAX_AGE, GRACE);
    }

    function test_Constructor_RevertsOnZeroMaxAge() public {
        vm.expectRevert(ChainlinkOracle.InvalidConfig.selector);
        new ChainlinkOracle(address(feed), address(sequencer), 0, GRACE);
    }

    function test_Constructor_RevertsOnMoreThan18Decimals() public {
        MockAggregator weird = new MockAggregator(19);
        vm.expectRevert(ChainlinkOracle.InvalidConfig.selector);
        new ChainlinkOracle(address(weird), address(sequencer), MAX_AGE, GRACE);
    }

    // ---------- price ----------

    function test_GetLatestPrice_ScalesTo18Decimals() public view {
        (uint256 price, uint256 timestamp) = oracle.getLatestPrice();
        assertEq(price, 3000e18);
        assertEq(timestamp, block.timestamp);
    }

    function test_GetLatestPrice_Handles18DecimalFeed() public {
        MockAggregator feed18 = new MockAggregator(18);
        feed18.setRound(3000e18, block.timestamp, block.timestamp);
        ChainlinkOracle o = new ChainlinkOracle(address(feed18), address(0), MAX_AGE, GRACE);
        (uint256 price,) = o.getLatestPrice();
        assertEq(price, 3000e18);
    }

    function test_GetLatestPrice_RevertsOnZeroOrNegative() public {
        feed.setRound(0, block.timestamp, block.timestamp);
        vm.expectRevert(ChainlinkOracle.InvalidPrice.selector);
        oracle.getLatestPrice();

        feed.setRound(-1, block.timestamp, block.timestamp);
        vm.expectRevert(ChainlinkOracle.InvalidPrice.selector);
        oracle.getLatestPrice();
    }

    function test_GetLatestPrice_AcceptsPriceExactlyMaxAge() public {
        vm.warp(block.timestamp + MAX_AGE);
        (uint256 price,) = oracle.getLatestPrice();
        assertEq(price, 3000e18);
    }

    function test_GetLatestPrice_RevertsWhenStale() public {
        vm.warp(block.timestamp + MAX_AGE + 1);
        vm.expectRevert(ChainlinkOracle.StalePrice.selector);
        oracle.getLatestPrice();
    }

    function test_GetLatestPrice_RevertsOnZeroOrFutureTimestamp() public {
        feed.setRound(3000e8, 0, 0);
        vm.expectRevert(ChainlinkOracle.StalePrice.selector);
        oracle.getLatestPrice();

        feed.setRound(3000e8, block.timestamp + 1, block.timestamp + 1);
        vm.expectRevert(ChainlinkOracle.StalePrice.selector);
        oracle.getLatestPrice();
    }

    // ---------- sequencer ----------

    function test_Sequencer_RevertsWhenDown() public {
        sequencer.setRound(1, block.timestamp - 10 minutes, block.timestamp - 10 minutes);
        vm.expectRevert(ChainlinkOracle.SequencerDown.selector);
        oracle.getLatestPrice();
    }

    function test_Sequencer_RevertsDuringGracePeriod() public {
        sequencer.setRound(0, block.timestamp - 30 minutes, block.timestamp - 30 minutes); // just came back
        vm.expectRevert(ChainlinkOracle.GracePeriodNotOver.selector);
        oracle.getLatestPrice();
    }

    function test_Sequencer_RevertsAtExactGracePeriodEnd() public {
        sequencer.setRound(0, block.timestamp - GRACE, block.timestamp - GRACE);
        vm.expectRevert(ChainlinkOracle.GracePeriodNotOver.selector);
        oracle.getLatestPrice();
    }

    function test_Sequencer_AcceptsAfterGracePeriod() public {
        sequencer.setRound(0, block.timestamp - GRACE - 1, block.timestamp - GRACE - 1);
        (uint256 price,) = oracle.getLatestPrice();
        assertEq(price, 3000e18);
    }

    function test_Sequencer_RevertsWhenUninitialized() public {
        sequencer.setRound(0, 0, 0);
        vm.expectRevert(ChainlinkOracle.SequencerStatusUnknown.selector);
        oracle.getLatestPrice();
    }

    function test_Sequencer_SkippedWhenNotConfigured() public {
        ChainlinkOracle o = new ChainlinkOracle(address(feed), address(0), MAX_AGE, GRACE);
        sequencer.setRound(1, block.timestamp, block.timestamp); // ignored
        (uint256 price,) = o.getLatestPrice();
        assertEq(price, 3000e18);
    }

    // ---------- gaps found by mutation testing ----------

    /// @dev A price updated long before now (updatedAt far below now / 2).
    function test_Mutation_RejectsVeryOldPrice() public {
        feed.setRound(3000e8, 1, 1);
        vm.expectRevert(ChainlinkOracle.StalePrice.selector);
        oracle.getLatestPrice();
    }

    /// @dev Sequencer up since long ago (startedAt far below now / 2) must be accepted.
    function test_Mutation_AcceptsSequencerUpSinceLongAgo() public {
        sequencer.setRound(0, 1, 1);
        (uint256 price,) = oracle.getLatestPrice();
        assertEq(price, 3000e18);
    }

    /// @dev Any status other than 0 (up) is rejected, including invalid negative values.
    function test_Mutation_RejectsNegativeSequencerStatus() public {
        sequencer.setRound(-1, block.timestamp - 2 days, block.timestamp - 2 days);
        vm.expectRevert(ChainlinkOracle.SequencerDown.selector);
        oracle.getLatestPrice();
    }

    function testFuzz_ScalesAnyPositiveAnswer(int256 answer) public {
        answer = bound(answer, 1, int256(uint256(type(uint128).max)));
        feed.setRound(answer, block.timestamp, block.timestamp);
        (uint256 price,) = oracle.getLatestPrice();
        assertEq(price, uint256(answer) * 1e10);
    }
}
