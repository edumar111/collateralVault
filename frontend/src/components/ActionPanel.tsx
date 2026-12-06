"use client";

import { useState } from "react";
import type { Address } from "viem";
import { useSimulateContract, useWriteContract } from "wagmi";
import { VAULT, vaultAbi } from "@/config/contracts";
import type { Position } from "@/hooks/usePosition";
import type { Protocol } from "@/hooks/useProtocol";
import { formatHealthFactor, formatToken, healthColor, parseAmount, toInputValue } from "@/lib/format";
import { ethForVusd, healthFactor, MAX_UINT256, maxDebt, pendingInterest, requiredCollateral } from "@/lib/math";
import { AmountInput, Preview } from "./AmountInput";
import { Card } from "./Card";
import { TxButton } from "./TxButton";

const TABS = ["Deposit", "Withdraw", "Borrow", "Repay"] as const;
type Tab = (typeof TABS)[number];
type Props = { account: Address; pos: Position; p: Protocol };

const GAS_BUFFER = 2n * 10n ** 14n; // 0.0002 ETH kept for gas when using "Max"

function Hf({ value }: { value: bigint | undefined }) {
  return <span className={healthColor(value)}>{formatHealthFactor(value)}</span>;
}

/** Health factor before -> after, using the vault's own formula. */
function hfAfter(p: Protocol, collateral: bigint | undefined, debt: bigint | undefined) {
  if (p.price === undefined || !p.thresholdBps || collateral === undefined || debt === undefined) return undefined;
  return healthFactor(collateral, debt, p.price, p.thresholdBps);
}

export function ActionPanel(props: Props) {
  const [tab, setTab] = useState<Tab>("Deposit");
  return (
    <Card title="Manage">
      <div className="mb-4 grid grid-cols-4 gap-1 rounded-lg border border-line bg-inset p-1">
        {TABS.map((t) => (
          <button
            key={t}
            type="button"
            onClick={() => setTab(t)}
            className={`rounded-md py-1.5 text-sm transition-colors ${tab === t ? "bg-chip font-medium text-heading shadow-sm" : "text-muted hover:text-fg"}`}
          >
            {t}
          </button>
        ))}
      </div>
      {tab === "Deposit" && <DepositForm {...props} />}
      {tab === "Withdraw" && <WithdrawForm {...props} />}
      {tab === "Borrow" && <BorrowForm {...props} />}
      {tab === "Repay" && <RepayForm {...props} />}
    </Card>
  );
}

function DepositForm({ account, pos, p }: Props) {
  const [input, setInput] = useState("");
  const amount = parseAmount(input);
  const blocker =
    amount === undefined || amount === 0n
      ? "Enter the amount of ETH to deposit."
      : pos.ethBalance !== undefined && amount > pos.ethBalance
        ? "Not enough ETH in your wallet."
        : undefined;
  const sim = useSimulateContract({
    address: VAULT,
    abi: vaultAbi,
    functionName: "deposit",
    value: amount,
    account,
    query: { enabled: !blocker },
  });
  const write = useWriteContract();
  const newCollateral = pos.collateral !== undefined && amount ? pos.collateral + amount : pos.collateral;

  return (
    <div className="space-y-3">
      <AmountInput
        value={input}
        onChange={setInput}
        unit="ETH"
        max={() => pos.ethBalance !== undefined && setInput(toInputValue(pos.ethBalance > GAS_BUFFER ? pos.ethBalance - GAS_BUFFER : 0n))}
      />
      <Preview
        rows={[
          ["Collateral after", `${formatToken(newCollateral)} ETH`],
          ["Health factor", <><Hf value={hfAfter(p, pos.collateral, pos.debt)} /> → <Hf value={hfAfter(p, newCollateral, pos.debt)} /></>],
        ]}
      />
      <p className="text-xs text-muted">Deposits stay available while the vault is paused, so you can always defend a position.</p>
      <TxButton
        label="Deposit"
        write={write}
        send={sim.data ? () => write.mutate(sim.data.request) : undefined}
        blocker={blocker}
        simulating={sim.isLoading}
        simulationError={sim.error}
        onConfirmed={() => setInput("")}
      />
    </div>
  );
}

