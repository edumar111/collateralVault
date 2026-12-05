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

  return (
    <main className="mx-auto max-w-5xl space-y-5 px-4 py-8">
      <header className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold text-zinc-50">CollateralVault</h1>
          <p className="text-sm text-zinc-400">
            Deposit ETH, borrow vUSD, swap it 1:1 for USDC and stake it for real yield. On Arbitrum One.
          </p>
        </div>
        <div className="flex items-center gap-3">
          <a
            href={REPO_URL}
            target="_blank"
            rel="noreferrer"
            className="rounded-lg border border-zinc-700 px-3 py-2 text-sm text-zinc-300 hover:text-zinc-50"
          >
            Source on GitHub
          </a>
          <ConnectButton />
        </div>
      </header>

      <Disclaimer />
      <ProtocolStats p={protocol} />

      {account ? (
        <div className="grid gap-5 lg:grid-cols-2">
          <PositionCard pos={position} p={protocol} />
          <ActionPanel account={account} pos={position} p={protocol} />
        </div>
      ) : (
        <Card title="Your position">
          <p className="text-sm text-zinc-400">
            {isConnected ? `Switch your wallet to ${CHAIN.name} to manage a position.` : "Connect a browser wallet to deposit ETH and borrow vUSD."}
          </p>
        </Card>
      )}

      <div className="grid gap-5 lg:grid-cols-2">
        <SwapCard account={account} pos={position} psm={psm} />
        <StakeCard account={account} pos={position} st={staking} />
      </div>

      <LiquidationsPanel p={protocol} account={account} pos={position} />
      <VerifyCard />

      <footer className="pt-4 text-center text-xs text-zinc-600">
        Unaudited demo · Contracts verified on Arbiscan · Admin is a 2-of-3 Safe ·{" "}
        <a href={REPO_URL} target="_blank" rel="noreferrer" className="hover:text-zinc-300">
          Open source on GitHub
        </a>
      </footer>
    </main>
  );
}
