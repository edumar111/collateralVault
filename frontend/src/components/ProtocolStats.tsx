"use client";

import { arbiscan, ORACLE, VAULT, VUSD } from "@/config/contracts";
import type { Protocol } from "@/hooks/useProtocol";
import { describeError } from "@/lib/errors";
import { formatToken, formatUsd, shortAddress } from "@/lib/format";
import { Card, Stat } from "./Card";

const pct = (bps: bigint | number | undefined) => (bps === undefined ? "—" : `${Number(bps) / 100}%`);

export function ProtocolStats({ p }: { p: Protocol }) {
  const used =
    p.totalDebt !== undefined && p.debtCeiling ? Number((p.totalDebt * 10_000n) / p.debtCeiling) / 100 : undefined;

  return (
    <Card
      title="Protocol"
      right={
        p.paused ? (
          <span className="rounded-full bg-warning-surface px-3 py-1 text-xs font-medium text-warning ring-1 ring-warning-line ring-inset">Paused</span>
        ) : (
          <span className="rounded-full bg-success-surface px-3 py-1 text-xs font-medium text-success ring-1 ring-success-line ring-inset">Live</span>
        )
      }
    >
      <div className="grid grid-cols-2 gap-4 sm:grid-cols-3">
        <Stat
          label="ETH price (Chainlink)"
          value={p.price !== undefined ? formatUsd(p.price) : "Unavailable"}
          hint={p.priceError ? describeError(p.priceError) : undefined}
          valueClass={p.price === undefined && !p.isLoading ? "text-alert" : undefined}
        />
        <Stat
          label="Total debt"
          value={`${formatToken(p.totalDebt, 2)} vUSD`}
          hint={`of ${formatToken(p.debtCeiling, 0)} ceiling${used !== undefined ? ` (${used.toFixed(1)}%)` : ""}`}
        />
        <Stat label="Interest (stability fee)" value={`${pct(p.stabilityFeeBps)} / year`} />
        <Stat label="Max loan-to-value" value={pct(p.ltvBps)} />
        <Stat label="Liquidation threshold" value={pct(p.thresholdBps)} hint={`Bonus ${pct(p.bonusBps)}`} />
        <Stat label="Minimum debt" value={`${formatToken(p.minDebt, 0)} vUSD`} />
      </div>
      <div className="mt-5 flex flex-wrap gap-x-5 gap-y-1 text-xs text-muted">
        {[
          ["Vault", VAULT],
          ["vUSD", VUSD],
          ["Oracle", ORACLE],
          ["Admin (Safe)", p.owner],
        ].map(([label, addr]) =>
          addr ? (
            <a key={label} className="hover:text-link" href={arbiscan.address(addr)} target="_blank" rel="noreferrer">
              {label}: <span className="font-mono">{shortAddress(addr)}</span>
            </a>
          ) : null,
        )}
      </div>
    </Card>
  );
}