function WithdrawForm({ account, pos, p }: Props) {
  const [input, setInput] = useState("");
  const amount = parseAmount(input);
  const debt = pos.debt ?? 0n;
  const collateral = pos.collateral ?? 0n;
  const needed = p.price !== undefined && p.ltvBps ? requiredCollateral(debt, p.price, p.ltvBps) : undefined;
  const maxWithdraw = debt === 0n ? collateral : needed !== undefined ? (collateral > needed ? collateral - needed : 0n) : undefined;

  const blocker =
    amount === undefined || amount === 0n
      ? "Enter the amount of ETH to withdraw."
      : amount > collateral
        ? "That is more than your deposited collateral."
        : debt > 0n && p.paused
          ? "The vault is paused: repay your debt first to withdraw."
          : debt > 0n && p.price === undefined
            ? "The price is unavailable, so collateral backing debt cannot be withdrawn right now."
            : maxWithdraw !== undefined && amount > maxWithdraw
              ? "This would exceed the 50% loan-to-value limit. Repay some debt first."
              : undefined;
  const sim = useSimulateContract({
    address: VAULT,
    abi: vaultAbi,
    functionName: "withdraw",
    args: [amount ?? 0n],
    account,
    query: { enabled: !blocker },
  });
  const write = useWriteContract();
  const newCollateral = amount && amount <= collateral ? collateral - amount : collateral;

  return (
    <div className="space-y-3">
      <AmountInput value={input} onChange={setInput} unit="ETH" max={() => maxWithdraw !== undefined && setInput(toInputValue(maxWithdraw))} />
      <Preview
        rows={[
          ["Withdrawable now", `${formatToken(maxWithdraw)} ETH`],
          ["Health factor", <><Hf value={hfAfter(p, collateral, pos.debt)} /> → <Hf value={hfAfter(p, newCollateral, pos.debt)} /></>],
        ]}
      />
      <TxButton
        label="Withdraw"
        write={write}
        send={sim.data ? () => write.mutate(sim.data.request) : undefined}
        blocker={blocker}
        simulating={sim.isLoading}
        simulationError={sim.error}
        onConfirmed={() => setInput("")}
      />
    </div>
  );
}

function BorrowForm({ account, pos, p }: Props) {
  const [input, setInput] = useState("");
  const amount = parseAmount(input);
  const debt = pos.debt ?? 0n;
  const limit = p.price !== undefined && p.ltvBps && pos.collateral !== undefined ? maxDebt(pos.collateral, p.price, p.ltvBps) : undefined;
  const byLtv = limit !== undefined ? (limit > debt ? limit - debt : 0n) : undefined;
  const byCeiling = p.debtCeiling !== undefined && p.totalDebt !== undefined ? (p.debtCeiling > p.totalDebt ? p.debtCeiling - p.totalDebt : 0n) : undefined;
  // Keep a few wei of margin: the recorded debt rounds up.
  const room = byLtv !== undefined && byCeiling !== undefined ? (byLtv < byCeiling ? byLtv : byCeiling) : undefined;
  const safeMax = room !== undefined && room > 10n ? room - 10n : 0n;

  const blocker =
    amount === undefined || amount === 0n
      ? "Enter the amount of vUSD to borrow."
      : p.paused
        ? "The vault is paused: borrowing is disabled."
        : p.price === undefined
          ? "The price is unavailable, so borrowing is disabled right now."
          : p.minDebt !== undefined && debt + amount < p.minDebt
            ? `Your total debt must be at least ${formatToken(p.minDebt, 0)} vUSD.`
            : byCeiling !== undefined && amount > byCeiling
              ? "This would exceed the protocol's debt ceiling."
              : byLtv !== undefined && amount > byLtv
                ? "This would exceed your borrow limit (50% of your collateral value)."
                : undefined;
  const sim = useSimulateContract({
    address: VAULT,
    abi: vaultAbi,
    functionName: "borrow",
    args: [amount ?? 0n],
    account,
    query: { enabled: !blocker },
  });
  const write = useWriteContract();
  const newDebt = amount ? debt + amount : debt;

  return (
    <div className="space-y-3">
      <AmountInput value={input} onChange={setInput} unit="vUSD" max={() => setInput(toInputValue(safeMax))} />
      <Preview
        rows={[
          ["You can borrow", `${formatToken(room, 2)} vUSD`],
          ["Debt after", `${formatToken(newDebt, 4)} vUSD`],
          ["Health factor", <><Hf value={hfAfter(p, pos.collateral, debt)} /> → <Hf value={hfAfter(p, pos.collateral, newDebt)} /></>],
        ]}
      />
      <TxButton
        label="Borrow"
        write={write}
        send={sim.data ? () => write.mutate(sim.data.request) : undefined}
        blocker={blocker}
        simulating={sim.isLoading}
        simulationError={sim.error}
        onConfirmed={() => setInput("")}
      />
    </div>
  );
}

