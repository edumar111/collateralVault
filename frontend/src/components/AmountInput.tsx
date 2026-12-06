"use client";

export function AmountInput({
  value,
  onChange,
  unit,
  max,
  maxLabel = "Max",
}: {
  value: string;
  onChange: (v: string) => void;
  unit: string;
  max?: () => void;
  maxLabel?: string;
}) {
  return (
    <div className="flex items-center gap-2 rounded-lg border border-input bg-card px-3 py-2 transition-shadow focus-within:border-primary focus-within:ring-3 focus-within:ring-ring">
      <input
        inputMode="decimal"
        placeholder="0.0"
        value={value}
        onChange={(e) => onChange(e.target.value.replace(",", "."))}
        className="w-full bg-transparent text-lg text-fg tabular-nums outline-none placeholder:text-muted"
      />
      <span className="text-sm text-muted">{unit}</span>
      {max && (
        <button type="button" onClick={max} className="rounded-md border border-link px-2 py-1 text-xs font-medium text-link hover:bg-ghost">
          {maxLabel}
        </button>
      )}
    </div>
  );
}

export function Preview({ rows }: { rows: [string, React.ReactNode][] }) {
  return (
    <dl className="space-y-1 rounded-lg border border-line bg-inset p-3 text-sm">
      {rows.map(([k, v]) => (
        <div key={k} className="flex justify-between gap-4">
          <dt className="text-muted">{k}</dt>
          <dd className="text-right text-fg tabular-nums">{v}</dd>
        </div>
      ))}
    </dl>
  );
}
