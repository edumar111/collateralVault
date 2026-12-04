"use client";

import { useQuery } from "@tanstack/react-query";
import { getAbiItem, type Address } from "viem";
import { usePublicClient } from "wagmi";
import { DEPLOY_BLOCK, VAULT, vaultAbi } from "@/config/contracts";

const borrowedEvent = getAbiItem({ abi: vaultAbi, name: "Borrowed" });
const INITIAL_CHUNK = 2_000_000n;
const MIN_CHUNK = 10_000n;

/**
 * Every address that has ever borrowed, read from the vault's Borrowed events since the
 * deployment block. Block ranges shrink automatically if the RPC rejects a large one.
 */
export function useBorrowers() {
  const client = usePublicClient();

  return useQuery({
    queryKey: ["borrowers", VAULT],
    enabled: Boolean(client),
    staleTime: 60_000,
    refetchInterval: 60_000,
    queryFn: async () => {
      if (!client) return [] as Address[];
      const latest = await client.getBlockNumber();
      const users = new Set<Address>();
      let from = DEPLOY_BLOCK;
      let chunk = INITIAL_CHUNK;
      while (from <= latest) {
        const to = from + chunk - 1n > latest ? latest : from + chunk - 1n;
        try {
          const logs = await client.getLogs({ address: VAULT, event: borrowedEvent, fromBlock: from, toBlock: to });
          for (const log of logs) if (log.args.user) users.add(log.args.user);
          from = to + 1n;
        } catch (error) {
          if (chunk <= MIN_CHUNK) throw error;
          chunk /= 4n;
        }
      }
      return [...users];
    },
  });
}
