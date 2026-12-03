// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {PriceOracle} from "../src/PriceOracle.sol";

contract PriceOracleTest is Test {
    PriceOracle internal oracle;
    address internal alice = makeAddr("alice");

    event PriceUpdated(uint256 newPrice, uint256 timestamp);

    function setUp() public {
        oracle = new PriceOracle(3000);
    }

    function test_Constructor_SetsOwnerPriceAndTimestamp() public view {
        assertEq(oracle.owner(), address(this));
        assertEq(oracle.ethUsdPrice(), 3000);
        assertEq(oracle.updatedAt(), block.timestamp);
    }

    function test_Constructor_RevertsOnZeroPrice() public {
        vm.expectRevert(PriceOracle.InvalidPrice.selector);
        new PriceOracle(0);
    }

    function test_SetPrice_UpdatesPriceAndTimestamp() public {
        vm.warp(block.timestamp + 10 minutes);

        vm.expectEmit(address(oracle));
        emit PriceUpdated(3500, block.timestamp);
        oracle.setPrice(3500);

        (uint256 price, uint256 timestamp) = oracle.getLatestPrice();
        assertEq(price, 3500);
        assertEq(timestamp, block.timestamp);
    }

    function test_SetPrice_RevertsForNonOwner() public {
        vm.prank(alice);
        vm.expectRevert(PriceOracle.NotOwner.selector);
        oracle.setPrice(3500);
    }

    function test_SetPrice_RevertsOnZeroPrice() public {
        vm.expectRevert(PriceOracle.InvalidPrice.selector);
        oracle.setPrice(0);
    }

    function testFuzz_SetPrice(uint256 newPrice) public {
        vm.assume(newPrice != 0);
        oracle.setPrice(newPrice);
        assertEq(oracle.ethUsdPrice(), newPrice);
    }
}
