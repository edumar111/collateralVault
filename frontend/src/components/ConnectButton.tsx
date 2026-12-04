"use client";

import { useConnect, useConnection, useConnectors, useDisconnect, useSwitchChain } from "wagmi";
import { CHAIN } from "@/config/contracts";
import { describeError } from "@/lib/errors";
import { shortAddress } from "@/lib/format";

export function ConnectButton() {
  const { address, chainId, isConnected } = useConnection();
  const connectors = useConnectors();
  const connect = useConnect();
  const disconnect = useDisconnect();
  const switchChain = useSwitchChain();

  if (!isConnected || !address) {
    const injected = connectors[0];
    return (
      <div className="flex flex-col items-end gap-1">
        <button
          type="button"
          onClick={() => injected && connect.mutate({ connector: injected })}
          disabled={connect.isPending}
          className="rounded-lg bg-emerald-500 px-4 py-2 font-medium text-zinc-950 hover:bg-emerald-400 disabled:opacity-60"
        >
          {connect.isPending ? "Connecting…" : "Connect wallet"}
        </button>
        {connect.error && (
          <p className="max-w-xs text-right text-xs text-red-400">
            {/provider not found/i.test(connect.error.message)
              ? "No browser wallet found. Install MetaMask or Rabby."
              : describeError(connect.error)}
          </p>
        )}
      </div>
    );
  }

  if (chainId !== CHAIN.id) {
    return (
      <button
        type="button"
        onClick={() => switchChain.mutate({ chainId: CHAIN.id })}
        className="rounded-lg bg-orange-500 px-4 py-2 font-medium text-zinc-950 hover:bg-orange-400"
      >
        Switch to {CHAIN.name}
      </button>
    );
  }

  return (
    <div className="flex items-center gap-2">
      <span className="rounded-lg border border-zinc-700 px-3 py-2 font-mono text-sm text-zinc-200">
        {shortAddress(address)}
      </span>
      <button
        type="button"
        onClick={() => disconnect.mutate()}
        className="rounded-lg border border-zinc-700 px-3 py-2 text-sm text-zinc-400 hover:text-zinc-100"
      >
        Disconnect
      </button>
    </div>
  );
}
