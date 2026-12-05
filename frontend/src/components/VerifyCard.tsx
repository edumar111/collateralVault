import { arbiscan, ORACLE, OWNER_SAFE, PSM, STAKING, USDC, VAULT, VUSD } from "@/config/contracts";
import { REPO_URL } from "@/config/links";
import { Card } from "./Card";
import { CopyButton } from "./CopyButton";

const CONTRACTS = [
  { label: "CollateralVault", address: VAULT, note: "Deposit, withdraw, borrow, repay and liquidate" },
  { label: "VaultUSD (vUSD)", address: VUSD, note: "The stablecoin minted by the vault" },
  { label: "VusdPsm", address: PSM, note: "Swaps vUSD and USDC at 1:1" },
  { label: "SavingsVUSD (svUSD)", address: STAKING, note: "The vUSD staking vault" },
  { label: "USDC (native)", address: USDC, note: "Circle's USDC on Arbitrum One" },
  { label: "ChainlinkOracle", address: ORACLE, note: "Reads Chainlink's ETH/USD feed" },
  { label: "Admin (2-of-3 Safe)", address: OWNER_SAFE, note: "Owns all three contracts; capped powers" },
];

/** Lets visitors check that they are using the real contracts before signing anything. */
export function VerifyCard() {
  return (
    <Card title="Verify this app">
      <div className="grid gap-5 lg:grid-cols-2">
        <div>
          <p className="mb-3 text-sm text-zinc-400">
            Official contracts on Arbitrum One. The source code is verified on Arbiscan and published on{" "}
            <a href={REPO_URL} target="_blank" rel="noreferrer" className="text-emerald-400 underline">
              GitHub
            </a>
            .
          </p>
          <ul className="space-y-2.5">
            {CONTRACTS.map(({ label, address, note }) => (
              <li key={label}>
                <div className="text-sm text-zinc-300">{label}</div>
                <div className="mt-0.5 flex items-center gap-2">
                  <a
                    href={`${arbiscan.address(address)}#code`}
                    target="_blank"
                    rel="noreferrer"
                    className="min-w-0 break-all font-mono text-xs text-emerald-400 hover:underline"
                  >
                    {address}
                  </a>
                  <span className="shrink-0">
                    <CopyButton value={address} />
                  </span>
                </div>
                <div className="text-xs text-zinc-500">{note}</div>
              </li>
            ))}
          </ul>
        </div>
        <div className="text-sm text-zinc-400">
          <h3 className="mb-2 font-medium text-zinc-200">What you will be asked to sign</h3>
          <ul className="list-disc space-y-1 pl-5">
            <li>
              Regular transactions to the contracts above: the vault (<code className="text-zinc-300">deposit</code>,{" "}
              <code className="text-zinc-300">borrow</code>, <code className="text-zinc-300">repay</code>…), the PSM (
              <code className="text-zinc-300">buyVusd</code>, <code className="text-zinc-300">sellVusd</code>) and the
              staking vault (<code className="text-zinc-300">deposit</code>, <code className="text-zinc-300">withdraw</code>,{" "}
              <code className="text-zinc-300">redeem</code>).
            </li>
            <li>
              Token approvals <strong className="text-zinc-200">only for the exact amount</strong> you are swapping or
              staking, and only to the VusdPsm or SavingsVUSD address. Never an unlimited approval.
            </li>
            <li>
              This app <strong className="text-zinc-200">never</strong> asks for permits or message signatures. If you
              ever see one, or an approval to any other address, do not sign it.
            </li>
            <li>Repaying needs no approval: the vault burns your vUSD directly.</li>
          </ul>
        </div>
      </div>
    </Card>
  );
}
