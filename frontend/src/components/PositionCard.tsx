"use client";

import type { Position } from "@/hooks/usePosition";
import type { Protocol } from "@/hooks/useProtocol";
import { formatHealthFactor, formatToken, formatUsd, healthColor } from "@/lib/format";
import { collateralValue, healthFactor, maxDebt } from "@/lib/math";
import { Card, Stat } from "./Card";

export function PositionCard({ pos, p }: { pos: Position; p: Protocol }) {
  const priced = p.price !== undefined && pos.collateral !== undefined;
  const value = priced ? collateralValue(pos.collateral!, p.price!) : undefined;
  const limit = priced && p.ltvBps ? maxDebt(pos.collateral!, p.price!, p.ltvBps) : undefined;
  const hf =
    priced && pos.debt !== undefined && p.thresholdBps
      ? healthFactor(pos.collateral!, pos.debt, p.price!, p.thresholdBps)
      : undefined;
  const available = limit !== undefined && pos.debt !== undefined ? (limit > pos.debt ? limit - pos.debt : 0n) : undefined;

  return (
    <Card title="Your position">
      <div className="grid grid-cols-2 gap-4 sm:grid-cols-3">
        <Stat label="Collateral" value={`${formatToken(pos.collateral)} ETH`} hint={formatUsd(value)} />
        <Stat label="Debt" value={`${formatToken(pos.debt, 4)} vUSD`} hint="Grows with interest" />
        <Stat
          label="Health factor"
          value={formatHealthFactor(hf)}
          valueClass={healthColor(hf)}
          hint="Liquidatable below 1.00"
        />
        <Stat label="Borrow limit" value={formatUsd(limit)} hint="50% of collateral value" />
        <Stat label="Available to borrow" value={`${formatToken(available, 2)} vUSD`} />
        <Stat
          label="Wallet"
          value={`${formatToken(pos.ethBalance)} ETH`}
          hint={`${formatToken(pos.vusdBalance, 4)} vUSD`}
        />
      </div>
    </Card>
  );
}
