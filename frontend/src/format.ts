type V = unknown;
const num = (v: V): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);

/** Missing values are always shown as "n/a", never as 0. */
export const NA = "n/a";

export function money(v: V, digits = 1): string {
  const n = num(v);
  if (n === null) return NA;
  const a = Math.abs(n), sign = n < 0 ? "−" : "";
  if (a >= 1e12) return `${sign}$${(a / 1e12).toFixed(2)}T`;
  if (a >= 1e9) return `${sign}$${(a / 1e9).toFixed(digits)}B`;
  if (a >= 1e6) return `${sign}$${(a / 1e6).toFixed(0)}M`;
  return `${sign}$${a.toLocaleString("en-US")}`;
}
export const pct = (v: V, digits = 1) => {
  const n = num(v);
  return n === null ? NA : `${n < 0 ? "−" : ""}${Math.abs(n).toFixed(digits)}%`;
};
export const signed = (v: V, unit: "%" | " pp") => {
  const n = num(v);
  return n === null ? NA : `${n > 0 ? "+" : n < 0 ? "−" : ""}${Math.abs(n).toFixed(1)}${unit}`;
};
export const day = (iso: V) =>
  typeof iso === "string"
    ? new Date(`${iso.slice(0, 10)}T00:00:00Z`).toLocaleDateString("en-US", { timeZone: "UTC", year: "numeric", month: "short", day: "numeric" })
    : NA;
