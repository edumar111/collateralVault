"use client";

import { useState } from "react";
import type { Address } from "viem";
import { useReadContract, useSimulateContract, useWriteContract } from "wagmi";
import { erc20Abi, PSM, psmAbi, USDC, USDC_DECIMALS, VUSD, vaultUsdAbi } from "@/config/contracts";
import type { Position } from "@/hooks/usePosition";
import type { Psm } from "@/hooks/usePsm";
import { formatToken, parseAmount, toInputValue } from "@/lib/format";
import { AmountInput, Preview } from "./AmountInput";
import { Card } from "./Card";
import { TxButton } from "./TxButton";

const DIRECTIONS = ["Buy vUSD", "Sell vUSD"] as const;
type Direction = (typeof DIRECTIONS)[number];
type Props = { account: Address | undefined; pos: Position; psm: Psm };

const pct = (bps: number | undefined) => (bps === undefined ? "—" : `${bps / 100}%`);
const usdc = (v: bigint | undefined, digits = 2) => formatToken(v, digits, USDC_DECIMALS);

/** vUSD <-> USDC at 1:1 through the Peg Stability Module. */
export function SwapCard(props: Props) {
  const [dir, setDir] = useState<Direction>("Buy vUSD");
  const { psm } = props;
  return (
    <Card title="Swap" right={<span className="text-xs text-muted">vUSD ↔ USDC · 1:1 (PSM)</span>}>
      <div className="mb-4 grid grid-cols-2 gap-1 rounded-lg border border-line bg-inset p-1">
        {DIRECTIONS.map((d) => (
          <button
            key={d}
            type="button"
            onClick={() => setDir(d)}
            className={`rounded-md py-1.5 text-sm transition-colors ${dir === d ? "bg-chip font-medium text-heading shadow-sm" : "text-muted hover:text-fg"}`}
          >
            {d}
          </button>
        ))}
      </div>
      {dir === "Buy vUSD" ? <BuyForm {...props} /> : <SellForm {...props} />}
      <p className="mt-3 text-xs text-muted">
        Reserves: {formatToken(psm.vusdReserve, 2)} vUSD · {usdc(psm.usdcReserve)} USDC. Approvals are for the exact
        amount and only to the PSM.
      </p>
    </Card>
  );
}

function BuyForm({ account, psm }: Props) {
  const [input, setInput] = useState("");
  const amount = parseAmount(input, USDC_DECIMALS);
  const preview = useReadContract({
    address: PSM,
    abi: psmAbi,
    functionName: "previewBuyVusd",
    args: [amount ?? 0n],
    query: { enabled: Boolean(amount) },
  });
  const [out, fee] = preview.data ?? [undefined, undefined];
  const needsApproval = amount !== undefined && psm.usdcAllowance !== undefined && psm.usdcAllowance < amount;

  const blocker = !account
    ? "Connect your wallet on Arbitrum One to swap."
    : amount === undefined || amount === 0n
      ? "Enter the amount of USDC to pay."
      : psm.buyPaused
        ? "Buying vUSD is paused in the PSM."
        : psm.usdcBalance !== undefined && amount > psm.usdcBalance
          ? "Not enough USDC in your wallet."
          : out !== undefined && psm.vusdReserve !== undefined && out > psm.vusdReserve
            ? `The PSM only has ${formatToken(psm.vusdReserve, 2)} vUSD available.`
            : out === 0n
              ? "Amount too small."
              : undefined;

  const approveSim = useSimulateContract({
    address: USDC,
    abi: erc20Abi,
    functionName: "approve",
    args: [PSM, amount ?? 0n],
    account,
    query: { enabled: !blocker && needsApproval },
  });
  const swapSim = useSimulateContract({
    address: PSM,
    abi: psmAbi,
    functionName: "buyVusd",
    args: [amount ?? 0n, out ?? 0n, account ?? PSM],
    account,
    query: { enabled: !blocker && !needsApproval && out !== undefined },
  });
  const approve = useWriteContract();
  const swap = useWriteContract();

  return (
    <div className="space-y-3">
      <AmountInput
        value={input}
        onChange={setInput}
        unit="USDC"
        max={() => psm.usdcBalance !== undefined && setInput(toInputValue(psm.usdcBalance, USDC_DECIMALS))}
      />
      <Preview
        rows={[
          ["You receive", `${formatToken(out, 6)} vUSD`],
          ["Fee", `${formatToken(fee, 6)} vUSD (${pct(psm.buyFeeBps)})`],
          ["Your USDC", usdc(psm.usdcBalance, 6)],
        ]}
      />
      {needsApproval ? (
        <TxButton
          label={`Approve ${input} USDC`}
          write={approve}
          send={approveSim.data ? () => approve.mutate(approveSim.data.request) : undefined}
          blocker={blocker}
          simulating={approveSim.isLoading}
          simulationError={approveSim.error}
        />
      ) : (
        <TxButton
          label="Buy vUSD"
          write={swap}
          send={swapSim.data ? () => swap.mutate(swapSim.data.request) : undefined}
          blocker={blocker}
          simulating={swapSim.isLoading || preview.isLoading}
          simulationError={swapSim.error}
          onConfirmed={() => setInput("")}
        />
      )}
      {needsApproval && !blocker && (
        <p className="text-xs text-muted">Step 1 of 2: allow the PSM to take exactly this USDC, then swap.</p>
      )}
    </div>
  );
}

