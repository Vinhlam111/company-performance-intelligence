# Dashboard wireframe

```
┌ Company Performance Intelligence   Company · Compare · SQL library · Data quality ┐
│ [Company: search ▾] [Years/Quarters ▾] [Fiscal year ▾] [Quarter ▾]                │
│ Apple Inc.   Industry · Fiscal 2026, Sep 28, 2025 to Sep 26, 2026                 │
│ ┌ Revenue ─┬ Gross profit ┬ Operating income ┬ Net income ┐  each tile: value     │
│ ├ Growth ──┼ Op. margin ──┼ Net margin ──────┼ Op. cash ──┤  and change vs prior  │
│ └──────────┴──────────────┴──────────────────┴────────────┘                       │
│ What changed      ▲ Favorable / ! Watch / ● Note   headline + evidence            │
│ Trends            [Revenue]   [Profitability]    every chart: hover values,       │
│                   [Opex]      [Opex ratio]       "Show table"                     │
│                   [Cash flow] [YoY growth]                                        │
│ Where these numbers come from   metric · value · filing link · date · XBRL tag    │
└───────────────────────────────────────────────────────────────────────────────────┘
Compare:      ☑ companies → ranked table (same calendar quarter) → 6 trends → calendar and business-model notes
SQL library:  question list → purpose, techniques, SQL, live result
Data quality: coverage → how gaps are handled → findings of the last load
Below 900 px: tiles go 2-wide, charts stack, wide tables scroll inside their own box
```

Rules followed: one axis per chart, a fixed color per company, never color alone, missing shown as "n/a".
