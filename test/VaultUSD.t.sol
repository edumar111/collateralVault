// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {VaultUSD} from "../src/VaultUSD.sol";

contract VaultUSDTest is Test {
    VaultUSD internal token;
    address internal alice = makeAddr("alice");

    function setUp() public {
        token = new VaultUSD(); // this test contract acts as the vault
    }

    function test_Metadata() public view {
        assertEq(token.name(), "Vault USD");
        assertEq(token.symbol(), "vUSD");
        assertEq(token.decimals(), 18);
        assertEq(token.vault(), address(this));
    }

    function test_VaultCanMintAndBurn() public {
        token.mint(alice, 100e18);
        assertEq(token.balanceOf(alice), 100e18);

        token.burn(alice, 40e18);
        assertEq(token.balanceOf(alice), 60e18);
        assertEq(token.totalSupply(), 60e18);
    }

    function test_Mint_RevertsForNonVault() public {
        vm.prank(alice);
        vm.expectRevert(VaultUSD.OnlyVault.selector);
        token.mint(alice, 1e18);
    }

    function test_Burn_RevertsForNonVault() public {
        token.mint(alice, 1e18);
        vm.prank(alice);
        vm.expectRevert(VaultUSD.OnlyVault.selector);
        token.burn(alice, 1e18);
    }
}
