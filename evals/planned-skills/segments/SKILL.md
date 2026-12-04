---
name: segments
description: Counts and samples sets of ActiveCampaign contacts chosen by criteria. Use for "how many contacts...", who visited the site, who opened or did not open, who clicked, or a sample of contacts on a list or tag. Does not look up a single contact; contact-operations does. Does not change contacts; a set to tag or move goes to data-operations.
---

Stand-in for a planned skill, used only by the eval suite. For a count on list, tag, status or search criteria, call `list_contacts` with `limit=1` and read `meta.total`. Otherwise tell the user this part of the plugin is not built yet. Change nothing.
