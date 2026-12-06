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
          <p className="mb-3 text-sm text-muted">
            Official contracts on Arbitrum One. The source code is verified on Arbiscan and published on{" "}
            <a href={REPO_URL} target="_blank" rel="noreferrer" className="text-link underline">
              GitHub
            </a>
            .
          </p>
          <ul className="space-y-2.5">
            {CONTRACTS.map(({ label, address, note }) => (
              <li key={label}>
                <div className="text-sm text-fg">{label}</div>
                <div className="mt-0.5 flex items-center gap-2">
                  <a
                    href={`${arbiscan.address(address)}#code`}
                    target="_blank"
                    rel="noreferrer"
                    className="min-w-0 break-all font-mono text-xs text-link hover:underline"
                  >
                    {address}
                  </a>
                  <span className="shrink-0">
                    <CopyButton value={address} />
                  </span>
                </div>
                <div className="text-xs text-muted">{note}</div>
              </li>
            ))}
          </ul>
        </div>
        <div className="text-sm text-muted">
          <h3 className="mb-2 font-medium text-fg">What you will be asked to sign</h3>
          <ul className="list-disc space-y-1 pl-5">
            <li>
              Regular transactions to the contracts above: the vault (<code className="text-fg">deposit</code>,{" "}
              <code className="text-fg">borrow</code>, <code className="text-fg">repay</code>…), the PSM (
              <code className="text-fg">buyVusd</code>, <code className="text-fg">sellVusd</code>) and the
              staking vault (<code className="text-fg">deposit</code>, <code className="text-fg">withdraw</code>,{" "}
              <code className="text-fg">redeem</code>).
            </li>
            <li>
              Token approvals <strong className="text-fg">only for the exact amount</strong> you are swapping or
              staking, and only to the VusdPsm or SavingsVUSD address. Never an unlimited approval.
            </li>
            <li>
              This app <strong className="text-fg">never</strong> asks for permits or message signatures. If you
              ever see one, or an approval to any other address, do not sign it.
            </li>
            <li>Repaying needs no approval: the vault burns your vUSD directly.</li>
          </ul>
        </div>
      </div>
    </Card>
  );
}
