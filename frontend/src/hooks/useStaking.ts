"use client";

import { useQuery } from "@tanstack/react-query";
import { getAbiItem, type Address } from "viem";
import { usePublicClient, useReadContracts } from "wagmi";
import { STAKING, STAKING_DEPLOY_BLOCK, stakingAbi, VUSD, vaultUsdAbi } from "@/config/contracts";

const vault = { address: STAKING, abi: stakingAbi } as const;
const ZERO = "0x0000000000000000000000000000000000000000";
const SECONDS_PER_YEAR = 31_536_000n;

const depositEvent = getAbiItem({ abi: stakingAbi, name: "Deposit" });
const withdrawEvent = getAbiItem({ abi: stakingAbi, name: "Withdraw" });
const INITIAL_CHUNK = 2_000_000n;
const MIN_CHUNK = 10_000n;

/** Staking vault state, the user's shares and their value, and the current reward stream. */
export function useStaking(user: Address | undefined) {
  const account = user ?? ZERO;
  const { data, isLoading } = useReadContracts({
    allowFailure: true,
    contracts: [
      { ...vault, functionName: "totalAssets" },
      { ...vault, functionName: "totalSupply" },
      { ...vault, functionName: "rewardRate" },
      { ...vault, functionName: "rewardEnd" },
      { ...vault, functionName: "paused" },
      { ...vault, functionName: "balanceOf", args: [account] },
      { ...vault, functionName: "maxWithdraw", args: [account] },
      { address: VUSD, abi: vaultUsdAbi, functionName: "allowance", args: [account, STAKING] },
      { ...vault, functionName: "rewardPeriod" },
    ],
    query: { refetchInterval: 15_000 },
  });

  const r = data ?? [];
  const ok = <T,>(i: number) => (r[i]?.status === "success" ? (r[i].result as T) : undefined);
  const mine = <T,>(i: number) => (user ? ok<T>(i) : undefined);
  const totalAssets = ok<bigint>(0);
  const rewardRate = ok<bigint>(2);

  return {
    isLoading,
    totalAssets,
    totalSupply: ok<bigint>(1),
    rewardRate,
    rewardEnd: ok<bigint>(3),
    paused: ok<boolean>(4),
    shares: mine<bigint>(5),
    /** vUSD the user's shares are worth now (maxWithdraw: what they can take out). */
    value: mine<bigint>(6),
    vusdAllowance: mine<bigint>(7),
    rewardPeriod: ok<bigint>(8),
    /** Annualized rate of the current reward stream, in basis points (0 when none is active). */
    apyBps:
      totalAssets !== undefined && rewardRate !== undefined && totalAssets > 0n
        ? (rewardRate * SECONDS_PER_YEAR * 10_000n) / totalAssets
        : undefined,
  };
}

export type Staking = ReturnType<typeof useStaking>;

/**
 * vUSD the user deposited and withdrew, read from the vault's Deposit and Withdraw events.
 * svUSD is transferable: shares received by transfer are not counted as deposits.
 */
export function useStakingHistory(user: Address | undefined) {
  const client = usePublicClient();
  return useQuery({
    queryKey: ["staking-history", STAKING, user],
    enabled: Boolean(client && user),
    staleTime: 30_000,
    refetchInterval: 60_000,
    queryFn: async () => {
      let deposited = 0n;
      let withdrawn = 0n;
      if (!client || !user) return { deposited, withdrawn };
      const latest = await client.getBlockNumber();
      let from = STAKING_DEPLOY_BLOCK;
      let chunk = INITIAL_CHUNK;
      while (from <= latest) {
        const to = from + chunk - 1n > latest ? latest : from + chunk - 1n;
        try {
          const [deps, wds] = await Promise.all([
            client.getLogs({ address: STAKING, event: depositEvent, args: { owner: user }, fromBlock: from, toBlock: to }),
            client.getLogs({ address: STAKING, event: withdrawEvent, args: { owner: user }, fromBlock: from, toBlock: to }),
          ]);
          for (const l of deps) deposited += l.args.assets ?? 0n;
          for (const l of wds) withdrawn += l.args.assets ?? 0n;
          from = to + 1n;
        } catch (error) {
          if (chunk <= MIN_CHUNK) throw error;
          chunk /= 4n;
        }
      }
      return { deposited, withdrawn };
    },
  });
}
