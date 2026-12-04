"use client";

import { useState } from "react";
import type { Address } from "viem";
import { useReadContracts, useSimulateContract, useWriteContract } from "wagmi";
import { arbiscan, VAULT, vaultAbi } from "@/config/contracts";
import { useBorrowers } from "@/hooks/useBorrowers";
import type { Position } from "@/hooks/usePosition";
import type { Protocol } from "@/hooks/useProtocol";
import { describeError } from "@/lib/errors";
import { formatHealthFactor, formatToken, formatUsd, healthColor, parseAmount, shortAddress, toInputValue } from "@/lib/format";
import { collateralValue, healthFactor, maxCover, seizedCollateral, WAD } from "@/lib/math";
import { AmountInput, Preview } from "./AmountInput";
import { Card } from "./Card";
import { TxButton } from "./TxButton";

type Row = { user: Address; collateral: bigint; debt: bigint; hf: bigint | undefined };

export function LiquidationsPanel({ p, account, pos }: { p: Protocol; account?: Address; pos: Position }) {
  const borrowers = useBorrowers();
  const users = borrowers.data ?? [];
  const reads = useReadContracts({
    allowFailure: false,
    contracts: users.flatMap((user) => [
      { address: VAULT, abi: vaultAbi, functionName: "collateralOf", args: [user] } as const,
      { address: VAULT, abi: vaultAbi, functionName: "debtOf", args: [user] } as const,
    ]),
    query: { enabled: users.length > 0, refetchInterval: 15_000 },
  });

  const rows: Row[] = users
    .map((user, i) => {
      const collateral = (reads.data?.[2 * i] as bigint | undefined) ?? 0n;
      const debt = (reads.data?.[2 * i + 1] as bigint | undefined) ?? 0n;
      const hf = p.price !== undefined && p.thresholdBps ? healthFactor(collateral, debt, p.price, p.thresholdBps) : undefined;
      return { user, collateral, debt, hf };
    })
    .filter((r) => r.debt > 0n)
    .sort((a, b) => (a.hf === undefined || b.hf === undefined ? 0 : a.hf < b.hf ? -1 : 1));

  const [selected, setSelected] = useState<Address>();
  const target = rows.find((r) => r.user === selected);

  return (
    <Card title="Open positions & liquidations" right={<span className="text-xs text-zinc-500">{rows.length} with debt</span>}>
      {borrowers.isLoading && <p className="text-sm text-zinc-500">Scanning the vault&apos;s events…</p>}
      {borrowers.error && <p className="text-sm text-red-400">Could not read events: {describeError(borrowers.error)}</p>}
      {!borrowers.isLoading && rows.length === 0 && !borrowers.error && (
        <p className="text-sm text-zinc-500">No open positions yet.</p>
      )}
      {rows.length > 0 && (
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead className="text-left text-xs uppercase text-zinc-500">
              <tr>
                <th className="py-2 pr-3 font-medium">Borrower</th>
                <th className="py-2 pr-3 font-medium">Collateral</th>
                <th className="py-2 pr-3 font-medium">Debt</th>
                <th className="py-2 pr-3 font-medium">Health</th>
                <th className="py-2 font-medium" />
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => {
                const liquidatable = r.hf !== undefined && r.hf < WAD;
                return (
                  <tr key={r.user} className="border-t border-zinc-800">
                    <td className="py-2 pr-3 font-mono">
                      <a href={arbiscan.address(r.user)} target="_blank" rel="noreferrer" className="hover:text-emerald-400">
                        {shortAddress(r.user)}
                      </a>
                      {r.user === account && <span className="ml-2 text-xs text-emerald-400">you</span>}
                    </td>
                    <td className="py-2 pr-3">{formatToken(r.collateral)} ETH</td>
                    <td className="py-2 pr-3">{formatToken(r.debt, 2)} vUSD</td>
                    <td className={`py-2 pr-3 font-medium ${healthColor(r.hf)}`}>{formatHealthFactor(r.hf)}</td>
                    <td className="py-2 text-right">
                      {liquidatable && (
                        <button
                          type="button"
                          onClick={() => setSelected(r.user === selected ? undefined : r.user)}
                          className="rounded bg-red-500/20 px-2 py-1 text-xs font-medium text-red-300 hover:bg-red-500/30"
                        >
                          {r.user === selected ? "Close" : "Liquidate"}
                        </button>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
      {target && account && <LiquidateForm key={target.user} row={target} p={p} account={account} pos={pos} />}
      {target && !account && <p className="mt-3 text-sm text-zinc-400">Connect a wallet to liquidate.</p>}
      <p className="mt-4 text-xs text-zinc-500">
        Positions become liquidatable when the health factor drops below 1. A liquidator repays up to 50% of the debt
        with vUSD and receives the equivalent ETH plus a 5% bonus.
      </p>
    </Card>
  );
}

function LiquidateForm({ row, p, account, pos }: { row: Row; p: Protocol; account: Address; pos: Position }) {
  const limit = p.minDebt !== undefined && p.closeFactorBps ? maxCover(row.debt, p.minDebt, p.closeFactorBps) : 0n;
  const balance = pos.vusdBalance ?? 0n;
  const suggested = limit < balance ? limit : balance;
  const [input, setInput] = useState(toInputValue(suggested));
  const amount = parseAmount(input);

  const seized =
    amount && p.price !== undefined && p.bonusBps !== undefined ? seizedCollateral(amount, p.price, p.bonusBps, row.collateral) : undefined;
  const seizedUsd = seized !== undefined && p.price !== undefined ? collateralValue(seized, p.price) : undefined;

  const blocker =
    amount === undefined || amount === 0n
      ? "Enter the amount of vUSD to repay for this borrower."
      : p.price === undefined
        ? "The price is unavailable, so liquidations are paused."
        : amount > limit
          ? `At most ${formatToken(limit, 4)} vUSD can be covered in one transaction.`
          : amount > balance
            ? "Not enough vUSD in your wallet. Borrow vUSD first."
            : undefined;
  const sim = useSimulateContract({
    address: VAULT,
    abi: vaultAbi,
    functionName: "liquidate",
    args: [row.user, amount ?? 0n],
    account,
    query: { enabled: !blocker },
  });
  const write = useWriteContract();

  return (
    <div className="mt-4 space-y-3 rounded-lg border border-red-500/30 p-4">
      <div className="text-sm text-zinc-300">
        Liquidate <span className="font-mono">{shortAddress(row.user)}</span>
      </div>
      <AmountInput value={input} onChange={setInput} unit="vUSD" max={() => setInput(toInputValue(suggested))} />
      <Preview
        rows={[
          ["Max per transaction", `${formatToken(limit, 4)} vUSD`],
          ["You receive", `${formatToken(seized, 6)} ETH (${formatUsd(seizedUsd)})`],
          ["You pay", `${formatToken(amount, 4)} vUSD`],
        ]}
      />
      <TxButton
        label="Liquidate"
        write={write}
        send={sim.data ? () => write.mutate(sim.data.request) : undefined}
        blocker={blocker}
        simulating={sim.isLoading}
        simulationError={sim.error}
      />
    </div>
  );
}
