---
description: Analyze contact list health, recent campaign engagement, and data quality with cleanup recommendations.
argument-hint: "[list name]"
---

# /audience-health

Analyze contact list health, recent campaign engagement, and data quality.

## Instructions

When the user runs `/audience-health`, produce a comprehensive health assessment of their contact database.

> **Server rule:** The MCP server does not compute aggregates or percentages, and you must not page the entire contact database to derive them. Use each `list_*` query's returned count for a given status filter (one call per turn per tool), and present those counts as-is. Do not turn them into percentages of a fabricated total, and do not compute an "average field completion %". Where you can only sample, label it clearly as a sample, not a measured rate.

### Steps

1. **List overview**: Use `list_lists` to get lists and the subscriber counts the API returns per list.

2. **Contact status counts**: Use `list_contacts` with `limit=1` and a `status` filter (1 = active, 2 = unsubscribed, 3 = bounced, 0 = unconfirmed), and report the `meta.total` each query returns. Present them as raw counts side by side — do not convert to percentages of a total.

3. **Tag analysis**: Use `list_tags` to assess tag usage qualitatively — how many tags exist, whether naming looks consistent, signs of ad-hoc/over-tagging.

4. **Custom field coverage**: Use `list_contact_custom_fields` to see what fields exist. You may `get_contact` on a *small sample* to illustrate which fields tend to be filled — present this explicitly as anecdotal sampling, never as an "average completion %".

5. **Recent campaign engagement**: One call to `run_campaign_performance_report` (`module=campaigns`, `explore=all_campaigns_performance`) with the last 30 days in `params` (`view_distinct_campaigns_event_date_start` / `_end`), columns `campaign_name`, `last_sent_date`, `total_sends`, `unique_total_opens`, `unique_subscriber_clicks`, sorted by `last_sent_date` DESC. Show each campaign's own numbers as returned. The tools can't list which contacts are dormant (`list_email_activities` filters only by contact or field id), so say that and point to building a segment in AC.

6. **Present the health report** in this format:

```
## Audience Health Report

### Contact Status (counts as returned per status query)
| Status | Count |
|--------|-------|
| Active | [N] |
| Unsubscribed | [N] |
| Bounced | [N] |
| Unconfirmed | [N] |
(Raw counts from each filtered query — not percentages of a total.)

### Lists
| List | Subscribers (as returned) | Notes |
|------|---------------------------|-------|
| ...  | ...                       | ...   |

### Recent Campaign Engagement (last ~30 days, per campaign)
| Campaign | Last sent | Sends | Unique opens | Unique clicks |
|----------|------|-------|--------------|---------------|
| ...      | ...  | ...   | ...          | ...           |
> Dormant and engaged contacts can't be listed or counted through MCP. Build a segment in AC for those.

### Data Quality
- **Custom fields defined**: [N]
- **Fields that looked sparsely filled in the sample**: [names] (anecdotal, from sampled contacts)

### Tag Organization
- **Total tags**: [N]
- **Naming consistency**: [qualitative read]
- **Suggestions**: [specific tag cleanup recommendations]

### Recommendations

#### Immediate Actions
1. **Review bounced contacts** — [N, the returned count] bounced contacts can hurt deliverability
2. [Other immediate action]

#### Short-term Improvements
1. **Re-engagement campaign** — for contacts who haven't engaged, using a dormant segment built in AC
2. [Other improvement]

#### Long-term Strategy
1. **Sunset policy** for long-inactive contacts
2. [Other strategic recommendation]

### Not measured here
- Percentages, averages, and contact-level engagement (who is dormant, segment sizes) aren't available via MCP — build a segment in AC or use native reporting for those.
```

### Handling edge cases
- If the contact database is small (<100), focus on data quality and growth opportunities rather than campaign engagement
- If no campaigns were sent in the last 30 days, skip the engagement section and note that engagement data will build once campaigns go out
- If custom fields aren't being used, recommend key fields to add for better segmentation

### Arguments
- `/audience-health` — full health report
- `/audience-health [list name]` — focus on a specific list
