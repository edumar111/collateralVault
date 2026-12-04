// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {AggregatorV3Interface} from "../../src/interfaces/AggregatorV3Interface.sol";
import {ChainlinkOracle} from "../../src/oracles/ChainlinkOracle.sol";
import {CollateralVault} from "../../src/CollateralVault.sol";
import {VaultUSD} from "../../src/VaultUSD.sol";

/// @notice Runs against real Chainlink feeds on an Arbitrum One fork.
/// Skipped unless ARBITRUM_RPC_URL is set (e.g. in .env).
contract ArbitrumForkTest is Test {
    // Chainlink on Arbitrum One (verified on-chain: "ETH / USD", 8 decimals).
    address internal constant ETH_USD_FEED = 0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612;
    address internal constant SEQUENCER_UPTIME_FEED = 0xFdB631F5EE196F0ed6FAa767959853A9F217697D;

    // ETH/USD heartbeat on Arbitrum One is 1755s (Chainlink reference data), plus 5 min margin.
    uint256 internal constant MAX_PRICE_AGE = 1755 + 5 minutes;
    uint256 internal constant GRACE_PERIOD = 1 hours;

    ChainlinkOracle internal oracle;
    CollateralVault internal vault;
    address internal alice = makeAddr("alice");

    function setUp() public {
        string memory rpc = vm.envOr("ARBITRUM_RPC_URL", string(""));
        if (bytes(rpc).length == 0) vm.skip(true);
        vm.createSelectFork(rpc);

        oracle = new ChainlinkOracle(ETH_USD_FEED, SEQUENCER_UPTIME_FEED, MAX_PRICE_AGE, GRACE_PERIOD);
        vault = new CollateralVault(address(oracle), 100_000e18, 200, makeAddr("treasury"));
        vm.deal(alice, 10 ether);
    }

    function test_Fork_FeedMetadata() public view {
        assertEq(AggregatorV3Interface(ETH_USD_FEED).decimals(), 8);
        assertEq(AggregatorV3Interface(ETH_USD_FEED).description(), "ETH / USD");
    }

    function test_Fork_RealPriceIsSaneAndScaled() public view {
        (, int256 answer,,,) = AggregatorV3Interface(ETH_USD_FEED).latestRoundData();
        (uint256 price,) = oracle.getLatestPrice();

        assertEq(price, uint256(answer) * 1e10);
        assertGt(price, 100e18);
        assertLt(price, 100_000e18);
    }

    function test_Fork_BorrowAtRealPrice() public {
        uint256 price = vault.getEthPrice();

        vm.startPrank(alice);
        vault.deposit{value: 1 ether}();
        uint256 maxDebt = vault.maxBorrowUsd(alice);
        vault.borrow(maxDebt);
        vm.stopPrank();

        assertEq(maxDebt, price / 2); // 1 ETH at 50% LTV
        VaultUSD vusd = vault.stablecoin();
        assertEq(vusd.balanceOf(alice), maxDebt);
        assertGe(vault.healthFactor(alice), 1e18);
    }

    function test_Fork_RevertsWhenSequencerDown() public {
        vm.mockCall(
            SEQUENCER_UPTIME_FEED,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(1), int256(1), block.timestamp - 5 minutes, block.timestamp - 5 minutes, uint80(1))
        );
        vm.expectRevert(ChainlinkOracle.SequencerDown.selector);
        vault.getEthPrice();
    }

    function test_Fork_RevertsDuringGracePeriodAfterRestart() public {
        vm.mockCall(
            SEQUENCER_UPTIME_FEED,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(1), int256(0), block.timestamp - 10 minutes, block.timestamp - 10 minutes, uint80(1))
        );
        vm.expectRevert(ChainlinkOracle.GracePeriodNotOver.selector);
        vault.getEthPrice();
    }

    function test_Fork_RevertsWhenRealPriceGoesStale() public {
        (,,, uint256 updatedAt,) = AggregatorV3Interface(ETH_USD_FEED).latestRoundData();
        vm.warp(updatedAt + MAX_PRICE_AGE + 1);
        vm.expectRevert(ChainlinkOracle.StalePrice.selector);
        vault.getEthPrice();
    }

    function test_Fork_RepayWorksWhileSequencerDown() public {
        vm.startPrank(alice);
        vault.deposit{value: 1 ether}();
        vault.borrow(100e18);
        vm.stopPrank();

        vm.mockCall(
            SEQUENCER_UPTIME_FEED,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(1), int256(1), block.timestamp, block.timestamp, uint80(1))
        );
        vm.prank(alice);
        vault.repay(type(uint256).max);
        assertEq(vault.debtOf(alice), 0);
    }
}
