# Changelog

All notable changes to the ActiveCampaign plugin are documented here.
This project follows [Semantic Versioning](https://semver.org/).

## [0.3.3] - One connection with the ActiveCampaign connector

### Fixed
- **The plugin now uses the same MCP endpoint as the ActiveCampaign connector** (`https://mcp.app-us1.com/http`). People who add both the plugin and the connector see one set of ActiveCampaign tools instead of two, and installing the plugin no longer asks for an account-specific server URL. OAuth links the connection to your account on first use.

## [0.3.2] — Cursor support and campaign creation

### Added
- **Cursor support.** The plugin now installs as a full plugin in Cursor, with the ActiveCampaign skills and the MCP connection included. Sign in with your ActiveCampaign login on first use; no account URL to look up.
- **ActiveCampaign icon** so marketplace listings show the official ActiveCampaign mark.

### Fixed
- **Cursor now connects to ActiveCampaign on install.** Previously Cursor loaded the skills but not the MCP connection, so nothing worked until a server URL was added by hand. Installing now prompts you to sign in to ActiveCampaign and the connection is live after that.

### Changed
- **Campaign creation.** Your agent can now draft a new email campaign from a prompt, using your brand kit and images, rewrite the copy or tone of an existing campaign, copy a past campaign as a new draft, and change the subject line, preheader, or sender. Drafts land in your ActiveCampaign account for review. Sending and scheduling still happen in ActiveCampaign.

## [0.3.1] — claude.ai loader compatibility

### Fixed
- `.mcp.json` server type corrected from `"url"` to `"http"` (streamable HTTP), the valid remote type in the MCP config format. `"url"` is the Messages API connector format and was rejected by claude.ai's plugin loader; Claude Code tolerated it. Same endpoint, same transport — no server or install behavior changes.

## [0.3.0] — Agent Plugins standard adoption

### Added
- **Portable `plugin.json` manifest** at the repo root, conforming to the open [Agent Plugins specification v1.0.0](https://agent-plugins.org/), so the plugin is recognizable by any compliant client — not just Claude.
- **Portable `mcp.json`** at the repo root (Agent Plugins v1.0.0 MCP config) connecting compliant clients to ActiveCampaign's shared MCP endpoint, `https://mcp.app-us1.com/http`, via streamable HTTP; OAuth links the connection to your account on first use.
- `license` and `compatibility` frontmatter on all six skills per the [Agent Skills specification](https://agentskills.io/), flagging the ActiveCampaign MCP server requirement for clients installing the skills standalone.
- README: compatibility matrix (portable vs. Claude Code-specific components) and setup instructions for Codex, Cursor, and other Agent Skills / MCP clients.

### Changed
- README reframed from Claude-only to the cross-client Agent Plugins format.

### Notes
- Claude Code behavior is unchanged — `.claude-plugin/plugin.json`, `.mcp.json` (per-account URL via `userConfig`), commands, agents, and skills all work exactly as in 0.2.0. The portable `mcp.json` is used by Agent Plugins-compatible clients; Agent Skills-only clients configure the MCP server manually (see README Setup).

## [0.2.0] — launch preparation

### Added
- **Deals & CRM skill** — create/update deals, build and reorganize pipelines and stages, move deals between stages, bulk-reassign owners, manage deal notes, and model data with custom objects. All writes use a preview → confirm → execute → verify contract.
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

## [0.1.0] — initial internal version
- First version: 5 skills, 5 commands, 2 agents, MCP connection via `userConfig` URL.
