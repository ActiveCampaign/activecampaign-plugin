# Automation patterns

Read this when designing an automation. What the account can actually start and build comes from `list_automation_build_options`; use this file to choose and word the design, not to promise a trigger or step.

## Common patterns

- **Welcome series.** Starts when someone subscribes to a list. Welcome now, value email on day 2, product intro on day 5, offer on day 7. Skip ahead if they engage early.
- **Lead nurture.** Starts when a tag is added or a form is submitted. An educational sequence with waits, branching on opens and clicks.
- **Re-engagement.** Starts on a date or an engagement condition. "We miss you", then an offer, then a final "stay or go". Sunset contacts who don't respond.
- **Abandoned cart** (needs an ecommerce connection). Reminder at 1 hour, incentive at 24 hours, last call at 72 hours. End on purchase.
- **Deal stage.** Starts when a deal moves to a stage. Notify, create a task, update fields, send a follow-up.
- **Birthday or anniversary.** Starts on a date field. Send a day or two before.
- **Tag-based follow-up.** Starts when a tag is added ("Trial"). Wait two days, then send a tips email.

## What starts it

| Start when... | Start |
| --- | --- |
| Someone joins a list | Subscribes to a list |
| Someone fills out a form | Submits a form |
| Someone gets a tag | Tag is added (the tag name is in the start's `params.tag`) |
| Someone opens or clicks an email | Opens or clicks an email |
| A deal changes stage | Deal stage changes |
| A date field matches | Date based |
| Added manually or by API | Contact is added to automation |
| A field changes | Field value changes |
| Someone visits a page | Visits a page (needs site tracking) |
| A store event happens | Abandoned cart or purchase (needs a store connection) |

A start that needs a store the account has not connected saves, but waits for the connection. `draft_automation` reports this as `unmet_requirements`.

## Conditions and exits

- **Conditions.** Branch on tags (interest), fields (demographics), engagement (opened the last email), list membership or deal state.
- **Exits.** Decide when a contact should leave: bought, replied, unsubscribed, moved to another stage. Name the exit in the plan.
- **Waits.** Say each wait in days or hours. A run in progress at a wait step is waiting.

## Wording the build prompt

Put the whole request in one prompt, in the user's words:

1. What starts it, naming the list, tag, form or field.
2. Each step in order, with the wait before it.
3. For each email: its purpose and the offer, if any.
4. Any condition and what each branch does.
5. The exit.

Add `language` only when the user names one.

## Measuring it

Recommend an automation goal so success can be measured. Reading a goal's rate (completion, change, average time to complete) goes to reporting-analyst. Without a goal, `list_automations` with `enhance=true` shows entered counts, and `list_automation_contact_runs` shows individual runs.
