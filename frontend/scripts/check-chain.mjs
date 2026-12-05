// Runs the same on-chain reads as the dApp against Arbitrum One, using the same RPC
// (NEXT_PUBLIC_ARBITRUM_RPC_URL or Arbitrum's public endpoint). Usage: npm run check:chain
import { readFileSync } from "node:fs";
import { createPublicClient, formatUnits, http, parseAbi, parseAbiItem } from "viem";
import { arbitrum } from "viem/chains";

const deployment = JSON.parse(readFileSync(new URL("../src/config/deployment.json", import.meta.url)));
const client = createPublicClient({ chain: arbitrum, transport: http(process.env.NEXT_PUBLIC_ARBITRUM_RPC_URL || undefined) });

const vault = { address: deployment.collateralVault, abi: parseAbi([
  "function getEthPrice() view returns (uint256)",
  "function totalDebt() view returns (uint256)",
  "function debtCeiling() view returns (uint128)",
  "function stabilityFeeBps() view returns (uint16)",
  "function paused() view returns (bool)",
  "function owner() view returns (address)",
  "function guardian() view returns (address)",
  "function stablecoin() view returns (address)",
]) };

const fns = ["getEthPrice", "totalDebt", "debtCeiling", "stabilityFeeBps", "paused", "owner", "guardian", "stablecoin"];
const results = await client.multicall({ contracts: fns.map((functionName) => ({ ...vault, functionName })) });
const fail = [];
fns.forEach((fn, i) => {
  const r = results[i];
  if (r.status !== "success") fail.push(fn);
  const v = r.status === "success" ? r.result : `FAILED: ${r.error.shortMessage}`;
  const shown = typeof v === "bigint" && v > 10n ** 15n ? `${formatUnits(v, 18)} (WAD)` : String(v);
  console.log(`${fn.padEnd(16)} ${shown}`);
});

const checks = [
  ["owner is the Safe", results[5].result?.toLowerCase() === deployment.owner.toLowerCase()],
  ["stablecoin is vUSD", results[7].result?.toLowerCase() === deployment.vaultUSD.toLowerCase()],
  ["debt ceiling matches record", String(results[2].result) === deployment.debtCeiling],
];
for (const [name, ok] of checks) console.log(`${ok ? "✅" : "❌"} ${name}`);

// Event scan exactly as the Liquidations panel does it (shrinking ranges on RPC errors).
const borrowed = parseAbiItem("event Borrowed(address indexed user, uint256 amount)");
const latest = await client.getBlockNumber();
let from = BigInt(deployment.l2BlockNumber), chunk = 2_000_000n, calls = 0, shrinks = 0;
const users = new Set();
const t0 = Date.now();
while (from <= latest) {
  const to = from + chunk - 1n > latest ? latest : from + chunk - 1n;
  try {
    const logs = await client.getLogs({ address: deployment.collateralVault, event: borrowed, fromBlock: from, toBlock: to });
    logs.forEach((l) => users.add(l.args.user));
    calls++;
    from = to + 1n;
  } catch (e) {
    if (chunk <= 10_000n) throw e;
    chunk /= 4n;
    shrinks++;
  }
}
console.log(`event scan: blocks ${deployment.l2BlockNumber}..${latest} (${latest - BigInt(deployment.l2BlockNumber)} blocks), ${calls} getLogs calls, ${shrinks} range reductions, ${Date.now() - t0} ms, borrowers: ${users.size}`);
// PSM and staking vault reads, as in the Swap and Stake panels.
const psmRec = JSON.parse(readFileSync(new URL("../src/config/psm.json", import.meta.url)));
const stakingRec = JSON.parse(readFileSync(new URL("../src/config/staking.json", import.meta.url)));
const erc20 = parseAbi(["function balanceOf(address) view returns (uint256)", "function symbol() view returns (string)"]);
const psmAbi = parseAbi([
  "function buyFeeBps() view returns (uint16)",
  "function sellFeeBps() view returns (uint16)",
  "function buyPaused() view returns (bool)",
  "function sellPaused() view returns (bool)",
  "function sellCapacityToday() view returns (uint256)",
  "function owner() view returns (address)",
  "function previewBuyVusd(uint256) view returns (uint256, uint256)",
  "function previewSellVusd(uint256) view returns (uint256, uint256)",
]);
const stakingAbi = parseAbi([
  "function totalAssets() view returns (uint256)",
  "function rewardRate() view returns (uint256)",
  "function rewardEnd() view returns (uint64)",
  "function paused() view returns (bool)",
  "function owner() view returns (address)",
  "function previewDeposit(uint256) view returns (uint256)",
]);
const P = psmRec.vusdPsm, S = stakingRec.savingsVUSD;
const extra = await client.multicall({
  contracts: [
    { address: deployment.vaultUSD, abi: erc20, functionName: "balanceOf", args: [P] },
    { address: psmRec.gem, abi: erc20, functionName: "balanceOf", args: [P] },
    { address: psmRec.gem, abi: erc20, functionName: "symbol" },
    ...["buyFeeBps", "sellFeeBps", "buyPaused", "sellPaused", "sellCapacityToday", "owner"].map((functionName) => ({ address: P, abi: psmAbi, functionName })),
    { address: P, abi: psmAbi, functionName: "previewBuyVusd", args: [1_000_000n] },
    { address: P, abi: psmAbi, functionName: "previewSellVusd", args: [10n ** 18n] },
    ...["totalAssets", "rewardRate", "rewardEnd", "paused", "owner"].map((functionName) => ({ address: S, abi: stakingAbi, functionName })),
    { address: S, abi: stakingAbi, functionName: "previewDeposit", args: [10n ** 18n] },
  ],
});
const labels = ["psm vUSD reserve", "psm gem reserve", "psm gem symbol", "psm buyFeeBps", "psm sellFeeBps", "psm buyPaused", "psm sellPaused", "psm sellCapacity", "psm owner", "preview buy 1 USDC", "preview sell 1 vUSD", "staking totalAssets", "staking rewardRate", "staking rewardEnd", "staking paused", "staking owner", "preview stake 1 vUSD"];
extra.forEach((r, i) => {
  if (r.status !== "success") fail.push(labels[i]);
  console.log(`${labels[i].padEnd(22)} ${r.status === "success" ? String(r.result) : `FAILED: ${r.error.shortMessage}`}`);
});
const extraChecks = [
  ["PSM owner is the Safe", extra[8].result?.toLowerCase() === deployment.owner.toLowerCase()],
  ["staking owner is the Safe", extra[15].result?.toLowerCase() === deployment.owner.toLowerCase()],
  ["PSM gem is USDC", extra[2].result === "USDC"],
  ["1 USDC buys 1 vUSD", extra[9].result?.[0] === 10n ** 18n],
];
for (const [name, ok] of extraChecks) console.log(`${ok ? "✅" : "❌"} ${name}`);
checks.push(...extraChecks);

if (fail.length || checks.some(([, ok]) => !ok)) process.exit(1);
