// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {ISafe} from "./safe/ISafe.sol";

/// @notice Executes a call from a Safe whose threshold is 1, sent by one of its owners.
/// Safe accepts the sender's own approval as the signature (v = 1), so no off-chain
/// signing is needed. Multi-signer Safes would collect EIP-712 signatures instead.
///
/// Usage (sent by the Safe owner, e.g. a keystore imported from MetaMask):
///   forge script script/SafeExec.s.sol --sig "acceptOwnership(address,address)" <safe> <vault> \
///     --rpc-url arbitrum_sepolia --account safe-owner --sender <owner> --broadcast
///   forge script script/SafeExec.s.sol --sig "exec(address,address,bytes)" <safe> <to> <calldata> ...
contract SafeExec is Script {
    /// @notice Makes the Safe accept a pending Ownable2Step transfer.
    function acceptOwnership(address safe, address target) external {
        execAs(msg.sender, ISafe(safe), target, abi.encodeWithSignature("acceptOwnership()"));
    }

    /// @notice Makes the Safe call `to` with `data` (no ETH value).
    function exec(address safe, address to, bytes calldata data) external {
        execAs(msg.sender, ISafe(safe), to, data);
    }

    /// @notice Public so tests can call it directly.
    function execAs(address owner, ISafe safe, address to, bytes memory data) public {
        require(safe.isOwner(owner), "SafeExec: sender is not a Safe owner");
        require(safe.getThreshold() == 1, "SafeExec: threshold > 1 needs collected signatures");

        // Pre-validated signature: r = owner, s = 0, v = 1 ("approved by msg.sender").
        bytes memory signature = abi.encodePacked(bytes32(uint256(uint160(owner))), bytes32(0), uint8(1));
        uint256 nonceBefore = safe.nonce();

        vm.startBroadcast(owner);
        bool ok = safe.execTransaction(to, 0, data, 0, 0, 0, 0, address(0), payable(address(0)), signature);
        vm.stopBroadcast();

        require(ok, "SafeExec: inner call failed");
        console.log("Safe:        ", address(safe));
        console.log("Called:      ", to);
        console.log("Safe nonce:  ", nonceBefore, "->", safe.nonce());
    }
}
