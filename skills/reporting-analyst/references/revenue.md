# Revenue, conversions, goals and ecommerce

Everything here reads and reports. Creating or changing a goal or a conversion is not part of it: say it changes the account and is done in ActiveCampaign, and call nothing that does.

Never say a revenue, conversion, goal or order number is unavailable without trying the read below that returns it. When a figure is genuinely not returned, say which one and show what the read does return (the last section lists them).

## Which read answers which question

| Question | Read | Notes |
| --- | --- | --- |
| "How much revenue did the spring sale bring in?" (a campaign) | `list_campaigns` once to find it, then `get_campaign_report_totals` | The `revenue` field: one item per currency, lifetime only. Show `total_revenue_formatted`. |
| "How much did my store make last month?" (a period) | `get_ecom_revenue_summary` | See Ecommerce below. A campaign's attributed revenue comes from the same orders, so never add the two. |
| "How many conversions did I get?" "How many people reached Purchase?" | `list_conversions` with `search` for the id, then `get_conversion_metrics` | `eventCount`, `uniqueContacts` and, for a revenue conversion, `totalValue` with `currency`. A count conversion has no value: say so. |
| Conversions every day, or a trend | `get_conversion_trends` | Same arguments as the metrics read, one row per day. |
| Several conversions side by side, or a range longer than 30 days | `list_conversion_statistics` | See Conversions below. |
| "How are my goals doing?" | `list_business_goals_with_conversions`, then `list_conversion_statistics` with the goals' conversion ids | See Goals below. |
| "What is in this goal?" "Which campaigns feed it?" | `get_business_goal_with_assets` with `business_goal_id` | Its automations, campaigns, forms and SMS broadcasts, and what fires each conversion. |
| How an automation's own goal is converting | `get_automation_goal_stats` | In the main skill. It is not a business goal. |
| "Top products this month" | `list_ecom_top_products` | See Ecommerce below. |
| Orders by state, abandoned carts, completion rate | `get_ecom_order_status_summary` | |
| New, repeat and inactive customers | `get_ecom_customer_behavior_summary` | |
| "What did this contact buy?" "What has Jane converted on?" | `list_contact_conversions` with `filters.subscriberid` | See One contact below. |
| "Which campaign got Jane's order credit?" | `list_contact_conversion_attributions` with `contact_conversion_id` | See One contact below. |

Call each read once per question with the whole window. If one call does not answer, say what is missing; do not retry with other parameters hoping for another number.

## Dates, currency and money

- Dates are `YYYY-MM-DD`. Send both ends of a window or neither. With no dates the ecommerce reads cover the last 30 days ending today; say so. "This month" runs from the first of the month to today.
- `get_conversion_metrics` and `get_conversion_trends` take at most 30 days. For a longer range use `list_conversion_statistics` with `date_from`, `date_to` and `include_total_and_avg` set to 1, which adds `totalCountInDateRange` and `averagePerDayInDateRange`.
- Report each currency on its own line. Never add amounts across currencies or convert them.
- Money units differ by read, so read the field's own description:
  - Minor units (cents for USD), often a string: `total_revenue` in the campaign totals, the ecommerce revenue summary and the top products, and `amount` in the attributions. Show the `_formatted` field when there is one.
  - Main unit: `value` in a contact conversion (15.5 is 15.50) and `value` in `list_conversions`.
  - Not stated by the tool: the integer `conversionValue`, `totalValue` and `goalValue` in `list_conversion_statistics`. Quote `totalCount` and `percentToTarget` and do not label those amounts dollars or cents.
- A zero is a figure. A `null` or missing field was not computed for that request: say so instead of reporting 0.

## Conversions

- `list_conversions`: finds an id by name (`search`, case-insensitive). `limit` is at most 100, page with `offset`; `meta.total` is the full match count. `with_counts` set to 1 adds lifetime `total` and `total_last_30days` as strings, which answers "how many in the last 30 days" in one call.
- `list_conversion_statistics`: `ids` is a comma-separated string, left out for all conversions. It has no total: page with `limit` (at most 100) and `offset` until a page is shorter than `limit`. Each item has `totalCount` (lifetime), and when the conversion has an active goal target, `percentToTarget` and `conversionTargetStatusLabel`.
- `get_conversion_metrics` and `get_conversion_trends` take one `conversion_id`. For several conversions, one call each.
- Event counts of consecutive windows can be added; `uniqueContacts` cannot.

## Goals

