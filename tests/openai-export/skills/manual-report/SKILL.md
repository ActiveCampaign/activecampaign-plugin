---
name: manual-report
description: Fixture for the ChatGPT export check. Runs only when the user asks for it by name.
license: MIT
compatibility: Requires a connection to an MCP server.
disable-model-invocation: true
argument-hint: "[list name]"
user-invocable: true
context: fork
agent: fixture-agent
tools:
  - list_contacts
  - list_tags
model: opus
metadata:
  model: kept
---

# Manual report

Steps for a report the user asks for explicitly.
