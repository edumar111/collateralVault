"use client";

import type { Address } from "viem";
import { useBalance, useReadContracts } from "wagmi";
import { VAULT, VUSD, vaultAbi, vaultUsdAbi } from "@/config/contracts";

/** The connected user's position and balances. */
export function usePosition(user: Address | undefined) {
  const enabled = Boolean(user);
  const account = user ?? "0x0000000000000000000000000000000000000000";

  const { data, isLoading } = useReadContracts({
    allowFailure: true,
    contracts: [
      { address: VAULT, abi: vaultAbi, functionName: "collateralOf", args: [account] },
      { address: VAULT, abi: vaultAbi, functionName: "debtOf", args: [account] },
      { address: VUSD, abi: vaultUsdAbi, functionName: "balanceOf", args: [account] },
    ],
    query: { enabled, refetchInterval: 15_000 },
  });
  const eth = useBalance({ address: user, query: { enabled, refetchInterval: 15_000 } });

  const r = data ?? [];
  const ok = (i: number) => (r[i]?.status === "success" ? (r[i].result as bigint) : undefined);

  return {
    isLoading,
    collateral: ok(0),
    debt: ok(1),
    vusdBalance: ok(2),
    ethBalance: eth.data?.value,
  };
}

export type Position = ReturnType<typeof usePosition>;
