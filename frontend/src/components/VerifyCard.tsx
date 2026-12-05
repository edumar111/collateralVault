import { arbiscan, ORACLE, OWNER_SAFE, VAULT, VUSD } from "@/config/contracts";
import { REPO_URL } from "@/config/links";
import { Card } from "./Card";
import { CopyButton } from "./CopyButton";

const CONTRACTS = [
  { label: "CollateralVault", address: VAULT, note: "Every transaction this app sends goes here" },
  { label: "VaultUSD (vUSD)", address: VUSD, note: "The stablecoin minted by the vault" },
  { label: "ChainlinkOracle", address: ORACLE, note: "Reads Chainlink's ETH/USD feed" },
  { label: "Admin (2-of-3 Safe)", address: OWNER_SAFE, note: "Can only pause and tune capped parameters" },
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
              Only regular transactions to the vault: <code className="text-zinc-300">deposit</code>,{" "}
              <code className="text-zinc-300">withdraw</code>, <code className="text-zinc-300">borrow</code>,{" "}
              <code className="text-zinc-300">repay</code> or <code className="text-zinc-300">liquidate</code>.
            </li>
            <li>Check in your wallet that the recipient is the CollateralVault address above.</li>
            <li>
              This app <strong className="text-zinc-200">never</strong> asks for token approvals, permits or message
              signatures. If you ever see one here, do not sign it.
            </li>
            <li>Repaying needs no approval: the vault burns your vUSD directly.</li>
          </ul>
        </div>
      </div>
    </Card>
  );
}