function SellForm({ account, pos, psm }: Props) {
  const [input, setInput] = useState("");
  const amount = parseAmount(input);
  const preview = useReadContract({
    address: PSM,
    abi: psmAbi,
    functionName: "previewSellVusd",
    args: [amount ?? 0n],
    query: { enabled: Boolean(amount) },
  });
  const [out, fee] = preview.data ?? [undefined, undefined];
  const needsApproval = amount !== undefined && psm.vusdAllowance !== undefined && psm.vusdAllowance < amount;

  const blocker = !account
    ? "Connect your wallet on Arbitrum One to swap."
    : amount === undefined || amount === 0n
      ? "Enter the amount of vUSD to sell."
      : psm.sellPaused
        ? "Selling vUSD is paused in the PSM."
        : pos.vusdBalance !== undefined && amount > pos.vusdBalance
          ? "Not enough vUSD in your wallet."
          : psm.sellCapacity !== undefined && amount > psm.sellCapacity
            ? `Daily limit: the PSM can buy ${formatToken(psm.sellCapacity, 2)} more vUSD today.`
            : out !== undefined && psm.usdcReserve !== undefined && out > psm.usdcReserve
              ? `The PSM only has ${usdc(psm.usdcReserve)} USDC available.`
              : out === 0n
                ? "Amount too small: worth less than 0.000001 USDC."
                : undefined;

  const approveSim = useSimulateContract({
    address: VUSD,
    abi: vaultUsdAbi,
    functionName: "approve",
    args: [PSM, amount ?? 0n],
    account,
    query: { enabled: !blocker && needsApproval },
  });
  const swapSim = useSimulateContract({
    address: PSM,
    abi: psmAbi,
    functionName: "sellVusd",
    args: [amount ?? 0n, out ?? 0n, account ?? PSM],
    account,
    query: { enabled: !blocker && !needsApproval && out !== undefined },
  });
  const approve = useWriteContract();
  const swap = useWriteContract();

  return (
    <div className="space-y-3">
      <AmountInput
        value={input}
        onChange={setInput}
        unit="vUSD"
        max={() => pos.vusdBalance !== undefined && setInput(toInputValue(pos.vusdBalance))}
      />
      <Preview
        rows={[
          ["You receive", `${usdc(out, 6)} USDC`],
          ["Fee", `${formatToken(fee, 6)} vUSD (${pct(psm.sellFeeBps)})`],
          ["PSM can buy today", `${formatToken(psm.sellCapacity, 2)} of ${formatToken(psm.dailySellLimit, 0)} vUSD`],
          ["Your vUSD", formatToken(pos.vusdBalance, 6)],
        ]}
      />
      {needsApproval ? (
        <TxButton
          label={`Approve ${input} vUSD`}
          write={approve}
          send={approveSim.data ? () => approve.mutate(approveSim.data.request) : undefined}
          blocker={blocker}
          simulating={approveSim.isLoading}
          simulationError={approveSim.error}
        />
      ) : (
        <TxButton
          label="Sell vUSD"
          write={swap}
          send={swapSim.data ? () => swap.mutate(swapSim.data.request) : undefined}
          blocker={blocker}
          simulating={swapSim.isLoading || preview.isLoading}
          simulationError={swapSim.error}
          onConfirmed={() => setInput("")}
        />
      )}
      {needsApproval && !blocker && (
        <p className="text-xs text-muted">Step 1 of 2: allow the PSM to take exactly this vUSD, then swap.</p>
      )}
    </div>
  );
}
