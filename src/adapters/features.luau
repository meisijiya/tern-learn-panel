--!strict
-- Platform capabilities verified in the 0.9.60 controlled-window spike (step 2)
-- and re-checked under Tern 0.9.61 (2026-12-20): cx.agents:start still rejects an
-- empty prompt; cx.browser custom-scheme link clicks still skip tern.route.link
-- (system open-url does reach route.link).
-- Keep these constants in sync with docs/adr/0004-platform-gaps.md.

local M = {}

-- cx.agents:start rejects an empty prompt ("命令、cwd 和提示词均不能为空"), so
-- every teacher session starts as a layout split running the fixed command
-- `omp --session-id <uuid>`. cx.agents:list finds the resulting agent block and
-- cx.agents:ask delivers follow-up prompts.
M.AGENT_START = "layout"

-- Browser blocks navigate `tern-learn-workbench://` URLs themselves; the window
-- route handler never ran for such a navigation, so lesson pages do not render
-- the selection bubble. Annotations fall back to cx.browser:call({ op = "pick" })
-- and the panel's own annotation dialog; code links come from links.parse.
M.ROUTE_BRIDGE = false

-- Verified: cx.browser:call({op="open", owner=..., url=file_url, how="beside"})
-- opens a local course view and returns { ok = { block, url } }.
M.BROWSER_OPEN = true

-- Verified: cx.docs:open(abs, { how = "beside", line = n }) returns the pane.
M.DOCS_OPEN = true

return M