function RepayForm({ account, pos, p }: Props) {
  const [input, setInput] = useState("");
  const [all, setAll] = useState(false);
  const debt = pos.debt ?? 0n;
  const balance = pos.vusdBalance ?? 0n;
  const tolerance = p.roundingTolerance ?? 0n;
  const amount = all ? debt : parseAmount(input);
  const remaining = amount !== undefined && amount <= debt ? debt - amount : undefined;

  // "Repay all" when short of vUSD: the treasury covers the rest for collateral (vault v2).
  const shortfall = all && debt > balance ? debt - balance : 0n;
  const needsTreasury = shortfall > tolerance;
  const pending =
    p.totalDebt !== undefined && p.totalNormalizedDebt !== undefined && p.rateIndex !== undefined
      ? pendingInterest(p.totalDebt, p.totalNormalizedDebt, p.rateIndex)
      : 0n;
  const available = (p.treasuryVusd ?? 0n) + pending;
  const covered = needsTreasury ? (shortfall < available ? shortfall : available) : 0n;
  const ethCost = needsTreasury && p.price !== undefined ? ethForVusd(covered, p.price) : undefined;

  const blocker =
    debt === 0n
      ? "You have no debt to repay."
      : amount === undefined || amount === 0n
        ? "Enter the amount of vUSD to repay."
        : needsTreasury && shortfall - covered > tolerance
          ? `The treasury cannot cover the ${formatToken(shortfall - covered, 4)} vUSD you are missing. Buy it in the Swap panel, then repay.`
          : needsTreasury && p.price === undefined
            ? "The price is unavailable, so the treasury cannot cover your interest right now. Try again later or repay with your own vUSD."
            : needsTreasury && ethCost !== undefined && pos.collateral !== undefined && ethCost > pos.collateral
              ? "Your collateral is not enough to pay the treasury for the missing vUSD."
              : !all && amount > debt
                ? "That is more than you owe. Use “Repay all” to close the position."
                : !all && amount > balance
                  ? "Not enough vUSD in your wallet."
                  : !all && remaining !== undefined && remaining > tolerance && p.minDebt !== undefined && remaining < p.minDebt
                    ? `Leave either 0 or at least ${formatToken(p.minDebt, 0)} vUSD of debt. Use “Repay all” to close.`
                    : undefined;
  const sim = useSimulateContract({
    address: VAULT,
    abi: vaultAbi,
    functionName: "repay",
    args: [all ? MAX_UINT256 : (amount ?? 0n)],
    account,
    query: { enabled: !blocker },
  });
  const write = useWriteContract();
  const collateralAfter = pos.collateral !== undefined && ethCost !== undefined ? pos.collateral - ethCost : pos.collateral;

  const rows: [string, React.ReactNode][] = [
    ["Debt now", `${formatToken(debt, 4)} vUSD`],
    ["Your vUSD", `${formatToken(balance, 4)} vUSD`],
  ];
  if (needsTreasury) {
    rows.push(["Interest covered by treasury", `${formatToken(covered, 6)} vUSD`]);
    rows.push(["Paid from your collateral", `${formatToken(ethCost, 8)} ETH`]);
  }
  rows.push(["Debt after", all ? "0 vUSD" : `${formatToken(remaining, 4)} vUSD`]);
  rows.push([
    "Health factor",
    <>
      <Hf value={hfAfter(p, pos.collateral, debt)} /> → <Hf value={hfAfter(p, collateralAfter, all ? 0n : remaining)} />
    </>,
  ]);

  return (
    <div className="space-y-3">
      <AmountInput
        value={all ? toInputValue(debt) : input}
        onChange={(v) => {
          setAll(false);
          setInput(v);
        }}
        unit="vUSD"
        max={() => setAll(true)}
        maxLabel="Repay all"
      />
      <Preview rows={rows} />
      <p className="text-xs text-muted">
        No approval needed: the vault burns your vUSD directly. Interest is minted to the protocol treasury, so you
        usually hold less vUSD than you owe: with “Repay all”, the treasury covers the difference and is paid the same
        value in ETH from your collateral, at the Chainlink price.
      </p>
      <TxButton
        label={all ? "Repay all" : "Repay"}
        write={write}
        send={sim.data ? () => write.mutate(sim.data.request) : undefined}
        blocker={blocker}
        simulating={sim.isLoading}
        simulationError={sim.error}
        onConfirmed={() => {
          setInput("");
          setAll(false);
        }}
      />
    </div>
  );
}
