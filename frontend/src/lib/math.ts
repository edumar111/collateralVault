// Client-side mirror of the vault's math (src/CollateralVault.sol), used to preview the
// effect of an action before sending it. The contract remains the source of truth.

export const WAD = 10n ** 18n;
export const BPS = 10_000n;
export const MAX_UINT256 = 2n ** 256n - 1n;

/** USD value (WAD) of `collateral` wei at `price` (WAD), rounded down. */
export const collateralValue = (collateral: bigint, price: bigint) => (collateral * price) / WAD;

/** Max total debt allowed under the LTV, rounded down. */
export const maxDebt = (collateral: bigint, price: bigint, ltvBps: bigint) =>
  (collateralValue(collateral, price) * ltvBps) / BPS;

/** Health factor (WAD); MAX_UINT256 when there is no debt. Liquidatable below 1e18. */
export function healthFactor(collateral: bigint, debt: bigint, price: bigint, thresholdBps: bigint) {
  if (debt === 0n) return MAX_UINT256;
  return (collateralValue(collateral, price) * thresholdBps * WAD) / (BPS * debt);
}

/** Collateral (wei) that must stay deposited to back `debt` under the LTV, rounded up. */
export function requiredCollateral(debt: bigint, price: bigint, ltvBps: bigint) {
  if (debt === 0n) return 0n;
  const numerator = debt * BPS * WAD;
  const denominator = ltvBps * price;
  return (numerator + denominator - 1n) / denominator;
}

/** ETH (wei) the treasury is paid for covering `vusd`, rounded up (as the vault does). */
export const ethForVusd = (vusd: bigint, price: bigint) => (vusd * WAD + price - 1n) / price;

const RAY = 10n ** 27n;

/** Interest accrued since the last accrual: minted to the treasury at the start of the next repay. */
export function pendingInterest(totalDebt: bigint, totalNormalizedDebt: bigint, rateIndex: bigint) {
  const accrued = (totalNormalizedDebt * rateIndex + RAY - 1n) / RAY;
  return totalDebt > accrued ? totalDebt - accrued : 0n;
}

/** Max vUSD a liquidator can cover in one call (close factor, or all of a small debt). */
export function maxCover(debt: bigint, minDebt: bigint, closeFactorBps: bigint) {
  return debt < 2n * minDebt ? debt : (debt * closeFactorBps) / BPS;
}

/** ETH (wei) a liquidator receives for covering `cover` vUSD, capped at the collateral. */
export function seizedCollateral(cover: bigint, price: bigint, bonusBps: bigint, collateral: bigint) {
  const seized = (cover * (BPS + bonusBps) * WAD) / (BPS * price);
  return seized > collateral ? collateral : seized;
}
