// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title IPriceOracle
/// @notice Interface for an ETH/USD price oracle.
/// @dev CollateralVault depends only on this interface, so the oracle can be
/// swapped (for example, a mock in tests and a Chainlink adapter in production).
interface IPriceOracle {
    /// @notice Returns the latest ETH/USD price.
    /// @return price Price of 1 ETH in USD with 18 decimals (3000 USD = 3000e18)
    /// @return timestamp When the price was last updated
    function getLatestPrice() external view returns (uint256 price, uint256 timestamp);
}
