import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { useApi, useUrlState, type Company } from "./api";
import { CompanyView } from "./CompanyView";
import { CompareView } from "./CompareView";
import { DataView } from "./DataView";
import { DEMO } from "./demo";
import { day } from "./format";
import { SqlView } from "./SqlView";
import { Status } from "./ui";
import "./styles.css";

const TABS = [["company", "Company"], ["compare", "Compare"], ["sql", "SQL library"], ["data", "Data quality"]] as const;

function Snapshot() {
  const { data } = useApi<{ exported: string; latest_filing: string }>("/api/about");
  return data ? <>Demo snapshot of {day(data.exported)}, with filings up to {day(data.latest_filing)}. </> : null;
}

function App() {
  const [tab, setTab] = useUrlState("tab", "company");
  const { data, error } = useApi<Company[]>("/api/companies");
  const loaded = (data ?? []).filter((c) => c.last_year !== null);
  return (
    <>
      <header className="bar">
        <b>Company Performance Intelligence</b>
        <nav aria-label="Main">
          {TABS.map(([id, name]) => <button key={id} aria-current={tab === id ? "page" : undefined} onClick={() => setTab(id)}>{name}</button>)}
        </nav>
      </header>
      <main>
        {error ? <Status error={error} /> : !data ? <Status />
          : !loaded.length ? <p>No company data is loaded yet. Run <code>make etl</code>, then reload.</p>
          : tab === "compare" ? <CompareView companies={loaded} />
          : tab === "sql" ? <SqlView />
          : tab === "data" ? <DataView />
          : <CompanyView companies={loaded} />}
      </main>
      <footer>{DEMO && <Snapshot />}Source: SEC EDGAR. For analysis and education, not investment advice.</footer>
    </>
  );
}

createRoot(document.getElementById("root")!).render(<StrictMode><App /></StrictMode>);
