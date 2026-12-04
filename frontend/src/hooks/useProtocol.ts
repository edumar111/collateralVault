"use client";

import { useReadContracts } from "wagmi";
import { VAULT, vaultAbi } from "@/config/contracts";

const vault = { address: VAULT, abi: vaultAbi } as const;

/** Protocol-wide state. The price read can fail (stale oracle, sequencer down): see priceError. */
export function useProtocol() {
  const { data, isLoading, refetch } = useReadContracts({
    allowFailure: true,
    contracts: [
      { ...vault, functionName: "getEthPrice" },
      { ...vault, functionName: "totalDebt" },
      { ...vault, functionName: "debtCeiling" },
      { ...vault, functionName: "stabilityFeeBps" },
      { ...vault, functionName: "paused" },
      { ...vault, functionName: "LTV_BPS" },
      { ...vault, functionName: "LIQUIDATION_THRESHOLD_BPS" },
      { ...vault, functionName: "LIQUIDATION_BONUS_BPS" },
      { ...vault, functionName: "CLOSE_FACTOR_BPS" },
      { ...vault, functionName: "MIN_DEBT" },
      { ...vault, functionName: "ROUNDING_TOLERANCE" },
      { ...vault, functionName: "owner" },
      { ...vault, functionName: "guardian" },
    ],
    query: { refetchInterval: 15_000 },
  });

  const r = data ?? [];
  const ok = <T,>(i: number) => (r[i]?.status === "success" ? (r[i].result as T) : undefined);

  return {
    isLoading,
    refetch,
    price: ok<bigint>(0),
    priceError: r[0]?.status === "failure" ? r[0].error : undefined,
    totalDebt: ok<bigint>(1),
    debtCeiling: ok<bigint>(2),
    stabilityFeeBps: ok<number>(3),
    paused: ok<boolean>(4),
    ltvBps: ok<bigint>(5),
    thresholdBps: ok<bigint>(6),
    bonusBps: ok<bigint>(7),
    closeFactorBps: ok<bigint>(8),
    minDebt: ok<bigint>(9),
    roundingTolerance: ok<bigint>(10),
    owner: ok<`0x${string}`>(11),
    guardian: ok<`0x${string}`>(12),
  };
}

export type Protocol = ReturnType<typeof useProtocol>;
