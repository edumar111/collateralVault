"use client";

import { useConnection } from "wagmi";
import { ActionPanel } from "@/components/ActionPanel";
import { Card } from "@/components/Card";
import { ConnectButton } from "@/components/ConnectButton";
import { Disclaimer } from "@/components/Disclaimer";
import { LiquidationsPanel } from "@/components/LiquidationsPanel";
import { PositionCard } from "@/components/PositionCard";
import { ProtocolStats } from "@/components/ProtocolStats";
import { CHAIN } from "@/config/contracts";
import { usePosition } from "@/hooks/usePosition";
import { useProtocol } from "@/hooks/useProtocol";

export default function Home() {
  const { address, chainId, isConnected } = useConnection();
  const onChain = isConnected && chainId === CHAIN.id;
  const account = onChain ? address : undefined;
  const protocol = useProtocol();
  const position = usePosition(account);

  return (
    <main className="mx-auto max-w-5xl space-y-5 px-4 py-8">
      <header className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold text-zinc-50">CollateralVault</h1>
          <p className="text-sm text-zinc-400">Deposit ETH, borrow vUSD. Priced by Chainlink on Arbitrum One.</p>
        </div>
        <ConnectButton />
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

      <LiquidationsPanel p={protocol} account={account} pos={position} />

      <footer className="pt-4 text-center text-xs text-zinc-600">
        Unaudited demo · Contracts verified on Arbiscan · Admin is a 2-of-3 Safe
      </footer>
    </main>
  );
}
