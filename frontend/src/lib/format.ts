import { formatUnits, parseUnits } from "viem";
import { MAX_UINT256 } from "./math";

export function formatToken(value: bigint | undefined, digits = 4, decimals = 18) {
  if (value === undefined) return "—";
  const n = Number(formatUnits(value, decimals));
  return n.toLocaleString("en-US", { maximumFractionDigits: digits });
}

export function formatUsd(value: bigint | undefined, digits = 2) {
  if (value === undefined) return "—";
  const n = Number(formatUnits(value, 18));
  return n.toLocaleString("en-US", { style: "currency", currency: "USD", maximumFractionDigits: digits });
}

export function formatHealthFactor(hf: bigint | undefined) {
  if (hf === undefined) return "—";
  if (hf === MAX_UINT256) return "∞";
  return Number(formatUnits(hf, 18)).toLocaleString("en-US", { maximumFractionDigits: 2 });
}

/** Tailwind text color for a health factor. */
export function healthColor(hf: bigint | undefined) {
  if (hf === undefined) return "text-zinc-400";
  if (hf < 10n ** 18n) return "text-red-400";
  if (hf < 11n * 10n ** 17n) return "text-orange-400";
  if (hf < 15n * 10n ** 17n) return "text-yellow-300";
  return "text-emerald-400";
}

export const shortAddress = (a: string) => `${a.slice(0, 6)}…${a.slice(-4)}`;

/** Parses a user-typed decimal amount; undefined if empty or invalid. */
export function parseAmount(input: string, decimals = 18): bigint | undefined {
  const s = input.trim();
  if (!s || !/^\d*\.?\d*$/.test(s) || s === ".") return undefined;
  try {
    return parseUnits(s, decimals);
  } catch {
    return undefined;
  }
}

/** Formats a bigint amount for an input field, without grouping separators. */
export const toInputValue = (value: bigint, decimals = 18) => formatUnits(value, decimals);
