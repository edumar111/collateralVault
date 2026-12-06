"use client";

import { useState } from "react";
import type { Address } from "viem";
import { useReadContract, useSimulateContract, useWriteContract } from "wagmi";
import { STAKING, stakingAbi, VUSD, vaultUsdAbi } from "@/config/contracts";
import type { Position } from "@/hooks/usePosition";
import { useStakingHistory, type Staking } from "@/hooks/useStaking";
import { formatToken, parseAmount, toInputValue } from "@/lib/format";
import { AmountInput, Preview } from "./AmountInput";
import { Card, Stat } from "./Card";
import { TxButton } from "./TxButton";

const TABS = ["Stake", "Unstake"] as const;
type Tab = (typeof TABS)[number];
type Props = { account: Address | undefined; pos: Position; st: Staking };

function formatEnd(end: bigint | undefined, active: boolean) {
  if (end === undefined || end === 0n) return "No reward yet";
  if (!active) return "No active reward";
  return new Date(Number(end) * 1000).toLocaleString("en-US", { dateStyle: "medium", timeStyle: "short" });
}

/** Stake vUSD as svUSD (ERC-4626) and earn the interest borrowers pay. */
export function StakeCard(props: Props) {
  const [tab, setTab] = useState<Tab>("Stake");
  const [unstakeInput, setUnstakeInput] = useState("");
  const { account, st } = props;
  const history = useStakingHistory(account);

  // Earned = what the shares are worth + what was withdrawn - what was deposited.
  const deposited = history.data?.deposited;
  const withdrawn = history.data?.withdrawn;
  const value = st.value;
  const earned =
    value !== undefined && deposited !== undefined && withdrawn !== undefined
      ? value + withdrawn > deposited
        ? value + withdrawn - deposited
        : 0n
      : undefined;
  // Earnings still in the vault: the value above the principal still deposited.
  const principal = deposited !== undefined && withdrawn !== undefined ? (deposited > withdrawn ? deposited - withdrawn : 0n) : undefined;
  const claimable = value !== undefined && principal !== undefined ? (value > principal ? value - principal : 0n) : undefined;

  // rewardRate() is 0 once the current stream has ended.
  const active = st.rewardRate !== undefined && st.rewardRate > 0n;
  const apy = active && st.apyBps !== undefined ? `${(Number(st.apyBps) / 100).toFixed(2)}%` : "—";

  return (
    <Card title="Stake" right={<span className="text-xs text-muted">vUSD → svUSD · real yield</span>}>
      <div className="mb-4 grid grid-cols-2 gap-4 sm:grid-cols-3">
        <Stat label="Current APY" value={apy} hint={active ? "From the current reward stream" : "No active reward"} />
        <Stat label="Total staked" value={`${formatToken(st.totalAssets, 2)} vUSD`} />
        <Stat label="Reward period ends" value={<span className="text-sm">{formatEnd(st.rewardEnd, active)}</span>} />
        {account && (
          <>
            <Stat label="Your stake" value={`${formatToken(value, 4)} vUSD`} hint="Includes earnings" />
            <Stat label="Earned" value={`${formatToken(earned, 6)} vUSD`} hint="Since your first deposit" />
            <Stat label="Your vUSD" value={formatToken(props.pos.vusdBalance, 4)} hint="In your wallet" />
          </>
        )}
      </div>
      <div className="mb-4 grid grid-cols-2 gap-1 rounded-lg border border-line bg-inset p-1">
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
      {tab === "Stake" ? (
        <StakeForm {...props} />
      ) : (
        <UnstakeForm {...props} claimable={claimable} input={unstakeInput} setInput={setUnstakeInput} />
      )}
      <p className="mt-3 text-xs text-muted">
        No lock-up: withdraw any time, even if deposits are paused. Rewards are added by the treasury and released
        linearly, so svUSD keeps growing in value. Yield is not guaranteed.
      </p>
    </Card>
  );
}

