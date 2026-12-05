import { erc20Abi, type Address } from "viem";
import { arbitrum } from "wagmi/chains";
import {
  chainlinkOracleAbi,
  chainlinkOracleAddress,
  collateralVaultAbi,
  collateralVaultAddress,
  savingsVusdAbi,
  savingsVusdAddress,
  vaultUsdAbi,
  vaultUsdAddress,
  vusdPsmAbi,
  vusdPsmAddress,
} from "@/generated";
import deployment from "./deployment.json";
import psmDeployment from "./psm.json";
import stakingDeployment from "./staking.json";

export const CHAIN = arbitrum;
export const VAULT: Address = collateralVaultAddress[arbitrum.id];
export const VUSD: Address = vaultUsdAddress[arbitrum.id];
export const ORACLE: Address = chainlinkOracleAddress[arbitrum.id];
export const OWNER_SAFE = deployment.owner as Address;
/** Receives interest; covers a closing borrower's missing vUSD in exchange for collateral. */
export const TREASURY = deployment.treasury as Address;

/** Arbitrum (L2) block of the deployment: where to start reading the vault's events. */
export const DEPLOY_BLOCK = BigInt(deployment.l2BlockNumber);

/** svUSD staking vault (ERC-4626), github.com/edumar111/vusd-staking-vault. */
export const STAKING: Address = savingsVusdAddress[arbitrum.id];
export const STAKING_DEPLOY_BLOCK = BigInt(stakingDeployment.l2BlockNumber);
/** vUSD <-> USDC Peg Stability Module, github.com/edumar111/vusd-psm-swap. */
export const PSM: Address = vusdPsmAddress[arbitrum.id];
/** The PSM's reference stablecoin: native USDC on Arbitrum One (6 decimals). */
export const USDC = psmDeployment.gem as Address;
export const USDC_DECIMALS = 6;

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

export { vaultUsdAbi, erc20Abi };

/** The staking vault's ABI plus vUSD's errors (a failed vUSD transfer reverts with them). */
export const stakingAbi = [...savingsVusdAbi, ...errorsOf(vaultUsdAbi)] as const;
/** The PSM's ABI plus vUSD's errors. USDC reverts with plain strings. */
export const psmAbi = [...vusdPsmAbi, ...errorsOf(vaultUsdAbi)] as const;

export const arbiscan = {
  address: (a: string) => `${CHAIN.blockExplorers.default.url}/address/${a}`,
  tx: (h: string) => `${CHAIN.blockExplorers.default.url}/tx/${h}`,
};
