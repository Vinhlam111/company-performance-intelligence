# Data dictionary

Amounts are whole US dollars. Percentages are stored as `12.34`, meaning 12.34%.

## Collected metrics

| Code | Statement | Unit | Meaning | XBRL tags, in priority order |
|---|---|---|---|---|
| `revenue` | Income | USD | All revenue | `Revenues`, `RevenueFromContractWithCustomerExcludingAssessedTax`, `SalesRevenueNet` |
| `cost_of_revenue` | Income | USD | Direct cost of sales | `CostOfRevenue`, `CostOfGoodsAndServicesSold` |
| `gross_profit` | Income | USD | As tagged, else revenue − cost of revenue | `GrossProfit` |
| `operating_expenses` | Income | USD | Costs below gross profit. As tagged, else gross profit − operating income | `OperatingExpenses` |
| `operating_income` | Income | USD | Profit before interest, other income and tax | `OperatingIncomeLoss` |
| `net_income` | Income | USD | Attributable to the parent company | `NetIncomeLoss` |
| `eps_basic`, `eps_diluted` | Income | USD/shares | Split-adjusted in views | `EarningsPerShareBasic`, `EarningsPerShareDiluted` |
| `total_assets` | Balance sheet | USD | At period end | `Assets` |
| `total_liabilities` | Balance sheet | USD | As tagged, else assets − equity − temporary equity | `Liabilities` |
| `total_equity` | Balance sheet | USD | Includes non-controlling interests | `StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest`, `StockholdersEquity` |
| `redeemable_nci` | Balance sheet | USD | Shown between liabilities and equity | `RedeemableNoncontrollingInterestEquityCarryingAmount` |
| `other_temporary_equity` | Balance sheet | USD | Other items between liabilities and equity, such as convertible notes | `TemporaryEquityCarryingAmountAttributableToParent` |
| `cash_and_equivalents` | Balance sheet | USD | Excludes marketable securities | `CashAndCashEquivalentsAtCarryingValue` |
| `operating_cash_flow` | Cash flow | USD | Net cash from operations | `NetCashProvidedByUsedInOperatingActivities` |
| `capital_expenditures` | Cash flow | USD | Positive number = cash spent | `PaymentsToAcquirePropertyPlantAndEquipment`, `PaymentsToAcquireProductiveAssets` |

## Calculated in SQL views

| Column | Formula |
|---|---|
| `gross_margin`, `operating_margin`, `net_margin` | metric ÷ revenue |
| `opex_ratio` | operating expenses ÷ revenue |
| `free_cash_flow` | operating cash flow − capital expenditures |
| `ocf_margin`, `fcf_margin`, `capex_intensity` | operating cash flow, free cash flow, capital expenditures ÷ revenue |
| `*_growth` | (current − prior) ÷ prior. NULL if the prior value is missing, zero or negative |
| `revenue_growth_qoq` | Against the previous quarter |
| `*_margin_change` | Difference in percentage points from a year earlier |
| `ttm_*` | Sum of four adjoining quarters. NULL unless all four exist |
| `revenue_rolling_avg_4q` | `ttm_revenue` ÷ 4 |
| `revenue_ytd` | Running total within the fiscal year |

## Period types

| Type | Meaning |
|---|---|
| `quarter` | 13 or 14 weeks, as filed |
| `ytd` | Six or nine months from the start of the fiscal year |
| `annual` | A full fiscal year of 52 or 53 weeks |
| `instant` | A balance-sheet date |

Views are described at the top of `db/migrations/003_views.sql`; `004_all_companies.sql` holds the current version of four of them. Table columns are commented in `001_schema.sql`.

## Segments

`v_segment_performance` holds years and `v_quarterly_segment_performance` quarters, with the same columns. Both read the stored view
`v_segment_performance_all`, which each ETL run refreshes.

| Field | Meaning |
|---|---|
| `segment_type` | `business` (reportable segment), `product` or `geographic`. Never add across types: each splits the same revenue |
| `revenue_share` | Part revenue / company revenue |
| `unallocated_revenue` | Company revenue minus the sum of the parts |
| `is_comparable` | The same period a year earlier is available on the same grouping |
| `comparison` | `comparable`, `regrouped` (the grouping has changed since) or `no prior period` |
| `is_derived` | A fourth quarter calculated as the year minus nine months. `nine_month_document_url` links the second source |
| `growth_contribution` | (Revenue − prior revenue) / prior company revenue, in percentage points. The parts add up to company growth, apart from unallocated revenue |
| `segment_profit`, `profit_basis` | Operating income, or gross profit for Tesla. Business segments only |
| `profit_share` | Segment profit / sum of segment profits. Can exceed 100% when another segment loses money |