function StakeForm({ account, pos, st }: Props) {
  const [input, setInput] = useState("");
  const amount = parseAmount(input);
  const preview = useReadContract({
    address: STAKING,
    abi: stakingAbi,
    functionName: "previewDeposit",
    args: [amount ?? 0n],
    query: { enabled: Boolean(amount) },
  });
  const shares = preview.data;
  const needsApproval = amount !== undefined && st.vusdAllowance !== undefined && st.vusdAllowance < amount;

  const blocker = !account
    ? "Connect your wallet on Arbitrum One to stake."
    : amount === undefined || amount === 0n
      ? "Enter the amount of vUSD to stake."
      : st.paused
        ? "New deposits are paused. Withdrawals keep working."
        : pos.vusdBalance !== undefined && amount > pos.vusdBalance
          ? "Not enough vUSD in your wallet."
          : shares === 0n
            ? "Amount too small."
            : undefined;

  const approveSim = useSimulateContract({
    address: VUSD,
    abi: vaultUsdAbi,
    functionName: "approve",
    args: [STAKING, amount ?? 0n],
    account,
    query: { enabled: !blocker && needsApproval },
  });
  const depositSim = useSimulateContract({
    address: STAKING,
    abi: stakingAbi,
    functionName: "deposit",
    args: [amount ?? 0n, account ?? STAKING],
    account,
    query: { enabled: !blocker && !needsApproval },
  });
  const approve = useWriteContract();
  const deposit = useWriteContract();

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
          ["You receive", `${formatToken(shares, 2, 24)} svUSD`],
          ["Worth now", `${input || "0"} vUSD`],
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
          label="Stake"
          write={deposit}
          send={depositSim.data ? () => deposit.mutate(depositSim.data.request) : undefined}
          blocker={blocker}
          simulating={depositSim.isLoading || preview.isLoading}
          simulationError={depositSim.error}
          onConfirmed={() => setInput("")}
        />
      )}
      {needsApproval && !blocker && (
        <p className="text-xs text-muted">Step 1 of 2: allow the staking vault to take exactly this vUSD, then stake.</p>
      )}
    </div>
  );
}

function UnstakeForm({
  account,
  st,
  claimable,
  input,
  setInput,
}: Props & { claimable: bigint | undefined; input: string; setInput: (v: string) => void }) {
  const [all, setAll] = useState(false);
  const shares = st.shares ?? 0n;
  const value = st.value ?? 0n;
  const amount = all ? value : parseAmount(input);

  const blocker = !account
    ? "Connect your wallet on Arbitrum One to unstake."
    : shares === 0n
      ? "You have nothing staked."
      : amount === undefined || amount === 0n
        ? "Enter the amount of vUSD to withdraw."
        : !all && amount > value
          ? "That is more than your stake is worth. Use “All” to withdraw everything."
          : undefined;

  // "All" redeems every share (no dust left); otherwise withdraw an exact vUSD amount.
  const redeemSim = useSimulateContract({
    address: STAKING,
    abi: stakingAbi,
    functionName: "redeem",
    args: [shares, account ?? STAKING, account ?? STAKING],
    account,
    query: { enabled: !blocker && all },
  });
  const withdrawSim = useSimulateContract({
    address: STAKING,
    abi: stakingAbi,
    functionName: "withdraw",
    args: [amount ?? 0n, account ?? STAKING, account ?? STAKING],
    account,
    query: { enabled: !blocker && !all },
  });
  const sim = all ? redeemSim : withdrawSim;
  const write = useWriteContract();
  const send = all
    ? redeemSim.data
      ? () => write.mutate(redeemSim.data.request)
      : undefined
    : withdrawSim.data
      ? () => write.mutate(withdrawSim.data.request)
      : undefined;

  return (
    <div className="space-y-3">
      <AmountInput
        value={all ? toInputValue(value) : input}
        onChange={(v) => {
          setAll(false);
          setInput(v);
        }}
        unit="vUSD"
        max={() => setAll(true)}
        maxLabel="All"
      />
      {claimable !== undefined && claimable > 0n && (
        <button
          type="button"
          onClick={() => {
            setAll(false);
            setInput(toInputValue(claimable));
          }}
          className="text-xs text-link hover:underline"
        >
          Only my earnings ({formatToken(claimable, 6)} vUSD)
        </button>
      )}
      <Preview
        rows={[
          ["Your stake", `${formatToken(value, 6)} vUSD`],
          ["You receive", `${formatToken(amount, 6)} vUSD`],
          ["Stake after", `${all ? "0" : formatToken(amount !== undefined && amount <= value ? value - amount : undefined, 6)} vUSD`],
        ]}
      />
      <TxButton
        label={all ? "Withdraw all" : "Withdraw"}
        write={write}
        send={send}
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
