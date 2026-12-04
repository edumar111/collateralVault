import type { Address } from "viem";
import { arbitrum } from "wagmi/chains";
import {
  chainlinkOracleAbi,
  chainlinkOracleAddress,
  collateralVaultAbi,
  collateralVaultAddress,
  vaultUsdAbi,
  vaultUsdAddress,
} from "@/generated";
import deployment from "./deployment.json";

export const CHAIN = arbitrum;
export const VAULT: Address = collateralVaultAddress[arbitrum.id];
export const VUSD: Address = vaultUsdAddress[arbitrum.id];
export const ORACLE: Address = chainlinkOracleAddress[arbitrum.id];
export const OWNER_SAFE = deployment.owner as Address;
/** Receives interest; covers a closing borrower's missing vUSD in exchange for collateral. */
export const TREASURY = deployment.treasury as Address;

/** Arbitrum (L2) block of the deployment: where to start reading the vault's events. */
export const DEPLOY_BLOCK = BigInt(deployment.l2BlockNumber);

type ErrorItem<T extends readonly { type: string }[]> = Extract<T[number], { type: "error" }>;
const errorsOf = <T extends readonly { type: string }[]>(abi: T) =>
  abi.filter((item): item is ErrorItem<T> => item.type === "error");

/**
 * The vault's ABI plus the custom errors of the contracts it calls. When the oracle or vUSD
 * reverts, the revert data carries *their* error, so it must be in the ABI to be decoded.
 */
export const vaultAbi = [
  ...collateralVaultAbi,
  ...errorsOf(chainlinkOracleAbi),
  ...errorsOf(vaultUsdAbi),
] as const;

export { vaultUsdAbi };

export const arbiscan = {
  address: (a: string) => `${CHAIN.blockExplorers.default.url}/address/${a}`,
  tx: (h: string) => `${CHAIN.blockExplorers.default.url}/tx/${h}`,
};
