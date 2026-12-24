import { useEffect, useState } from "react";
import { answer, DEMO } from "./demo";

export type Row = Record<string, string | number | boolean | null>;
export type Basis = "annual" | "quarterly";

export interface Company {
  ticker: string; company_name: string; is_active: boolean;
  sector: string; industry_name: string;
  fiscal_calendar_note: string; business_model_note: string;
  first_year: number | null; last_year: number | null; latest_quarter_end: string | null;
}
export interface Insight {
  fiscal_year: number; label: string; rule_code: string; headline: string; evidence: string;
  tone: "positive" | "neutral" | "caution" | "negative";
}
export interface SegmentInsight extends Insight { segment_type: string; segment_name: string; fiscal_quarter: number }
export interface Segments { rows: Row[]; insights: SegmentInsight[] }
export interface SqlQuery {
  id: string; file: string; title: string; question: string; purpose: string; techniques: string[]; sql: string;
}

/** Fetch JSON. The previous data stays in place while new data loads, so the layout never jumps. */
export function useApi<T>(path: string | null) {
  const [state, set] = useState<{ data?: T; path?: string; error?: string }>({});
  useEffect(() => {
    if (!path) return;
    const abort = new AbortController();
    const request = DEMO ? answer(path) as Promise<T> : fetch(path, { signal: abort.signal }).then(async (r) => {
      if (!r.ok) throw new Error((await r.json().catch(() => null))?.detail ?? `The server answered ${r.status}`);
      return r.json() as Promise<T>;
    });
    request
      .then((data) => { if (!abort.signal.aborted) set({ data, path }); })
      .catch((e: Error) => { if (!abort.signal.aborted) set((s) => ({ ...s, path, error: e.message })); });
    return () => abort.abort();
  }, [path]);
  return { data: state.data, error: state.path === path ? state.error : undefined, loading: state.path !== path };
}

/** Keep a small piece of state in the URL so any view can be linked to. */
export function useUrlState(key: string, fallback: string) {
  const read = () => new URLSearchParams(location.search).get(key) ?? fallback;
  const [value, setValue] = useState(read);
  const update = (next: string) => {
    const params = new URLSearchParams(location.search);
    if (next === fallback) params.delete(key); else params.set(key, next);
    try { history.replaceState(null, "", params.size ? `?${params}` : location.pathname); } catch { /* some embedding pages forbid it */ }
    setValue(next);
  };
  return [value, update] as const;
}
