# SQL analytics

## Reusable views (`db/migrations/003_views.sql`)

```mermaid
flowchart LR
  O[(financial_observations)] --> C[v_current_facts] --> Q[v_quarterly_facts] --> QF[v_quarterly_financials] --> QP[v_quarterly_performance] --> P[v_peer_ranking]
  C --> A[v_annual_financials] --> AP[v_annual_performance] --> I[v_business_insights]
```

## Analysis scripts (`sql/analytics/`)

| Script | Business question | Techniques |
|---|---|---|
| 01 annual scorecard | How did each company do last year? | INNER and LEFT JOIN, DISTINCT ON |
| 02 YoY growth | Is growth speeding up or slowing? | CTE, LAG |
| 03 quarterly momentum | Better quarter, or just the season? | LAG(1), LAG(4), rolling average, CASE |
| 04 running total | Ahead of last year's pace? | SUM OVER, self join |
| 05 margin bridge | Product cost or overheads? | LAG, CASE, decomposition |
| 06 peer ranking | Who leads, over the same months? | RANK, DENSE_RANK, HAVING |
| 07 cash conversion | Do profits turn into cash? | GROUP BY, HAVING, FILTER |
| 08 five-year CAGR | Who grew fastest over time? | FIRST_VALUE, LAST_VALUE, ROW_NUMBER |
| 09 turning points | When did profitability turn? | LAG and LEAD |
| 10 seasonality | How is the year spread? | Window denominator, HAVING |
| 11 source coverage | What is missing? | CROSS JOIN with LEFT JOIN, STRING_AGG |

## Insight rules

`v_business_insights` holds twelve rules. Each fires only when its condition is true, quotes only measured values,
and never fires on missing data. Thresholds: 0.5 points for margins, 1 point for capital intensity, 2 points for
growth gaps, 10 points for net income against operating income, and a 10% fall in operating income. They are judgement calls, kept in one view so they are easy to change.

## Segments

| Object | Question |
|---|---|
| `v_segment_values` | Years, quarters and derived fourth quarters, per filing |
| `v_segment_reconciliation` | Do the parts add up to revenue in each filing? |
| `v_segment_performance`, `v_quarterly_segment_performance` | Share, growth, contribution and margin of each part |
| `v_segment_insights` | What drove growth, which segment earns outsized profit, which loses money or shrinks |
| `12_segment_growth_drivers.sql` | Biggest driver and weakest part per company |
| `13_revenue_concentration.sql` | Dependence on the largest part over time (Herfindahl-Hirschman index) |
| `14_segment_momentum.sql` | Which segments are speeding up or slowing down |
