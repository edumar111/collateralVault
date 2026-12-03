// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import "./IPriceOracle.sol";

/// @title PriceOracle
/// @notice Simplified price oracle, inspired by Chainlink.
/// Stores the price of 1 ETH in USD and exposes it to other contracts
/// (for example, CollateralVault).
/// @dev For simplicity the price is stored in whole dollars (3000 = 3000 USD).
/// Real Chainlink feeds use 8 decimals and aggregate many data sources.
contract PriceOracle is IPriceOracle {
    address public owner;        // account allowed to update the price
    uint256 public ethUsdPrice;  // price of 1 ETH in USD
    uint256 public updatedAt;    // timestamp of the last update

    event PriceUpdated(uint256 newPrice, uint256 timestamp);

    error NotOwner();
    error InvalidPrice();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    /// @param initialPrice Initial price of 1 ETH in USD (e.g. 3000)
    constructor(uint256 initialPrice) {
        owner = msg.sender;
        _setPrice(initialPrice);
    }

    /// @notice Updates the price. Only the owner can call it.
    function setPrice(uint256 newPrice) external onlyOwner {
        _setPrice(newPrice);
    }

    /// @inheritdoc IPriceOracle
    function getLatestPrice() external view returns (uint256 price, uint256 timestamp) {
        return (ethUsdPrice, updatedAt);
    }

    function _setPrice(uint256 newPrice) private {
        if (newPrice == 0) revert InvalidPrice();
        ethUsdPrice = newPrice;
        updatedAt = block.timestamp;
        emit PriceUpdated(newPrice, block.timestamp);
    }
}
