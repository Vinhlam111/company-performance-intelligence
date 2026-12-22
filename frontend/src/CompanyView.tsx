import { useMemo } from "react";
import { useApi, useUrlState, type Basis, type Company, type Insight, type Row } from "./api";
import { Chart } from "./charts";
import { CompanyPicker } from "./CompanyPicker";
import { day, money, NA, pct, signed } from "./format";
import { DataTable, Status } from "./ui";

const TONE: Record<Insight["tone"], [string, string]> = {
  positive: ["▲", "Favorable"], caution: ["!", "Watch"], negative: ["▼", "Unfavorable"], neutral: ["●", "Note"],
};

function Tile({ label, value, delta, unit, basis }: {
  label: string; value: string; delta: unknown; unit: "%" | " pp"; basis: string;
}) {
  const n = typeof delta === "number" ? delta : null;
  const tone = n === null || n === 0 ? "" : n > 0 ? "up" : "down";
  return (
    <div className="tile">
      <div className="tile-label">{label}</div>
      <div className="tile-value">{value}</div>
      <div className={`tile-delta ${tone}`}>
        {n === null ? <span>No prior-year figure</span> : <>{tone === "up" ? "▲ " : tone === "down" ? "▼ " : ""}{signed(n, unit)} <span>{basis}</span></>}
      </div>
    </div>
  );
}

