"use client";

import { useQueryClient } from "@tanstack/react-query";
import { useEffect } from "react";
import { useWaitForTransactionReceipt, type UseWriteContractReturnType } from "wagmi";
import type { config } from "@/config/wagmi";
import { arbiscan } from "@/config/contracts";
import { describeError } from "@/lib/errors";

type Write = UseWriteContractReturnType<typeof config>;

type Props = {
  label: string;
  /** The form's useWriteContract(); the form sends it its own simulated request. */
  write: Write;
  /** Sends the transaction: `write.mutate(simulation.data.request)`. Undefined until simulated. */
  send: (() => void) | undefined;
  /** Why the action cannot be sent yet (shown instead of simulating). */
  blocker?: string;
  simulating?: boolean;
  simulationError?: unknown;
  onConfirmed?: () => void;
};

/**
 * Sends a pre-simulated contract call and follows it until confirmation. Simulating first
 * shows the exact contract error before the user signs anything.
 */
export function TxButton({ label, write, send, blocker, simulating, simulationError, onConfirmed }: Props) {
  const queryClient = useQueryClient();
  const receipt = useWaitForTransactionReceipt({ hash: write.data });

  useEffect(() => {
    if (receipt.isSuccess) {
      queryClient.invalidateQueries();
      onConfirmed?.();
    }
    // Run once per confirmed transaction.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [receipt.isSuccess, receipt.data?.transactionHash]);

  const busy = write.isPending || receipt.isLoading;
  const disabled = Boolean(blocker) || !send || busy || Boolean(simulationError);
  const error = blocker ? undefined : simulationError ?? write.error ?? receipt.error;

  let text = label;
  if (write.isPending) text = "Confirm in your wallet…";
  else if (receipt.isLoading) text = "Waiting for confirmation…";
  else if (simulating) text = "Checking…";

  return (
    <div className="space-y-2">
      <button
        type="button"
        disabled={disabled}
        onClick={() => {
          if (!send) return;
          write.reset();
          send();
        }}
        className="w-full rounded-lg bg-emerald-500 px-4 py-2.5 font-medium text-zinc-950 transition hover:bg-emerald-400 disabled:cursor-not-allowed disabled:bg-zinc-700 disabled:text-zinc-400"
      >
        {text}
      </button>
      {blocker && <p className="text-sm text-zinc-400">{blocker}</p>}
      {error ? <p className="text-sm text-red-400">{describeError(error)}</p> : null}
      {write.data && (
        <p className="text-sm text-zinc-400">
          {receipt.isSuccess ? (receipt.data.status === "success" ? "✅ Confirmed. " : "❌ Reverted. ") : "Submitted. "}
          <a className="text-emerald-400 underline" href={arbiscan.tx(write.data)} target="_blank" rel="noreferrer">
            View on Arbiscan
          </a>
        </p>
      )}
    </div>
  );
}
