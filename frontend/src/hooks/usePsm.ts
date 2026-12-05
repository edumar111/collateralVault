"use client";

import type { Address } from "viem";
import { useReadContracts } from "wagmi";
import { erc20Abi, PSM, psmAbi, USDC, VUSD, vaultUsdAbi } from "@/config/contracts";

const psm = { address: PSM, abi: psmAbi } as const;
const ZERO = "0x0000000000000000000000000000000000000000";

/** PSM state (reserves, fees, pauses, daily capacity) and the user's balances and allowances. */
export function usePsm(user: Address | undefined) {
  const account = user ?? ZERO;
  const { data, isLoading } = useReadContracts({
    allowFailure: true,
    contracts: [
      { address: VUSD, abi: vaultUsdAbi, functionName: "balanceOf", args: [PSM] },
      { address: USDC, abi: erc20Abi, functionName: "balanceOf", args: [PSM] },
      { ...psm, functionName: "buyFeeBps" },
      { ...psm, functionName: "sellFeeBps" },
      { ...psm, functionName: "buyPaused" },
      { ...psm, functionName: "sellPaused" },
      { ...psm, functionName: "sellCapacityToday" },
      { ...psm, functionName: "dailySellLimit" },
      { address: USDC, abi: erc20Abi, functionName: "balanceOf", args: [account] },
      { address: USDC, abi: erc20Abi, functionName: "allowance", args: [account, PSM] },
      { address: VUSD, abi: vaultUsdAbi, functionName: "allowance", args: [account, PSM] },
    ],
    query: { refetchInterval: 15_000 },
  });

  const r = data ?? [];
  const ok = <T,>(i: number) => (r[i]?.status === "success" ? (r[i].result as T) : undefined);
  const mine = <T,>(i: number) => (user ? ok<T>(i) : undefined);

  return {
    isLoading,
    vusdReserve: ok<bigint>(0),
    usdcReserve: ok<bigint>(1),
    buyFeeBps: ok<number>(2),
    sellFeeBps: ok<number>(3),
    buyPaused: ok<boolean>(4),
    sellPaused: ok<boolean>(5),
    sellCapacity: ok<bigint>(6),
    dailySellLimit: ok<bigint>(7),
    usdcBalance: mine<bigint>(8),
    usdcAllowance: mine<bigint>(9),
    vusdAllowance: mine<bigint>(10),
  };
}

export type Psm = ReturnType<typeof usePsm>;
