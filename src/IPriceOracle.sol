// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title IPriceOracle
/// @notice Interface for a price oracle.
/// @dev An interface only declares the functions other contracts can call.
/// Any contract that implements it can be used by CollateralVault,
/// so we could swap our simple oracle for a real one (e.g. Chainlink) later.
interface IPriceOracle {
    /// @notice Returns the latest ETH/USD price.
    /// @return price Price of 1 ETH in USD
    /// @return timestamp When the price was last updated
    function getLatestPrice() external view returns (uint256 price, uint256 timestamp);
}
