import { defineConfig } from "@wagmi/cli";
import { foundry } from "@wagmi/cli/plugins";
import deployment from "./src/config/deployment.json" with { type: "json" };

// ABIs come from the Foundry build (../out) and addresses from the deployment record.
// Run `forge build` in the repo root first, then `npm run generate`.
export default defineConfig({
  out: "src/generated.ts",
  plugins: [
    foundry({
      project: "..",
      forge: { build: false },
      include: ["CollateralVault.sol/**", "VaultUSD.sol/**", "ChainlinkOracle.sol/**"],
      deployments: {
        CollateralVault: { 42161: deployment.collateralVault as `0x${string}` },
        VaultUSD: { 42161: deployment.vaultUSD as `0x${string}` },
        ChainlinkOracle: { 42161: deployment.chainlinkOracle as `0x${string}` },
      },
    }),
  ],
});
