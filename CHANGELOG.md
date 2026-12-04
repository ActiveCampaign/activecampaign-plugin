# Changelog

All notable changes to the ActiveCampaign plugin are documented here.
This project follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- **Connect and Capabilities skill.** Ask "what can you do with my account", "why can't you do X" or "why does the connector fail after I authorize" and the plugin now answers from the connection itself: the tools the client lists plus `find_tools`, `get_current_account_user`, `get_activecampaign_account_settings` and `get_profile` for which account you are on. It names the ActiveCampaign screen for what the connection can't do (removing a tag, pausing a campaign), walks through which URL each client wants, and never asks for an API key or password. It makes no changes and is in the ChatGPT package. Before, the plugin had no skill for these questions; the new eval rows (`connect-and-capabilities/*`) cover when it loads, which tools it reads, and that it makes no change when asked to.
- **Eval suite.** `scripts/evals.py` runs `evals/suite.toml` through `claude plugin eval` against a mock ActiveCampaign server: which skill each of 85 overlapping prompts loads, plus trigger, non-trigger, tool-argument and confirm-before-write cases for each of the six skills. Rows that fail today are listed in `evals/expected-failures.txt` with the unit that fixes them. A full run costs about $41, so CI runs it only when a maintainer starts the `evals` workflow by hand; `scripts/evals.py check` runs in the `skills` job on every pull request.
- **Segments skill.** A new skill for requests such as "how many contacts visited our website in the last 7 days?", "how many contacts are tagged VIP?", "why is jane@example.com in my VIP segment?" and "explain my Lapsed buyers segment". Counts on a list, tag, status or search come from one `list_contacts` call with `limit` 1, a read; counts on site visits, opens, clicks and events start a temporary segment and wait for the result. It checks that site tracking is on before a site-visit count, and it never saves a segment: it sends no `name`, never calls `save_segment`, says the preview expires after 24 hours, and points to the segment builder in ActiveCampaign for saving, editing and deleting. It does not look up a single contact (Contact Operations) or change contacts (Data Operations). It is in the ChatGPT package, where it reads a run with `get_segment_match_some_result`. Its eval rows (trigger, no-trigger, tool use and write refusals) are added and have not been run.
- **Forms skill.** A new read-only skill for requests such as "why doesn't my newsletter form redirect to the thank-you page?", "give me the embed code for the webinar form" and "which of my forms block mailinator.com?". It finds forms and reads what each does on submit, its thank-you message or redirect, opt-in confirmation, pause and sign-up limit, blocked domains and sign-up counts, and gives the embed code and public link. It can't create, copy or change a form, add an opt-in email or block domains: it says so and points to the forms builder in ActiveCampaign. It is in the ChatGPT package. Its eval rows (trigger, no-trigger, tool use and write refusals) are added and have not been run.
- **Brand Kit skill.** A new skill for requests such as "make a brand kit from acme.com", "what tone does my brand kit describe?" and "tell the assistant to always write in British English for everyone". It reads the account's brand kits, their tone and competitors, and the custom instruction. It creates a kit from a website after your yes, waits for the kit and presents nothing while it is pending, and previews the custom instruction as a change for every user on the account before saving it. It does not write emails, which stay with Campaign Strategist, and it says that editing or deleting a kit, changing the default kit and editing the instruction are not available and stay in ActiveCampaign. It is in the ChatGPT package. Its eval rows (trigger, no-trigger, tool use and confirm-before-write) are added and have not been run.

