// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import "./IPriceOracle.sol";

/// @title CollateralVault
/// @notice Simplified collateral vault, inspired by lending protocols
/// such as Aave or Compound.
/// Users deposit ETH and this contract CALLS the price oracle to find out
/// how much that ETH is worth in USD and how much they could borrow.
contract CollateralVault {
    IPriceOracle public immutable oracle;  // address of the contract we call

    uint256 public constant LTV_PERCENT = 50;        // users can borrow up to 50% of their collateral
    uint256 public constant MAX_PRICE_AGE = 1 hours; // older prices are not trusted

    mapping(address => uint256) public collateralOf; // ETH deposited by each user (in wei)

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);

    error ZeroAmount();
    error InsufficientCollateral();
    error StalePrice();
    error TransferFailed();

    /// @param oracleAddress Address of an already deployed PriceOracle
    constructor(address oracleAddress) {
        oracle = IPriceOracle(oracleAddress);
    }

    /// @notice Deposits ETH as collateral (send ETH using the VALUE field in Remix).
    function deposit() external payable {
        if (msg.value == 0) revert ZeroAmount();
        collateralOf[msg.sender] += msg.value;
        emit Deposited(msg.sender, msg.value);
    }

    /// @notice Withdraws deposited ETH.
    function withdraw(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        if (collateralOf[msg.sender] < amount) revert InsufficientCollateral();

        // Checks-effects-interactions pattern: update the balance first,
        // then send the ETH (protects against reentrancy).
        collateralOf[msg.sender] -= amount;

        (bool ok, ) = msg.sender.call{value: amount}("");
        if (!ok) revert TransferFailed();

        emit Withdrawn(msg.sender, amount);
    }

    /// @notice THIS is where the contract-to-contract call happens.
    /// CollateralVault calls PriceOracle.getLatestPrice().
    function getEthPrice() public view returns (uint256) {
        (uint256 price, uint256 timestamp) = oracle.getLatestPrice();
        if (block.timestamp - timestamp > MAX_PRICE_AGE) revert StalePrice();
        return price;
    }

    /// @notice USD value of a user's collateral.
    function collateralValueUsd(address user) public view returns (uint256) {
        return (collateralOf[user] * getEthPrice()) / 1 ether;
    }

    /// @notice Maximum amount in USD the user could borrow.
    function maxBorrowUsd(address user) external view returns (uint256) {
        return (collateralValueUsd(user) * LTV_PERCENT) / 100;
    }
}