export function CompanyView({ companies }: { companies: Company[] }) {
  const [ticker, setTicker] = useUrlState("company", companies[0].ticker);
  const [basisRaw, setBasis] = useUrlState("basis", "annual");
  const [year, setYear] = useUrlState("year", "");
  const [quarter, setQuarter] = useUrlState("quarter", "");
  const basis: Basis = basisRaw === "quarterly" ? "quarterly" : "annual";
  const company = companies.find((c) => c.ticker === ticker) ?? companies[0];

  const perf = useApi<Row[]>(`/api/companies/${company.ticker}/performance?basis=${basis}`);
  const insights = useApi<Insight[]>(`/api/companies/${company.ticker}/insights`);

  const rows = useMemo(() => (perf.data ?? []).map((r) => ({
    ...r,
    label: r.fiscal_quarter ? `Q${r.fiscal_quarter} ’${String(r.fiscal_year).slice(2)}` : `FY${r.fiscal_year}`,
  }) as Row), [perf.data]);

  const years = [...new Set(rows.map((r) => Number(r.fiscal_year)))].sort((a, b) => b - a);
  const activeYear = years.includes(Number(year)) ? Number(year) : years[0];
  const quarters = rows.filter((r) => r.fiscal_year === activeYear && r.fiscal_quarter).map((r) => Number(r.fiscal_quarter));
  const activeQuarter = quarters.includes(Number(quarter)) ? Number(quarter) : quarters.at(-1);
  const row = rows.find((r) => r.fiscal_year === activeYear && (basis === "annual" || r.fiscal_quarter === activeQuarter));

  const sources = useApi<Row[]>(row && !perf.loading
    ? `/api/companies/${company.ticker}/sources?fiscal_year=${activeYear}${row.fiscal_quarter ? `&fiscal_quarter=${row.fiscal_quarter}` : ""}` : null);

  if (perf.error) return <Status error={perf.error} />;
  if (!row) return <Status />;

  // Annual findings only. During an unfinished fiscal year, fall back to the last full one and say so.
  const insightYear = Math.min(activeYear, company.last_year ?? activeYear);
  const findings = (insights.data ?? []).filter((i) => i.fiscal_year === insightYear);
  const versus = basis === "annual" ? "vs prior year" : "vs same quarter last year";
  const label = String(row.label);
  // Every loaded year, or 20 quarters moved back far enough to include the selected one.
  const first = basis === "annual" ? 0 : Math.max(0, Math.min(rows.length - 20, rows.indexOf(row)));
  const shown = basis === "annual" ? rows : rows.slice(first, first + 20);

  return (
    <div className={perf.loading ? "stale" : ""}>
      <div className="filters">
        <CompanyPicker companies={companies} value={company.ticker} onChange={setTicker} />
        <div><label htmlFor="basis">View</label>
          <select id="basis" value={basis} onChange={(e) => setBasis(e.target.value)}>
            <option value="annual">Fiscal years</option><option value="quarterly">Fiscal quarters</option>
          </select></div>
        <div><label htmlFor="year">Fiscal year</label>
          <select id="year" value={activeYear} onChange={(e) => setYear(e.target.value)}>
            {years.map((y) => <option key={y} value={y}>{y}</option>)}
          </select></div>
        {basis === "quarterly" && <div><label htmlFor="quarter">Quarter</label>
          <select id="quarter" value={activeQuarter} onChange={(e) => setQuarter(e.target.value)}>
            {quarters.map((q) => <option key={q} value={q}>Q{q}</option>)}
          </select></div>}
      </div>

      <div className="title">
        <h1>{company.company_name}</h1>
        <p>{company.industry_name} · {row.fiscal_quarter ? `Q${row.fiscal_quarter} ` : ""}Fiscal {activeYear}, {day(row.start_date)} to {day(row.end_date)}</p>
        <p className="note">{company.fiscal_calendar_note}</p>
      </div>

      <section className="tiles" aria-label="Executive overview">
        <Tile label="Total revenue" value={money(row.revenue)} delta={row.revenue_growth} unit="%" basis={versus} />
        <Tile label="Gross profit" value={money(row.gross_profit)} delta={row.gross_profit_growth} unit="%" basis={versus} />
        <Tile label="Operating income" value={money(row.operating_income)} delta={row.operating_income_growth} unit="%" basis={versus} />
        <Tile label="Net income" value={money(row.net_income)} delta={row.net_income_growth} unit="%" basis={versus} />
        <Tile label="Revenue growth" value={pct(row.revenue_growth)}
          delta={basis === "annual"
            ? (typeof row.revenue_growth === "number" && typeof row.prior_revenue_growth === "number" ? row.revenue_growth - row.prior_revenue_growth : null)
            : row.revenue_growth_qoq}
          unit={basis === "annual" ? " pp" : "%"} basis={basis === "annual" ? "vs prior year’s growth" : "revenue vs previous quarter"} />
        <Tile label="Operating margin" value={pct(row.operating_margin)} delta={row.operating_margin_change} unit=" pp" basis={versus} />
        <Tile label="Net profit margin" value={pct(row.net_margin)} delta={row.net_margin_change} unit=" pp" basis={versus} />
        <Tile label="Operating cash flow" value={money(row.operating_cash_flow)} delta={row.ocf_growth} unit="%" basis={versus} />
      </section>
      {row.is_derived && <p className="note">Companies do not file a separate fourth-quarter report. These figures are the full year minus the first nine months.</p>}

      <section aria-labelledby="findings">
        <h2 id="findings">What changed in fiscal {insightYear}</h2>
        {insightYear !== activeYear && <p className="note">Fiscal {activeYear} is not complete, so this covers the last full year.</p>}
        {findings.length ? (
          <ul className="findings">
            {findings.map((f) => (
              <li key={f.rule_code}>
                <span className={`tone ${f.tone}`}><i aria-hidden>{TONE[f.tone][0]}</i>{TONE[f.tone][1]}</span>
                <div><b>{f.headline}</b><p>{f.evidence}</p></div>
              </li>
            ))}
          </ul>
        ) : <p className="note">{insights.loading ? "Loading" : "No change was large enough to report, or there is no prior year to compare with."}</p>}
      </section>

      <section aria-labelledby="trends">
        <h2 id="trends">Financial trends</h2>
        <div className="grid2">
          <Chart title="Revenue" note="US dollars" rows={shown} kind="bar" format={money} selected={label}
            series={[{ key: "revenue", name: "Revenue", color: "var(--s1)" }]} />
          <Chart title="Profitability" note="Share of revenue kept as profit" rows={shown} kind="line" format={pct} selected={label}
            series={[{ key: "gross_margin", name: "Gross margin", color: "var(--s1)" },
              { key: "operating_margin", name: "Operating margin", color: "var(--s2)" },
              { key: "net_margin", name: "Net margin", color: "var(--s3)" }]} />
          <Chart title="Operating expenses" note="Costs below gross profit, US dollars" rows={shown} kind="bar" format={money} selected={label}
            series={[{ key: "operating_expenses", name: "Operating expenses", color: "var(--s1)" }]} />
          <Chart title="Operating expense ratio" note="Operating expenses as a share of revenue; lower is leaner" rows={shown} kind="line" format={pct} selected={label}
            series={[{ key: "opex_ratio", name: "Operating expense ratio", color: "var(--s1)" }]} />
          <Chart title="Cash flow" note="Free cash flow is operating cash flow minus capital expenditures" rows={shown} kind="bar" format={money} selected={label}
            series={[{ key: "operating_cash_flow", name: "Operating cash flow", color: "var(--s1)" },
              { key: "free_cash_flow", name: "Free cash flow", color: "var(--s2)" }]} />
          <Chart title="Year-over-year growth" note={basis === "annual" ? "Against the prior fiscal year" : "Against the same quarter a year earlier"}
            rows={shown} kind="line" format={pct} selected={label}
            series={[{ key: "revenue_growth", name: "Revenue", color: "var(--s1)" },
              { key: "opex_growth", name: "Operating expenses", color: "var(--s2)" }]} />
        </div>
      </section>

      <section aria-labelledby="sources">
        <h2 id="sources">Where these numbers come from</h2>
        <p className="note">Each value exactly as the company filed it with the SEC, before any calculation.</p>
        <Status error={sources.error} hidden={!sources.error} />
        <DataTable rows={(sources.data ?? []).map((s) => ({
          Metric: s.metric_name,
          Value: s.unit === "USD" ? (typeof s.reported_value === "number" ? s.reported_value.toLocaleString("en-US") : NA) : Number(s.reported_value).toFixed(2),
          Unit: s.unit,
          Period: s.start_date ? `${day(s.start_date)} to ${day(s.end_date)}` : `At ${day(s.end_date)}`,
          Filing: `${s.form_type}|${s.document_url}`, Filed: day(s.filed_date), "XBRL tag": s.xbrl_tag,
        }))} />
      </section>
    </div>
  );
}
