import { useApi, type Row } from "./api";
import { day } from "./format";
import { DataTable, Status } from "./ui";

const RULES: Record<string, string> = {
  restated_value: "Later filing changed the number", non_standard_period: "Not a fiscal quarter, year-to-date or year",
  missing_metric: "Company did not tag this metric", quarters_vs_year: "Quarters cannot be matched to the year",
  off_calendar_dates: "Filing used unusual dates", filing_not_indexed: "Filing missing from the SEC index",
};

export function DataView() {
  const { data, error } = useApi<{ coverage: Row[]; issues: Row[] }>("/api/data-quality");
  if (error) return <Status error={error} />;
  if (!data) return <Status />;
  return (
    <div>
      <div className="title"><h1>Data and quality checks</h1>
        <p>Every figure comes from 10-K and 10-Q filings, through the SEC’s XBRL Company Facts API.</p></div>
      <section>
        <h2>What is loaded</h2>
        <DataTable rows={data.coverage.map((c) => ({
          Company: c.ticker, "Filed values": c.observations, Filings: c.filings,
          "First period ends": day(c.first_period), "Last period ends": day(c.last_period), "Latest filing": day(c.latest_filing) }))} />
      </section>
      <section>
        <h2>How gaps are handled</h2>
        <ul className="plain">
          <li>A missing value is stored as nothing and shown as “n/a”. It is never replaced by zero.</li>
          <li>Fourth quarters are the full year minus the first nine months, because companies do not file them separately.</li>
          <li>When a later filing restates a number, the newest one is used and the original is kept.</li>
          <li>Earnings per share are adjusted for later stock splits. Fourth-quarter EPS is left blank, because EPS cannot be subtracted.</li>
        </ul>
      </section>
      <section>
        <h2>Findings from the last load</h2>
        <p className="note">Errors stop a load completely, so only warnings and notes can appear here.</p>
        <div className="tall"><DataTable rows={data.issues.map((i) => ({
          Company: i.ticker, Level: i.severity, Check: RULES[String(i.rule_code)] ?? String(i.rule_code).replaceAll("_", " "), Detail: i.details }))} /></div>
      </section>
    </div>
  );
}
