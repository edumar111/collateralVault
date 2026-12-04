// Copies the deployment record into the app, so the build does not depend on files
// outside frontend/ (e.g. on Vercel).
import { copyFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const from = fileURLToPath(new URL("../../deployments/42161.json", import.meta.url));
const to = fileURLToPath(new URL("../src/config/deployment.json", import.meta.url));
copyFileSync(from, to);
console.log("Synced deployments/42161.json -> src/config/deployment.json");
