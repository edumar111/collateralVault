// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IPriceOracle} from "../../src/IPriceOracle.sol";

/// @notice Test-only oracle: anyone can set the price or make it revert (simulating an outage).
contract MockPriceOracle is IPriceOracle {
    uint256 public price;
    uint256 public updatedAt;
    bool public down;

    error OracleDown();

    constructor(uint256 initialPrice) {
        setPrice(initialPrice);
    }

    /// @notice Sets the price (WAD) and marks it as updated now.
    function setPrice(uint256 newPrice) public {
        price = newPrice;
        updatedAt = block.timestamp;
    }

    function setDown(bool down_) external {
        down = down_;
    }

    function getLatestPrice() external view returns (uint256, uint256) {
        if (down) revert OracleDown();
        return (price, updatedAt);
    }
}