- `list_business_goals_with_conversions`: each goal with its conversions inline. `count` on a conversion is lifetime, not in a window; `target` is a sentence such as "Reach 10 conversion count" or a value by a date; `totalActive` and `totalArchived` count the account's goals. `isArchived` set to 1 lists archived goals; `limit` is 1 to 100, `page` starts at 1; `search` matches the name. Leave `includeAssets` off for a progress question.
- Progress toward a target: `list_conversion_statistics` with the goal's conversion ids returns `percentToTarget` and `conversionTargetStatusLabel` for each conversion that has an active target. A conversion with no target has neither: say it has no target set rather than 0 percent.
- When a goal has no conversions, say so and show its name and state.

## Ecommerce

All four reads take `connectionId` for one store. Leave it out for every store; each revenue and customer answer then lists the stores with their names. To pick one by name, read the unfiltered answer and take its `connectionid` or `connection_id`.

- `get_ecom_revenue_summary`: `by_currency` is the total per currency, `by_connection` the split by store and currency (absent when `connectionId` is sent). `currency` filters to one ISO code such as `USD`. Orders counted are completed and recovered ones. Amounts are strings in minor units: show the `_formatted` fields. It gives no day-by-day series: for a trend, one call per window.
- `get_ecom_order_status_summary`: `orders_by_state` has a count for every state, and `total_orders` all of them. Two abandonment rates come back: `abandonment_rate` leaves open carts out, `abandonment_rate_effective_percent` counts them. Say which one you quote.
- `get_ecom_customer_behavior_summary`: customers per store as new (one order), repeat (more than one) and inactive (last order over 90 days before the window ends). A window of 90 days or less has no inactive customers: say that, not that there are none. `behaviorType` adds `additional_metrics` for one group; its `total_revenue_usd_segment_orders_in_period` is in main units and not converted, so it is US dollars only when every order is. A customer at several stores counts once per store in `total_customers`.
- `list_ecom_top_products`: `rankBy` is `revenue` (the default), `quantity` or `frequency`. Send `limit` yourself, since the tool text states two defaults. Page with `offset` until it passes `total_products_found`, which counts one entry per product per store. `total_revenue` is in minor units of the order currency and the product carries no currency: with more than one currency, say the ranking mixes them.

## One contact

- `list_contact_conversions` with `filters.subscriberid`: each row is one conversion event with `cdate`, `value`, `currency`, `conversion` (the conversion id; name it with `list_conversions`) and `converted_by_type`, which is `EcomOrder` for an order. `orders[cdate]` set to `DESC` puts the newest first; `limit` is at most 100 and `meta.total` is the full count. Hidden conversions are left out. Get the contact id from `list_contacts` with `filters.email`.
- It returns when and how much each conversion was worth, not what was in the order: say the products are not in these reads.
- `list_contact_conversion_attributions` takes the row's own `id` as `contact_conversion_id`, not the contact id. It lists how that conversion's amount was credited, with `revenue_generator_type` (for example `Campaign`), the credited record's id and the `amount` in minor units. Usually only order conversions have any; an empty list means none were credited.

## What these reads do not return

- Revenue or conversions ranked across all campaigns in one read. For "which campaign brought in the most", read `list_campaigns`, then `get_campaign_report_totals` for each campaign in question (a handful, not the whole account) and rank their `revenue`. Say which campaigns were compared.
- A conversion count or an order count split by campaign. Attribution credits one contact conversion at a time, and the conversion reads count events without a campaign. Say so and give the campaign's attributed revenue instead.
- The products inside one order, margins, profit, ad spend or return on spend.
- A goal's progress for a date window. A goal conversion's `count` is lifetime. Counts in a window come from the conversion reads.
- Revenue for a window inside one campaign: the campaign's `revenue` is lifetime and `null` in a window.

## Examples

### Example: top products this month

1. `list_ecom_top_products` with `startDate` the first of the month, `endDate` today, `rankBy` `revenue`, `limit` 10.
2. Reply with a table of name, units (`quantity`), orders (`frequency`) and `total_revenue_formatted`, the window stated, and a note when stores or currencies are mixed.

### Example: how are my goals doing

1. `list_business_goals_with_conversions` once: "Grow online sales" with the Purchase conversion, a target sentence and a lifetime count.
2. `list_conversion_statistics` with `ids` set to the Purchase id: `percentToTarget` and `conversionTargetStatusLabel`.
3. Reply with each goal, its target, the percent and status as returned, and that the count is lifetime.
