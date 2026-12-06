"use client";

import { useConnection } from "wagmi";
import { ActionPanel } from "@/components/ActionPanel";
import { Card } from "@/components/Card";
import { ConnectButton } from "@/components/ConnectButton";
import { VerifyCard } from "@/components/VerifyCard";
import { REPO_URL } from "@/config/links";
import { Disclaimer } from "@/components/Disclaimer";
import { LiquidationsPanel } from "@/components/LiquidationsPanel";
import { PositionCard } from "@/components/PositionCard";
import { ProtocolStats } from "@/components/ProtocolStats";
import { StakeCard } from "@/components/StakeCard";
import { SwapCard } from "@/components/SwapCard";
import { panelId, SectionTabs, tabId, useSection } from "@/components/Tabs";
import { ThemeToggle } from "@/components/ThemeToggle";
import { CHAIN } from "@/config/contracts";
import { usePosition } from "@/hooks/usePosition";
import { useProtocol } from "@/hooks/useProtocol";
import { usePsm } from "@/hooks/usePsm";
import { useStaking } from "@/hooks/useStaking";

export default function Home() {
  const { address, chainId, isConnected } = useConnection();
  const onChain = isConnected && chainId === CHAIN.id;
  const account = onChain ? address : undefined;
  const protocol = useProtocol();
  const position = usePosition(account);
  const psm = usePsm(account);
  const staking = useStaking(account);

  const [section, setSection] = useSection();

  return (
    <>
      <header className="border-b border-white/10 bg-header text-white shadow-card">
        <div className="mx-auto flex min-h-16 max-w-5xl flex-wrap items-center justify-between gap-3 px-4 py-2.5">
          <div className="flex items-center gap-3">
            <span
              aria-hidden="true"
              className="size-8 flex-none rounded-lg shadow-[inset_0_0_0_2px_rgb(255_255_255/0.14)]"
              style={{ background: "linear-gradient(135deg, transparent 50%, var(--color-lime) 50%), var(--color-brand-500)" }}
            />
            <div className="grid leading-tight">
              <h1 className="text-lg font-semibold text-white">CollateralVault</h1>
              <span className="text-[0.625rem] tracking-[0.06em] text-white/80 uppercase">Arbitrum One · vUSD</span>
            </div>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <a
              href={REPO_URL}
              target="_blank"
              rel="noreferrer"
              className="rounded-lg px-3 py-2 text-sm text-white/80 transition-colors hover:bg-white/12 hover:text-white"
            >
              GitHub
            </a>
            <ThemeToggle />
            <ConnectButton />
          </div>
        </div>
      </header>

      <main className="mx-auto max-w-5xl space-y-5 px-4 py-6 md:py-8">
        <p className="text-sm text-muted">
          Deposit ETH, borrow vUSD, swap it 1:1 for USDC and stake it for real yield. On Arbitrum One.
        </p>

        <Disclaimer />
        <ProtocolStats p={protocol} />

        <SectionTabs value={section} onChange={setSection} />

        <div role="tabpanel" id={panelId(section)} aria-labelledby={tabId(section)} className="space-y-5">
          {section === "borrow" && (
            <>
              {account ? (
                <div className="grid gap-5 lg:grid-cols-2">
                  <PositionCard pos={position} p={protocol} />
                  <ActionPanel account={account} pos={position} p={protocol} />
                </div>
              ) : (
                <Card title="Your position">
                  <p className="text-sm text-muted">
                    {isConnected ? `Switch your wallet to ${CHAIN.name} to manage a position.` : "Connect a browser wallet to deposit ETH and borrow vUSD."}
                  </p>
                </Card>
              )}
              <LiquidationsPanel p={protocol} account={account} pos={position} />
            </>
          )}

          {section === "swap" && (
            <div className="mx-auto max-w-xl">
              <SwapCard account={account} pos={position} psm={psm} />
            </div>
          )}

          {section === "stake" && (
            <div className="mx-auto max-w-xl space-y-5">
              {account && position.vusdBalance === 0n && (
                <div className="rounded-lg border border-info-line bg-info-surface px-4 py-3 text-sm text-info">
                  You have no vUSD to stake.{" "}
                  <button type="button" onClick={() => setSection("borrow")} className="font-medium underline underline-offset-2">
                    Borrow it
                  </button>{" "}
                  against ETH or{" "}
                  <button type="button" onClick={() => setSection("swap")} className="font-medium underline underline-offset-2">
                    buy it with USDC
                  </button>
                  .
                </div>
              )}
              <StakeCard account={account} pos={position} st={staking} />
            </div>
          )}
        </div>

        <VerifyCard />

        <footer className="pt-4 text-center text-xs text-muted">
          Unaudited demo · Contracts verified on Arbiscan · Admin is a 2-of-3 Safe ·{" "}
          <a href={REPO_URL} target="_blank" rel="noreferrer" className="hover:text-link">
            Open source on GitHub
          </a>
        </footer>
      </main>
    </>
  );
}
