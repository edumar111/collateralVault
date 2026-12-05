import { defineConfig } from "@wagmi/cli";
import { foundry } from "@wagmi/cli/plugins";
import deployment from "./src/config/deployment.json" with { type: "json" };
import psm from "./src/config/psm.json" with { type: "json" };
import staking from "./src/config/staking.json" with { type: "json" };

// ABIs come from the Foundry builds and addresses from the deployment records. Run
// `forge build` in this repo and in the sibling repos (../vusd-savings-vault, ../vusd-psm-swap)
// first, then `npm run generate`. The generated file is committed, so Vercel needs neither.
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
    foundry({
      project: "../../vusd-savings-vault",
      forge: { build: false },
      include: ["SavingsVUSD.sol/**"],
      deployments: { SavingsVUSD: { 42161: staking.savingsVUSD as `0x${string}` } },
    }),
    foundry({
      project: "../../vusd-psm-swap",
      forge: { build: false },
      include: ["VusdPsm.sol/**"],
      deployments: { VusdPsm: { 42161: psm.vusdPsm as `0x${string}` } },
    }),
  ],
});
