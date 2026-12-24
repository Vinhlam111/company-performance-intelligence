import { useApi, useUrlState, type Row, type SqlQuery } from "./api";
import { DEMO } from "./demo";
import { DataTable, Status } from "./ui";

const KEYWORDS = /(--.*$)|('[^']*')|\b(WITH|SELECT|DISTINCT|FROM|INNER|LEFT|CROSS|JOIN|LATERAL|ON|USING|WHERE|GROUP|BY|HAVING|ORDER|PARTITION|OVER|WINDOW|ROWS|BETWEEN|UNBOUNDED|PRECEDING|FOLLOWING|CURRENT|ROW|AS|AND|OR|NOT|IN|IS|NULL|CASE|WHEN|THEN|ELSE|END|FILTER|LIMIT|DESC|ASC|UNION|ALL|LAG|LEAD|RANK|DENSE_RANK|ROW_NUMBER|FIRST_VALUE|LAST_VALUE|SUM|COUNT|NULLIF|COALESCE)\b/gm;

function Highlight({ sql }: { sql: string }) {
  const out = [];
  let last = 0;
  for (const m of sql.matchAll(KEYWORDS)) {
    out.push(sql.slice(last, m.index));
    out.push(<span key={m.index} className={m[1] ? "c" : m[2] ? "s" : "k"}>{m[0]}</span>);
    last = m.index + m[0].length;
  }
  return <pre tabIndex={0}><code>{out}{sql.slice(last)}</code></pre>;
}

export function SqlView() {
  const list = useApi<SqlQuery[]>("/api/queries");
  const [id, setId] = useUrlState("query", "");
  const query = list.data?.find((q) => q.id === id) ?? list.data?.[0];
  const result = useApi<Row[]>(query ? `/api/queries/${query.id}/run` : null);
  if (list.error) return <Status error={list.error} />;
  if (!query) return <Status />;
  return (
    <div className="sql">
      <nav aria-label="Queries">
        {list.data!.map((q) => (
          <button key={q.id} aria-current={q.id === query.id} onClick={() => setId(q.id)}>{q.title}</button>
        ))}
      </nav>
      <div>
        <div className="title"><h1>{query.question}</h1><p>{query.purpose}</p></div>
        <p className="tags">{query.techniques.map((t) => <span key={t}>{t}</span>)}</p>
        <Highlight sql={query.sql} />
        <p className="note">{query.file}</p>
        <h2>Result {result.data && !result.loading && <small>{result.data.length} rows, {DEMO ? "from PostgreSQL, saved for this demo" : "run live against PostgreSQL"}</small>}</h2>
        {result.error ? <Status error={result.error} /> : <div className={`tall ${result.loading ? "stale" : ""}`}><DataTable rows={result.data ?? []} raw /></div>}
      </div>
    </div>
  );
}
