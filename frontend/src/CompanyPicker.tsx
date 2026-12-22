import { useId, useRef, useState } from "react";
import type { Company } from "./api";

/** Searchable company dropdown, operable by keyboard (ARIA combobox pattern). */
export function CompanyPicker({ companies, value, onChange }: {
  companies: Company[]; value: string; onChange: (ticker: string) => void;
}) {
  const id = useId();
  const input = useRef<HTMLInputElement>(null);
  const [open, setOpen] = useState(false);
  const [text, setText] = useState("");
  const [cursor, setCursor] = useState(0);
  const current = companies.find((c) => c.ticker === value);
  const matches = companies.filter((c) =>
    `${c.ticker} ${c.company_name} ${c.industry_name}`.toLowerCase().includes(text.toLowerCase()));

  const close = () => { setOpen(false); setText(""); };
  const pick = (c?: Company) => { if (c) { onChange(c.ticker); close(); input.current?.blur(); } };

  return (
    <div className="picker">
      <label htmlFor={id}>Company</label>
      <input
        ref={input} id={id} role="combobox" aria-expanded={open} aria-controls={`${id}-list`} aria-autocomplete="list"
        aria-activedescendant={open && matches[cursor] ? `${id}-${matches[cursor].ticker}` : undefined}
        autoComplete="off" placeholder="Search name or ticker"
        value={open ? text : current ? `${current.company_name} (${current.ticker})` : ""}
        onFocus={() => { setOpen(true); setCursor(0); }} onBlur={close}
        onChange={(e) => { setText(e.target.value); setCursor(0); }}
        onKeyDown={(e) => {
          if (e.key === "ArrowDown") { e.preventDefault(); setCursor(Math.min(cursor + 1, matches.length - 1)); }
          if (e.key === "ArrowUp") { e.preventDefault(); setCursor(Math.max(cursor - 1, 0)); }
          if (e.key === "Enter") pick(matches[cursor]);
          if (e.key === "Escape") { close(); input.current?.blur(); }
        }}
      />
      {open && (
        <ul id={`${id}-list`} role="listbox" className="menu">
          {matches.map((c, i) => (
            <li key={c.ticker} id={`${id}-${c.ticker}`} role="option" aria-selected={c.ticker === value} className={i === cursor ? "on" : ""}
              onMouseEnter={() => setCursor(i)} onMouseDown={(e) => { e.preventDefault(); pick(c); }}>
              <b>{c.ticker}</b><span>{c.company_name}</span><small>{c.industry_name}</small>
            </li>
          ))}
          {!matches.length && <li className="empty">No company matches “{text}”</li>}
        </ul>
      )}
    </div>
  );
}
