// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {VmSafe} from "forge-std/Vm.sol";
import {ChainlinkOracle} from "../src/oracles/ChainlinkOracle.sol";
import {CollateralVault} from "../src/CollateralVault.sol";

/// @notice Deploys ChainlinkOracle + CollateralVault (which deploys vUSD) on Arbitrum.
///
/// Environment (all optional):
///   OWNER     - final owner, normally a Safe. Gets a pending transfer it must accept
///               with acceptOwnership(). Defaults to the deployer (no transfer).
///   TREASURY  - receives interest. Defaults to OWNER.
///   GUARDIAN  - may pause. Defaults to the deployer.
///
/// Usage:
///   forge script script/Deploy.s.sol --rpc-url arbitrum_sepolia --account deployer \
///     --sender <deployer address> --broadcast --verify
contract Deploy is Script {
    struct NetworkConfig {
        address ethUsdFeed;
        address sequencerUptimeFeed; // address(0) where Chainlink has none
        uint256 maxPriceAge;
    }

    uint256 public constant GRACE_PERIOD = 1 hours;
    uint256 public constant DEBT_CEILING = 100_000e18;
    uint256 public constant STABILITY_FEE_BPS = 200; // 2% per year

    struct Deployment {
        ChainlinkOracle oracle;
        CollateralVault vault;
        address owner;
        address treasury;
        address guardian;
    }

    /// @notice Entry point for `forge script`: deploys from the --sender account.
    function run() external returns (Deployment memory) {
        return deploy(msg.sender);
    }

    /// @notice Deploys from `deployer`. Public so tests can call it without pranks.
    function deploy(address deployer) public returns (Deployment memory d) {
        NetworkConfig memory config = networkConfig(block.chainid);

        d.owner = vm.envOr("OWNER", deployer);
        d.treasury = vm.envOr("TREASURY", d.owner);
        d.guardian = vm.envOr("GUARDIAN", deployer);

        vm.startBroadcast(deployer);
        d.oracle = new ChainlinkOracle(config.ethUsdFeed, config.sequencerUptimeFeed, config.maxPriceAge, GRACE_PERIOD);
        d.vault = new CollateralVault(address(d.oracle), DEBT_CEILING, STABILITY_FEE_BPS, d.treasury);
        d.vault.setGuardian(d.guardian);
        if (d.owner != deployer) d.vault.transferOwnership(d.owner);
        vm.stopBroadcast();

        _checkDeployment(d, deployer);
        _log(d, deployer);
        // Only record real deployments, not simulations or tests.
        if (vm.isContext(VmSafe.ForgeContext.ScriptBroadcast)) _writeDeployment(d);
    }

    /// @dev Chainlink addresses verified on-chain (decimals and description). The ETH/USD
    /// heartbeat is 24h; confirm it in Chainlink's docs before a mainnet deployment.
    function networkConfig(uint256 chainId) public pure returns (NetworkConfig memory) {
        if (chainId == 42161) {
            return NetworkConfig({
                ethUsdFeed: 0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612,
                sequencerUptimeFeed: 0xFdB631F5EE196F0ed6FAa767959853A9F217697D,
                maxPriceAge: 24 hours + 10 minutes
            });
        }
        if (chainId == 421614) {
            return NetworkConfig({
                ethUsdFeed: 0xd30e2101a97dcbAeBCBC04F14C3f624E67A35165,
                sequencerUptimeFeed: address(0), // no sequencer uptime feed on Arbitrum Sepolia
                maxPriceAge: 24 hours + 10 minutes
            });
        }
        revert("Deploy: unsupported chain");
    }

    function _checkDeployment(Deployment memory d, address deployer) internal view {
        require(d.vault.stablecoin().vault() == address(d.vault), "vUSD not bound to vault");
        require(address(d.vault.oracle()) == address(d.oracle), "wrong oracle");
        require(d.vault.guardian() == d.guardian, "guardian not set");
        require(d.vault.owner() == deployer, "owner changed before acceptance");
        if (d.owner != deployer) require(d.vault.pendingOwner() == d.owner, "transfer not started");
        require(d.vault.getEthPrice() > 0, "oracle not returning a price");
    }

    function _log(Deployment memory d, address deployer) internal view {
        console.log("Chain id:         ", block.chainid);
        console.log("Deployer:         ", deployer);
        console.log("ChainlinkOracle:  ", address(d.oracle));
        console.log("CollateralVault:  ", address(d.vault));
        console.log("VaultUSD (vUSD):  ", address(d.vault.stablecoin()));
        console.log("Owner (pending):  ", d.owner);
        console.log("Treasury:         ", d.treasury);
        console.log("Guardian:         ", d.guardian);
        console.log("ETH/USD (WAD):    ", d.vault.getEthPrice());
        if (d.owner != deployer) {
            console.log("NEXT STEP: call acceptOwnership() on the vault from the owner (Safe).");
        }
    }

    function _writeDeployment(Deployment memory d) internal {
        string memory key = "deployment";
        vm.serializeUint(key, "chainId", block.chainid);
        vm.serializeUint(key, "blockNumber", block.number);
        vm.serializeAddress(key, "chainlinkOracle", address(d.oracle));
        vm.serializeAddress(key, "collateralVault", address(d.vault));
        vm.serializeAddress(key, "vaultUSD", address(d.vault.stablecoin()));
        vm.serializeAddress(key, "owner", d.owner);
        vm.serializeAddress(key, "treasury", d.treasury);
        string memory json = vm.serializeAddress(key, "guardian", d.guardian);

        string memory path = string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json");
        vm.writeJson(json, path);
        console.log("Saved to:         ", path);
    }
}
