// Copies the deployment records into the app, so the build does not depend on files
// outside frontend/ (e.g. on Vercel). The staking vault and the PSM live in sibling repos
// (../vusd-savings-vault = github.com/edumar111/vusd-staking-vault, ../vusd-psm-swap).
import { copyFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const records = [
  ["../../deployments/42161.json", "../src/config/deployment.json"],
  ["../../../vusd-savings-vault/deployments/42161.json", "../src/config/staking.json"],
  ["../../../vusd-psm-swap/deployments/42161.json", "../src/config/psm.json"],
];
for (const [from, to] of records) {
  copyFileSync(fileURLToPath(new URL(from, import.meta.url)), fileURLToPath(new URL(to, import.meta.url)));
  console.log(`Synced ${from} -> ${to}`);
}
