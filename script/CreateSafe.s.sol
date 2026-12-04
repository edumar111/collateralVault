// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {ISafe, ISafeProxyFactory} from "./safe/ISafe.sol";
import {SafeAddresses} from "./safe/SafeAddresses.sol";

/// @notice Creates a Safe multisig with the official Safe v1.4.1 contracts. Needed on
/// networks the Safe web app does not support, such as Arbitrum Sepolia.
///
/// Environment:
///   SAFE_OWNERS     - comma-separated signer addresses (required)
///   SAFE_THRESHOLD  - signatures required (default 1)
///   SAFE_SALT_NONCE - changes the resulting address (default 0)
///
/// Usage (any funded account can pay for the creation):
///   SAFE_OWNERS=0xYourMetaMask forge script script/CreateSafe.s.sol --rpc-url arbitrum_sepolia \
///     --account deployer --sender <deployer> --broadcast
contract CreateSafe is Script {
    function run() external returns (ISafe) {
        address[] memory owners = vm.envAddress("SAFE_OWNERS", ",");
        uint256 threshold = vm.envOr("SAFE_THRESHOLD", uint256(1));
        uint256 saltNonce = vm.envOr("SAFE_SALT_NONCE", uint256(0));
        return create(msg.sender, owners, threshold, saltNonce);
    }

    /// @notice Public so tests can call it directly.
    function create(address payer, address[] memory owners, uint256 threshold, uint256 saltNonce)
        public
        returns (ISafe safe)
    {
        require(owners.length > 0, "CreateSafe: no owners");
        require(threshold > 0 && threshold <= owners.length, "CreateSafe: bad threshold");
        require(SafeAddresses.PROXY_FACTORY.code.length > 0, "CreateSafe: Safe not deployed on this chain");

        bytes memory initializer = abi.encodeCall(
            ISafe.setup,
            (owners, threshold, address(0), "", SafeAddresses.FALLBACK_HANDLER, address(0), 0, payable(address(0)))
        );

        vm.startBroadcast(payer);
        safe = ISafe(
            ISafeProxyFactory(SafeAddresses.PROXY_FACTORY)
                .createProxyWithNonce(SafeAddresses.SAFE_L2_SINGLETON, initializer, saltNonce)
        );
        vm.stopBroadcast();

        require(safe.getThreshold() == threshold, "CreateSafe: threshold mismatch");
        for (uint256 i = 0; i < owners.length; i++) {
            require(safe.isOwner(owners[i]), "CreateSafe: owner missing");
        }

        console.log("Safe:      ", address(safe));
        console.log("Version:   ", safe.VERSION());
        console.log("Threshold: ", threshold, "of", owners.length);
        for (uint256 i = 0; i < owners.length; i++) {
            console.log("Owner:     ", owners[i]);
        }
    }
}
