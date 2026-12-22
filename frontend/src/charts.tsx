import { useId, useState, type ReactNode } from "react";
import {
  Bar, BarChart, CartesianGrid, Cell, Line, LineChart, ReferenceLine, ResponsiveContainer, Tooltip, XAxis, YAxis,
} from "recharts";
import type { Row } from "./api";

export interface Series { key: string; name: string; color: string }
interface ChartProps {
  title: string; note: string; rows: Row[]; series: Series[];
  kind: "bar" | "line"; format: (v: unknown) => string; selected?: string;
}

const tick = { fill: "var(--ink-2)", fontSize: 12 };

function Tip({ active, label, payload, series, format }: {
  active?: boolean; label?: ReactNode; payload?: readonly { payload?: Row }[]; series: Series[]; format: (v: unknown) => string;
}) {
  const row = payload?.[0]?.payload;
  if (!active || !row) return null;
  return (
    <div className="tip">
      <div className="tip-label">{label}</div>
      {series.map((s) => (
        <div key={s.key} className="tip-row">
          <i style={{ background: s.color }} />
          <b>{format(row[s.key])}</b>
          <span>{s.name}</span>
        </div>
      ))}
    </div>
  );
}

/** One card: title, legend, plot, and the same numbers as a table. */
export function Chart({ title, note, rows, series, kind, format, selected }: ChartProps) {
  const [table, setTable] = useState(false);
  const id = useId();
  const axes = [
    <CartesianGrid key="g" vertical={false} stroke="var(--grid)" />,
    <XAxis key="x" dataKey="label" tick={tick} tickLine={false} axisLine={{ stroke: "var(--axis)" }} interval="equidistantPreserveStart" minTickGap={8} padding={kind === "line" ? { left: 24, right: 24 } : undefined} />,
    <YAxis key="y" tick={tick} tickLine={false} axisLine={false} width={58} tickFormatter={(v) => format(v).replace(/\.0+(?=\D|$)/, "")} />,
    <Tooltip key="t" isAnimationActive={false} cursor={kind === "bar" ? { fill: "var(--hover)" } : { stroke: "var(--axis)" }}
      content={(p) => <Tip active={p.active} label={p.label} payload={p.payload as readonly { payload?: Row }[]} series={series} format={format} />} />,
    <ReferenceLine key="z" y={0} stroke="var(--axis)" />,
  ];
  const margin = { top: 8, right: 12, bottom: 0, left: 0 };
  return (
    <section className="card" aria-labelledby={id}>
      <header className="card-head">
        <div>
          <h3 id={id}>{title}</h3>
          <p className="note">{note}</p>
        </div>
        <button className="link" aria-pressed={table} onClick={() => setTable(!table)}>{table ? "Show chart" : "Show table"}</button>
      </header>
      {series.length > 1 && (
        <ul className="legend">
          {series.map((s) => <li key={s.key}><i className={`key-${kind}`} style={{ background: s.color }} />{s.name}</li>)}
        </ul>
      )}
      {table ? (
        <div className="scroll chart-h">
          <table>
            <thead><tr><th>Period</th>{series.map((s) => <th key={s.key} className="r">{s.name}</th>)}</tr></thead>
            <tbody>
              {[...rows].reverse().map((r) => (
                <tr key={String(r.label)}><td>{r.label}</td>{series.map((s) => <td key={s.key} className="r">{format(r[s.key])}</td>)}</tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : (
        <div className="chart-h">
          <ResponsiveContainer width="100%" height="100%">
            {kind === "bar" ? (
              <BarChart data={rows} margin={margin} barGap={2} barCategoryGap="22%">
                {axes}
                {series.map((s) => (
                  <Bar key={s.key} dataKey={s.key} name={s.name} fill={s.color} maxBarSize={24} radius={[4, 4, 0, 0]} isAnimationActive={false}>
                    {rows.map((r) => <Cell key={String(r.label)} fillOpacity={!selected || r.label === selected ? 1 : 0.45} />)}
                  </Bar>
                ))}
              </BarChart>
            ) : (
              <LineChart data={rows} margin={margin}>
                {axes}
                {selected && <ReferenceLine x={selected} stroke="var(--axis)" />}
                {series.map((s) => (
                  <Line key={s.key} dataKey={s.key} name={s.name} stroke={s.color} strokeWidth={2} type="linear" connectNulls={false}
                    dot={rows.length <= 8 ? { r: 4, fill: s.color, stroke: "var(--surface)", strokeWidth: 2 } : false}
                    activeDot={{ r: 5, stroke: "var(--surface)", strokeWidth: 2 }} isAnimationActive={false} />
                ))}
              </LineChart>
            )}
          </ResponsiveContainer>
        </div>
      )}
    </section>
  );
}
