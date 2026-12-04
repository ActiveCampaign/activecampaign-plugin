---
name: manual-conflict
description: Fixture for the ChatGPT export check. Runs only when the user asks for it by name, and its openai yaml allows implicit invocation.
license: MIT
disable-model-invocation: true
---

# Manual conflict

A manual-only skill whose source yaml contradicts the manual-only rule; the export must refuse it.
