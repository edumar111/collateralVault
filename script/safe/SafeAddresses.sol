// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Official Safe v1.4.1 deployments (same address on every supported chain),
/// verified on-chain on Arbitrum Sepolia.
library SafeAddresses {
    address internal constant PROXY_FACTORY = 0x4e1DCf7AD4e460CfD30791CCC4F9c8a4f820ec67;
    address internal constant SAFE_L2_SINGLETON = 0x29fcB43b46531BcA003ddC8FCB67FFE91900C762;
    address internal constant FALLBACK_HANDLER = 0xfd0732Dc9E303f09fCEf3a7388Ad10A83459Ec99;
}
