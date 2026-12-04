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
///   DEBT_CEILING - max total debt in whole vUSD (e.g. 1000). Defaults per network:
///               low on mainnet to cap the damage of an unaudited contract.
///
/// Usage:
///   forge script script/Deploy.s.sol --rpc-url arbitrum_sepolia --account deployer \
///     --sender <deployer address> --broadcast --verify
contract Deploy is Script {
    struct NetworkConfig {
        address ethUsdFeed;
        address sequencerUptimeFeed; // address(0) where Chainlink has none
        uint256 maxPriceAge;
        uint256 defaultDebtCeiling; // WAD
    }

    uint256 public constant GRACE_PERIOD = 1 hours;
    uint256 public constant STABILITY_FEE_BPS = 200; // 2% per year
    /// @dev Margin over the feed heartbeat for delivery delays.
    uint256 public constant HEARTBEAT_MARGIN = 5 minutes;

    struct Deployment {
        ChainlinkOracle oracle;
        CollateralVault vault;
        address owner;
        address treasury;
        address guardian;
        uint256 debtCeiling;
    }

    /// @notice Who controls the deployment. Built from the environment by run(); tests
    /// pass it directly (environment variables are process-wide and tests run in parallel).
    struct Params {
        address owner;
        address treasury;
        address guardian;
        uint256 debtCeiling; // WAD
    }

    /// @notice Entry point for `forge script`: deploys from the --sender account with
    /// parameters read from the environment.
    function run() external returns (Deployment memory) {
        return deploy(msg.sender, paramsFromEnv(msg.sender));
    }

    /// @notice OWNER, TREASURY, GUARDIAN and DEBT_CEILING with their defaults.
    function paramsFromEnv(address deployer) public view returns (Params memory p) {
        p.owner = vm.envOr("OWNER", deployer);
        p.treasury = vm.envOr("TREASURY", p.owner);
        p.guardian = vm.envOr("GUARDIAN", deployer);
        p.debtCeiling = debtCeiling(networkConfig(block.chainid));
    }

    /// @notice Deploys from `deployer`. Public so tests can call it without pranks.
    function deploy(address deployer, Params memory p) public returns (Deployment memory d) {
        NetworkConfig memory config = networkConfig(block.chainid);
        d.owner = p.owner;
        d.treasury = p.treasury;
        d.guardian = p.guardian;
        d.debtCeiling = p.debtCeiling;

        vm.startBroadcast(deployer);
        d.oracle = new ChainlinkOracle(config.ethUsdFeed, config.sequencerUptimeFeed, config.maxPriceAge, GRACE_PERIOD);
        d.vault = new CollateralVault(address(d.oracle), d.debtCeiling, STABILITY_FEE_BPS, d.treasury);
        d.vault.setGuardian(d.guardian);
        if (d.owner != deployer) d.vault.transferOwnership(d.owner);
        vm.stopBroadcast();

        _checkDeployment(d, deployer);
        _log(d, deployer);
        // Only record real deployments, not simulations or tests.
        if (vm.isContext(VmSafe.ForgeContext.ScriptBroadcast)) _writeDeployment(d);
    }

    /// @dev Chainlink addresses verified on-chain (decimals and description). Heartbeats come
    /// from Chainlink's reference data (2026-12-04) and match on-chain update gaps:
    /// Arbitrum One ETH/USD 1755s, Arbitrum Sepolia ETH/USD 120s (both 0.05% deviation).
    function networkConfig(uint256 chainId) public pure returns (NetworkConfig memory) {
        if (chainId == 42161) {
            return NetworkConfig({
                ethUsdFeed: 0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612,
                sequencerUptimeFeed: 0xFdB631F5EE196F0ed6FAa767959853A9F217697D,
                maxPriceAge: 1755 + HEARTBEAT_MARGIN,
                defaultDebtCeiling: 1_000e18 // mainnet: low cap for an unaudited contract
            });
        }
        if (chainId == 421614) {
            return NetworkConfig({
                ethUsdFeed: 0xd30e2101a97dcbAeBCBC04F14C3f624E67A35165,
                sequencerUptimeFeed: address(0), // no sequencer uptime feed on Arbitrum Sepolia
                maxPriceAge: 120 + HEARTBEAT_MARGIN,
                defaultDebtCeiling: 100_000e18
            });
        }
        revert("Deploy: unsupported chain");
    }

    /// @notice DEBT_CEILING (whole vUSD) if set and non-empty, else the network default.
    function debtCeiling(NetworkConfig memory config) public view returns (uint256) {
        string memory raw = vm.envOr("DEBT_CEILING", string(""));
        if (bytes(raw).length == 0) return config.defaultDebtCeiling;
        return vm.parseUint(raw) * 1e18;
    }

    function _checkDeployment(Deployment memory d, address deployer) internal view {
        require(d.vault.stablecoin().vault() == address(d.vault), "vUSD not bound to vault");
        require(address(d.vault.oracle()) == address(d.oracle), "wrong oracle");
        require(d.vault.guardian() == d.guardian, "guardian not set");
        require(d.vault.owner() == deployer, "owner changed before acceptance");
        if (d.owner != deployer) require(d.vault.pendingOwner() == d.owner, "transfer not started");
        require(d.vault.debtCeiling() == d.debtCeiling, "wrong debt ceiling");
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
        console.log("Debt ceiling vUSD:", d.debtCeiling / 1e18);
        console.log("Max price age (s):", d.oracle.maxPriceAge());
        console.log("ETH/USD (WAD):    ", d.vault.getEthPrice());
        if (d.owner != deployer) {
            console.log("NEXT STEP: call acceptOwnership() on the vault from the owner (Safe).");
        }
    }

    /// @dev The chain's own block number, asked from the RPC node: inside the EVM, Arbitrum's
    /// block.number is the L1 block, and its ArbSys precompile does not exist in Foundry.
    /// It is the head when the script ran, so the contracts were created at or after it:
    /// a safe `fromBlock` for indexing their events.
    function _l2BlockNumber() internal returns (uint256 n) {
        if (block.chainid != 42161 && block.chainid != 421614) return block.number;
        bytes memory raw = vm.rpc("eth_blockNumber", "[]");
        for (uint256 i = 0; i < raw.length; i++) {
            n = (n << 8) | uint8(raw[i]);
        }
    }

    function _writeDeployment(Deployment memory d) internal {
        string memory key = "deployment";
        vm.serializeUint(key, "chainId", block.chainid);
        // On Arbitrum, block.number is the L1 (Ethereum) block. Record both, clearly named.
        vm.serializeUint(key, "l1BlockNumber", block.number);
        vm.serializeUint(key, "l2BlockNumber", _l2BlockNumber());
        vm.serializeAddress(key, "chainlinkOracle", address(d.oracle));
        vm.serializeAddress(key, "collateralVault", address(d.vault));
        vm.serializeAddress(key, "vaultUSD", address(d.vault.stablecoin()));
        vm.serializeAddress(key, "owner", d.owner);
        vm.serializeAddress(key, "treasury", d.treasury);
        vm.serializeUint(key, "debtCeiling", d.debtCeiling);
        string memory json = vm.serializeAddress(key, "guardian", d.guardian);

        string memory path = string.concat(vm.projectRoot(), "/deployments/", vm.toString(block.chainid), ".json");
        vm.writeJson(json, path);
        console.log("Saved to:         ", path);
    }
}
