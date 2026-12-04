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
    <div className="flex items-center gap-2 rounded-lg border border-zinc-700 bg-zinc-950 px-3 py-2 focus-within:border-emerald-500">
      <input
        inputMode="decimal"
        placeholder="0.0"
        value={value}
        onChange={(e) => onChange(e.target.value.replace(",", "."))}
        className="w-full bg-transparent text-lg text-zinc-100 outline-none placeholder:text-zinc-600"
      />
      <span className="text-sm text-zinc-400">{unit}</span>
      {max && (
        <button type="button" onClick={max} className="rounded bg-zinc-800 px-2 py-1 text-xs text-zinc-300 hover:bg-zinc-700">
          {maxLabel}
        </button>
      )}
    </div>
  );
}

export function Preview({ rows }: { rows: [string, React.ReactNode][] }) {
  return (
    <dl className="space-y-1 rounded-lg bg-zinc-950/60 p-3 text-sm">
      {rows.map(([k, v]) => (
        <div key={k} className="flex justify-between gap-4">
          <dt className="text-zinc-500">{k}</dt>
          <dd className="text-right text-zinc-200">{v}</dd>
        </div>
      ))}
    </dl>
  );
}