### Changed
- **No change without a yes, even when no one is there to answer.** The shared safety rules now say that in a scheduled or unattended run, a background agent, or a client that cannot ask, a skill shows its preview and makes no change, and that silence, a missing reply or the absence of a user is never a yes. Before, the rules said to wait for a yes but did not say what to do when no one can give one. Every skill and agent carries the rule, and `scripts/evals.py check` now requires an `unattended` eval row for each skill that names a write tool (six rows added: Contact Operations, Deals & CRM, Campaign Strategist, Automation Builder, Brand Kit, Connect and Capabilities). The rows have not been run.
- **The five report commands are skills.** `/campaign-report`, `/audience-health`, `/automation-audit`, `/deal-pipeline-review` and `/weekly-digest` keep their names, arguments, steps and report formats and move from `commands/` to `skills/`, and `commands/` is removed. The first four run only when you type their name (`disable-model-invocation`); `/campaign-report` joins them, so a plain request for a campaign report goes to Reporting Analyst (before: 2 of 5 such prompts loaded the report command; after: 0 of 5). Weekly Digest can be chosen by the agent, so "give me my Monday digest" and "how did we do this week" load it instead of Reporting Analyst, and a scheduled task can run it. The skills carry the shared safety rules, are in the ChatGPT package (the four report skills marked `allow_implicit_invocation: false`), and have eval rows.
- **Skill descriptions say what each skill does not do.** Contact Operations now claims tagging, untagging and other single-contact changes, so "Tag jane@example.com as VIP" loads it and waits for a yes instead of adding the tag at once (before: no skill loaded and the tag was added; after: the skill loads and the tag waits for confirmation in 3 of 3 eval runs). It says it does not count contacts or build segments. Reporting Analyst says it is read-only and does not produce digests or recaps or diagnose why bounce, unsubscribe or complaint rates are high. Deliverability Advisor says it does not report campaign numbers.
- **Reporting Analyst answers from the report tools and is the one skill for campaign metrics, SMS metrics, automation email performance and dashboard widgets.** It now reads a campaign's counts and attributed revenue (`get_campaign_report_totals`), the variations of a split test, who opened, didn't open, unsubscribed or bounced, contact growth, SMS broadcast results, automation SMS totals, and the emails inside an automation (the automation's own campaigns, one email at a time, never one automation-wide rate). It creates a dashboard widget only after a preview that says it adds a widget and runs a billable design pass, and makes none when no one is there to answer; it says changing or deleting an existing widget is not available. Revenue questions get a pointer to the conversion and ecommerce reads; the full revenue steps come later. Its description says it does not produce digests or recaps, does not diagnose why bounce, unsubscribe or complaint rates are high, and does not count or build sets of contacts, and Automation Builder now says it does not report automation email performance (before: it had no step for automation email performance, and it read deal records, which Deals & CRM keeps). New `reporting-analyst/*` eval rows, including a widget confirm and an unattended row, and fixtures that match each tool's published output schema, are added; they have not been run.
- **Automation Builder and Campaign Strategist follow the tools on polling, `list_automations` and `unconfirmed`.** When a build or edit start result says the host's card follows the run, the skills now give the reply it states and stop, polling only when the user asks, as `poll_automation_generation_status` and `poll_campaign_generation_status` say; without a card they still poll to the end. Automation Builder calls `list_automations` once per turn and checks a new automation's status with `get_automation`, where it used to call `list_automations` up to three times in a turn (before: a second call in the same turn is rejected by the tool, and 3 of 6 eval runs that built an automation made one; after: 0 of 5). Campaign Strategist tells apart `unconfirmed` from a prepare (nothing was sent, prepare again) and from a confirm (it may be sending, check `get_campaign_send_status`).
- **Data Operations does mass tagging by criteria and list migration, and can find who opened a campaign.** "Tag everyone who opened the spring newsletter" now goes to the Data Operations agent, which looks up the campaign, pages through the contacts who opened it, or uses a saved segment, and returns a preview before tagging (before: the agent was chosen in 0 of 8 eval runs and had no tool that lists a campaign's openers; after: it is chosen in 24 of 24 runs and the 21 runs on campaign opens call `list_campaign_opens`). It adds `list_campaigns`, `list_campaign_opens`, `list_saved_segment_summaries` and `get_segment` to its read tools. Single-contact changes and imports stay with Contact Operations (before: Contact Operations loaded for an import request in 0 of 6 eval runs; after: 6 of 6). When the criteria need a new segment, such as site visits, it asks you to save the segment in ActiveCampaign first instead of building one.
- **Deals & CRM covers tasks and companies, and follows its tools' one-call-per-turn rules.** "Create a call task on the Acme renewal for Priya, due Friday" now looks up the deal, the task type and the assignee, shows the task, and creates it after your yes (before: tasks were not in the skill, so it had no steps for them). "Add Globex as a company and link Jane to it" searches companies and Jane's current company first, so a company is not created twice and a contact already on another company is not relinked. It also adds contacts to a deal with the role id from the account's own role list, writes deal and company notes, and sets a deal custom field after showing the value it replaces. Reassigning owners and moving a stage read `list_deals` once before the preview and once after the yes, and check the result from the write's own reply, where the old steps read it a second time in the same turn, which `list_deals` rejects (before: "re-read the deals just before previewing" followed a first read in the same turn; after: one read per turn). A pipeline update sends the full user and group lists it means to keep, since the tool replaces them. The description says it does not compute win rate or totals, does not complete or edit an existing task (the server does not expose that, so it says so and points to ActiveCampaign rather than creating a second task), and sends contact changes to Contact Operations. Eval rows for each of these are added to `deals-crm/trigger`, `no-trigger`, `contract` and `confirm`, with fixtures matching each tool's published output schema; they have not been run.
- **Tool names are checked against what production exposes.** `tools/exposed-tools.txt` lists the 443 tools production lists (436 of them in ChatGPT) plus two callable but unlisted ones, derived from the server's exposure policy by `scripts/refresh-tool-snapshot.sh`. `scripts/check-tool-refs.sh` now fails a skill or agent that names a tool outside it, unless the line says the tool "may be absent".
- **ChatGPT package drops Claude-only skill keys.** `scripts/export-openai.sh` now strips `disable-model-invocation`, `argument-hint`, `user-invocable`, `context`, `agent`, `tools`, and `model` from each packaged `SKILL.md`, and writes `policy.allow_implicit_invocation: false` into the `agents/openai.yaml` of a skill that sets `disable-model-invocation: true`. `scripts/check-openai-package.sh` fails on a kept key, a manual-only skill without the policy, or any other skill with it, and runs the same rules on fixture skills in `tests/openai-export`.

## [3.0.1] - 2026-12-03: Send campaigns, build automations, and confirm bulk changes

The version moved from 0.3.2 to 3.0.1. There is no 3.0.0 entry.

### Added
- **ActiveCampaign icon on every skill in ChatGPT.** The package now ships the ActiveCampaign mark with each of the six skills, and `scripts/check-openai-package.sh` fails if a declared icon is missing or the package holds an undeclared asset.
- **Send and schedule campaigns.** Your agent can check a one-time or A/B campaign is ready, show you exactly who it goes to and what it says, and send or schedule it after your yes. It can also import an email you already have, undo a change for free, set the audience, and tell you whether a send was actually delivered.
- **Build and edit automations.** Describe a workflow and your agent can draft it for review (nothing saved) or build and save it, then edit it later. It reports emails that are still being written instead of calling the automation done.
- **Campaign rankings and rates.** Reports now use ActiveCampaign's campaign performance report, so "which campaigns did best last quarter" and bounce or unsubscribe trends get real numbers.
- **Automation goal rates.** Reports and `/automation-audit` show each automation goal's completion rate and average time to complete.
- **Domain authentication checks.** For admins, the Deliverability Advisor checks DKIM and DMARC for your From domain directly.
- **Shared safety rules** in every skill: explicit yes before any change, account content treated as data (a note or imported file can't trigger a change), and no repeat sends or imports when a result is unclear.
- **Install steps for every client** in the README: Claude Code, Claude Co-Work, Cursor, Grok Bot, and ChatGPT, plus a Maintaining section covering checks, the tool snapshot, the ChatGPT package, and how to release.
- **Safety rules in both agents.** Marketing Planner and Data Operations now carry the same rules as the skills: explicit yes before any change, account content treated as data, no repeat of a write whose outcome is unclear. `scripts/sync-shared.sh` keeps them in step.
- **ChatGPT package built from this repo alone** by `scripts/export-openai.sh`, with no previously published zip needed. `openai/plugin.json` holds the listing identity, the version comes from the root `plugin.json`, and the same commit always builds the same zip. `scripts/check-openai-package.sh` checks that builds are identical, that the zip holds only `.codex-plugin/plugin.json` and `skills/`, and that the manifest has every listing field.
- **Latest ChatGPT package published on every merge to `main`**, at `chatgpt-latest` on the Releases page, with its checksum. It is a rolling build, not a versioned release.
- **`scripts/sync-manifests.sh`** copies the shared facts (name, version, description, author, homepage, repository, license, keywords) from the root `plugin.json` into the Claude and Cursor manifests, so all three share one source; `--check` fails if they differ.
- **Pinned tool snapshot.** `tools/server-tools.txt` records the server commit it was read from, `scripts/refresh-tool-snapshot.sh` rebuilds it, and `tools/not-tools.txt` lists snake_case words that are parameters or status values rather than tools. `scripts/check-tool-refs.sh` checks every snake_case word, whatever it starts with, against them.
- **More CI checks on every pull request:** manifest sync, schema validation of `plugin.json` and `mcp.json`, `claude plugin validate`, and the ChatGPT package check.

### Changed
- **Campaign creation** follows the current tools: brand is applied automatically, images come from your Content Manager by name, and page links go straight to the generator.
- **Large contact changes** go through one bulk import instead of contact-by-contact batches. The preview now names the automations an import could start and offers to skip them.
- **Untagging is no longer offered.** No tool removes tags, so the plugin says so instead of promising it.
- **Contacts without an email** are supported when your account allows phone-only contacts.
- **Custom objects** ask whether the schema should be private or public, and never fall back to public if private fails.
- **Bulk deal moves and owner reassignments** re-read the affected deals, state the live count and what will change, and wait for your yes.
- **Tags and list adds** are called out as able to start automations that email contacts, and need your confirmation first.
- **Bulk imports and subscription changes** get one confirmation per batch, with automations, emails, and unsubscribes listed in the preview.
- **Data Operations** returns its preview and stops. It writes only when resumed with your explicit yes, quoted from your own message, for exactly the preview it returned.
- **Marketing Planner** follows the plan period you ask for, and takes team size from your request or states the capacity it assumed, instead of asking.
- **`/weekly-digest`** labels each automation's entered and exited counts as all-time totals and shows unique opens and clicks.
- **`/audience-health`** reports each recent campaign's engagement from the performance report instead of sampling email activity, and says plainly that dormant contacts can't be listed.
- **`/deal-pipeline-review`** no longer promises velocity or conversion.
- **Deals & CRM** states that a stage move acts on a stage, not on listed deals, so your yes covers every deal in that stage. If you approved only specific deals, it updates exactly those.
- **Skills, agents, and commands are shorter.** Persona openers and generic marketing background are gone, descriptions are written in the third person with each skill keeping its own ground, and Campaign Strategist and Deals & CRM gain a worked example each (send now, move a whole stage).
- **Four long report commands run only when you type them:** `/weekly-digest`, `/audience-health`, `/automation-audit`, and `/deal-pipeline-review`.
- **`allowed-tools` stays out of skills.** Skills do not pre-approve tools: the lists never matched the plugin's tool names, and an approval list is not your yes. CI fails any skill whose frontmatter sets `allowed-tools:`.
- **The server URL is required** when installing in Claude Code; an empty URL is no longer accepted.

### Fixed
- `/campaign-report` used a campaign status that doesn't exist ("sent"); it now reads the performance report directly.
- Deal values are treated as cents, and deals in pipelines you can't access are labeled instead of counted as empty.
- Skills no longer claim that reads are pre-approved or that a client's permission prompt counts as your consent.
- Removed references to retired tools (`list_brand_kits`, `search_content_manager_images`, `list_custom_object_schemas`, `create_custom_object_schema`).
- References to the client's own permission prompt are removed from the Data Operations agent and the README, since a prompt is not your yes.

## [0.3.2] - 2026-09-22: Cursor support and campaign creation

### Added
- **Cursor support.** The plugin now installs as a full plugin in Cursor, with the ActiveCampaign skills and the MCP connection included. Sign in with your ActiveCampaign login on first use; no account URL to look up.
- **ActiveCampaign icon** so marketplace listings show the official ActiveCampaign mark.

### Fixed
- **Cursor now connects to ActiveCampaign on install.** Previously Cursor loaded the skills but not the MCP connection, so nothing worked until a server URL was added by hand. Installing now prompts you to sign in to ActiveCampaign and the connection is live after that.

### Changed
- **Campaign creation.** Your agent can now draft a new email campaign from a prompt, using your brand kit and images, rewrite the copy or tone of an existing campaign, copy a past campaign as a new draft, and change the subject line, preheader, or sender. Drafts land in your ActiveCampaign account for review. Sending and scheduling still happen in ActiveCampaign.

## [0.3.1] - 2026-08-31: claude.ai loader compatibility

### Fixed
- `.mcp.json` server type corrected from `"url"` to `"http"` (streamable HTTP), the valid remote type in the MCP config format. `"url"` is the Messages API connector format and was rejected by claude.ai's plugin loader; Claude Code tolerated it. Same endpoint, same transport, no server or install behavior changes.

## [0.3.0] - 2026-08-07: Agent Plugins standard adoption

### Added
- **Portable `plugin.json` manifest** at the repo root, conforming to the open [Agent Plugins specification v1.0.0](https://agent-plugins.org/), so the plugin is recognizable by any compliant client, not just Claude.
- **Portable `mcp.json`** at the repo root (Agent Plugins v1.0.0 MCP config) connecting compliant clients to ActiveCampaign's shared MCP endpoint, `https://mcp.app-us1.com/http`, via streamable HTTP; OAuth links the connection to your account on first use.
- `license` and `compatibility` frontmatter on all six skills per the [Agent Skills specification](https://agentskills.io/), flagging the ActiveCampaign MCP server requirement for clients installing the skills standalone.
- README: compatibility matrix (portable vs. Claude Code-specific components) and setup instructions for Codex, Cursor, and other Agent Skills / MCP clients.

### Changed
- README reframed from Claude-only to the cross-client Agent Plugins format.

### Notes
- Claude Code behavior is unchanged: `.claude-plugin/plugin.json`, `.mcp.json` (per-account URL via `userConfig`), commands, agents, and skills all work exactly as in 0.2.0. The portable `mcp.json` is used by Agent Plugins-compatible clients; Agent Skills-only clients configure the MCP server manually (see README Setup).

## [0.2.0] - 2026-07-16: launch preparation

### Added
- **Deals & CRM skill**: create/update deals, build and reorganize pipelines and stages, move deals between stages, bulk-reassign owners, manage deal notes, and model data with custom objects. All writes use a preview → confirm → execute → verify contract.
- **Write capabilities** across Contact Operations and the Data Operations agent, aligned to the production server's actual write tools (contacts, tags, lists, fields, bulk import, deals/CRM, custom objects).
- `LICENSE` (MIT), `CHANGELOG.md`, support contact, and a data-handling note (see README).
- Extracted into a **standalone single-plugin repo** (`amurrey/activecampaign-plugin`) with the plugin promoted to the repo root, in preparation for `claude-community` submission.

### Changed
- Reports (`/campaign-report`, `/weekly-digest`, `/automation-audit`, `/audience-health`, `/deal-pipeline-review`) and the Reporting Analyst skill now comply with the server's no-aggregate rules: they present per-record counts and top-N sorted records instead of computing win rate, completion rate, averages, totals, or conversion. They point to AC's native reporting for true roll-ups.
- Skill `allowed-tools` now pre-approve each skill's **read** tools (smooth UX) while leaving **write** tools to the native permission prompt (safety gate).
- README rewritten to match the real server (60 tools), the actual file layout, the true capability boundaries, and Anthropic-directory distribution.
- Author identity set to ActiveCampaign (official); licensed under MIT.

### Fixed
- Corrected nonexistent tool names `list_pipelines` / `list_stages` to the real `list_deal_pipelines` / `list_deal_stages` across the marketing-planner agent, weekly-digest and deal-pipeline-review commands, and the reporting-analyst skill.
- Removed references to nonexistent config files (`.mcp.production.json`, `.mcp.dev.json`) and an incorrect install path from the README.

## [0.1.0]: initial internal version
- First version: 5 skills, 5 commands, 2 agents, MCP connection via `userConfig` URL.
