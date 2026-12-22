import { useMemo } from "react";
import { useApi, useUrlState, type Company, type Row } from "./api";
import { Chart } from "./charts";
import { day, money, pct } from "./format";
import { Status } from "./ui";

// Colour belongs to the company, so adding or removing one never repaints the others.
// The palette is checked for colour-vision safety between neighbours, in this order.
const COLOR: Record<string, string> = {
  AAPL: "var(--s1)", AMZN: "var(--s2)", GOOGL: "var(--s3)", META: "var(--s4)",
  MSFT: "var(--s5)", NVDA: "var(--s6)", TSLA: "var(--s7)", WMT: "var(--s8)",
};
const METRICS: [string, string, (v: unknown) => string, string?][] = [
  ["ttm_revenue_growth", "Revenue growth", pct, "growth_rank"],
  ["ttm_gross_margin", "Gross margin", pct],
  ["ttm_operating_margin", "Operating margin", pct, "operating_margin_rank"],
  ["ttm_net_margin", "Net margin", pct],
  ["ttm_opex_ratio", "Operating expense ratio", pct],
  ["ttm_ocf_margin", "Operating cash flow margin", pct, "cash_rank"],
  ["ttm_fcf_margin", "Free cash flow margin", pct],
  ["ttm_revenue", "Revenue", money],
  ["ttm_net_income", "Net income", money],
  ["ttm_operating_cash_flow", "Operating cash flow", money],
];

export function CompareView({ companies }: { companies: Company[] }) {
  const [raw, setRaw] = useUrlState("tickers", companies.slice(0, 3).map((c) => c.ticker).join("-"));
  const picked = companies.filter((c) => raw.split("-").includes(c.ticker));
  const enough = picked.length >= 2;
  const { data, error, loading } = useApi<{ series: Row[]; snapshot: Row[] }>(
    enough ? `/api/compare?${picked.map((c) => `tickers=${c.ticker}`).join("&")}` : null);

  const toggle = (t: string) => setRaw(companies.map((c) => c.ticker)
    .filter((x) => (x === t ? !picked.some((p) => p.ticker === t) : picked.some((p) => p.ticker === x))).join("-"));

  // One row per calendar quarter, one column per company.
  const pivot = useMemo(() => (metric: string) => {
    const out = new Map<string, Row>();
    for (const r of data?.series ?? []) {
      const label = `Q${r.calendar_quarter} ’${String(r.calendar_year).slice(2)}`;
      if (!out.has(label)) out.set(label, { label });
      out.get(label)![String(r.ticker)] = r[metric];
    }
    return [...out.values()].filter((r) => Object.keys(r).some((k) => k !== "label" && r[k] !== null)).slice(-20);
  }, [data]);

  const series = picked.map((c) => ({ key: c.ticker, name: c.ticker, color: COLOR[c.ticker] ?? "var(--ink-2)" }));
  const snap = (data?.snapshot ?? []).filter((s) => picked.some((c) => c.ticker === s.ticker));
  const common = snap[0];

  return (
    <div>
      <fieldset className="chips">
        <legend>Companies to compare</legend>
        {companies.map((c) => (
          <label key={c.ticker}>
            <input type="checkbox" checked={picked.includes(c)} onChange={() => toggle(c.ticker)} />
            {c.company_name}
          </label>
        ))}
      </fieldset>
      <div className="title">
        <h1>Company comparison</h1>
        <p>Trailing 12 months, lined up by calendar quarter</p>
      </div>
      {!enough && <p className="note">Choose at least two companies.</p>}
      {error && <Status error={error} />}
      {enough && !data && !error && <Status />}
      {enough && data && (
        <div className={loading ? "stale" : ""}>
          {common ? (
            <section>
              <h2>Side by side, 12 months to about Q{common.calendar_quarter} {common.calendar_year}</h2>
              <p className="note">The latest calendar quarter all selected companies have reported. Rank is among the selected companies.</p>
              <div className="scroll">
                <table className="compare">
                  <thead><tr><th>Measure</th>{snap.map((s) => <th key={String(s.ticker)} className="r"><i style={{ background: COLOR[String(s.ticker)] }} />{s.ticker}</th>)}</tr></thead>
                  <tbody>
                    {METRICS.map(([key, name, fmt, rank]) => (
                      <tr key={key}><td>{name}</td>{snap.map((s) => (
                        <td key={String(s.ticker)} className="r">{fmt(s[key])}{rank && <small> #{s[rank]}</small>}</td>))}</tr>
                    ))}
                    <tr><td>12 months ending</td>{snap.map((s) => <td key={String(s.ticker)} className="r">{day(s.end_date)}</td>)}</tr>
                  </tbody>
                </table>
              </div>
            </section>
          ) : <p className="note">These companies have no reported quarter in common yet.</p>}

          <section>
            <h2>Trends</h2>
            <div className="grid2">
              <Chart title="Revenue growth" note="Trailing 12 months against the 12 months before" kind="line" format={pct} rows={pivot("ttm_revenue_growth")} series={series} />
              <Chart title="Operating margin" note="Operating income as a share of revenue" kind="line" format={pct} rows={pivot("ttm_operating_margin")} series={series} />
              <Chart title="Net income" note="Trailing 12 months, US dollars" kind="line" format={money} rows={pivot("ttm_net_income")} series={series} />
              <Chart title="Operating efficiency" note="Operating expenses as a share of revenue; lower is leaner" kind="line" format={pct} rows={pivot("ttm_opex_ratio")} series={series} />
              <Chart title="Operating cash flow margin" note="Operating cash flow as a share of revenue" kind="line" format={pct} rows={pivot("ttm_ocf_margin")} series={series} />
              <Chart title="Net margin" note="Net income as a share of revenue" kind="line" format={pct} rows={pivot("ttm_net_margin")} series={series} />
            </div>
          </section>

          <section>
            <h2>Read this before comparing</h2>
            <p className="note">Percentages compare across company size; dollar amounts do not. Fiscal quarters are placed in the calendar quarter
              that holds their midpoint, so windows can still differ by up to about a month and a half.</p>
            <div className="scroll"><table>
              <thead><tr><th>Company</th><th>Fiscal calendar</th><th>Business model</th></tr></thead>
              <tbody>{picked.map((c) => <tr key={c.ticker}><td>{c.ticker}</td><td className="wrap">{c.fiscal_calendar_note}</td><td className="wrap">{c.business_model_note}</td></tr>)}</tbody>
            </table></div>
          </section>
        </div>
      )}
    </div>
  );
}
