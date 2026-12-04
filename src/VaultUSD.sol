// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title VaultUSD (vUSD)
/// @notice Stablecoin minted against ETH collateral in CollateralVault.
/// @dev Deployed by the vault in its constructor. Only that vault can mint and
/// burn, and there is no owner, so no one else can change the supply.
contract VaultUSD is ERC20 {
    /// @notice The only address allowed to mint and burn.
    address public immutable vault;

    error OnlyVault();

    modifier onlyVault() {
        if (msg.sender != vault) revert OnlyVault();
        _;
    }

    constructor() ERC20("Vault USD", "vUSD") {
        vault = msg.sender;
    }

    /// @notice Mints vUSD when a user borrows.
    function mint(address to, uint256 amount) external onlyVault {
        _mint(to, amount);
    }

    /// @notice Burns vUSD when debt is repaid or liquidated.
    /// @dev No allowance is needed: the vault only burns tokens of the caller
    /// that is repaying or liquidating.
    function burn(address from, uint256 amount) external onlyVault {
        _burn(from, amount);
    }
}
