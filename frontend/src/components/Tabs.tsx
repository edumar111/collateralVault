"use client";

import { useCallback, useRef, useSyncExternalStore, type KeyboardEvent } from "react";

export const SECTIONS = [
  { id: "borrow", label: "Borrow" },
  { id: "swap", label: "Swap" },
  { id: "stake", label: "Stake" },
] as const;
export type Section = (typeof SECTIONS)[number]["id"];

const DEFAULT: Section = "borrow";

function fromHash(): Section {
  const id = window.location.hash.slice(1);
  return SECTIONS.some((s) => s.id === id) ? (id as Section) : DEFAULT;
}

function subscribe(listener: () => void) {
  window.addEventListener("hashchange", listener);
  return () => window.removeEventListener("hashchange", listener);
}

/** Active section, kept in the URL hash (#swap, #stake) so links can point to a tab and Back works. */
export function useSection(): [Section, (s: Section) => void] {
  const section = useSyncExternalStore(subscribe, fromHash, () => DEFAULT);
  // Assigning the hash pushes a history entry and fires hashchange, which updates `section`.
  const select = useCallback((s: Section) => {
    window.location.hash = s;
  }, []);
  return [section, select];
}

export const panelId = (s: Section) => `panel-${s}`;
export const tabId = (s: Section) => `tab-${s}`;

export function SectionTabs({ value, onChange }: { value: Section; onChange: (s: Section) => void }) {
  const refs = useRef<(HTMLButtonElement | null)[]>([]);

  const onKeyDown = (e: KeyboardEvent, i: number) => {
    const last = SECTIONS.length - 1;
    const to = e.key === "ArrowRight" ? (i === last ? 0 : i + 1) : e.key === "ArrowLeft" ? (i === 0 ? last : i - 1) : e.key === "Home" ? 0 : e.key === "End" ? last : undefined;
    if (to === undefined) return;
    e.preventDefault();
    onChange(SECTIONS[to].id);
    refs.current[to]?.focus();
  };

  return (
    <div
      role="tablist"
      aria-label="Sections"
      className="flex gap-1 overflow-x-auto rounded-2xl border border-card-line bg-card p-1.5 shadow-card"
    >
      {SECTIONS.map((s, i) => {
        const active = s.id === value;
        return (
          <button
            key={s.id}
            ref={(el) => {
              refs.current[i] = el;
            }}
            id={tabId(s.id)}
            type="button"
            role="tab"
            aria-selected={active}
            aria-controls={panelId(s.id)}
            tabIndex={active ? 0 : -1}
            onClick={() => onChange(s.id)}
            onKeyDown={(e) => onKeyDown(e, i)}
            className={`h-11 flex-1 rounded-lg px-4 font-medium whitespace-nowrap transition-colors sm:flex-none ${
              active ? "bg-primary text-primary-fg" : "text-muted hover:bg-ghost hover:text-fg"
            }`}
          >
            {s.label}
          </button>
        );
      })}
    </div>
  );
}
