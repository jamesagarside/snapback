--- === SnapBack.browser ===
---
--- Reads a browser window's tab titles out of the accessibility tree.
---
--- This is the one place that knows how to get at per-window evidence for
--- Chromium browsers: every Chrome profile shares one process and one
--- application name, so the window's own AX subtree (its tab strip) is the only
--- public-API way to say which window is which. Tab titles are read, not URLs —
--- titles come straight out of the AX tree, no per-app AppleScript dictionary
--- and no Automation permission prompt.
---
--- The tree belongs to another process and can be deep, slow, or unavailable
--- (Chrome only builds it for accessibility clients, and a window on a
--- non-visible Space may not answer at all). Every call is therefore budgeted
--- and guarded: a window we can't read simply carries no tab evidence, and the
--- matcher falls back to its usual cascade. Repeated misses also cool the
--- reader down, so a Chrome whose tree never answers doesn't cost every
--- capture and every dock a quarter of a second per window.

local browser = {}

-- Chrome's tab strip sits two or three levels down; the cap is headroom, not
-- a target. Nodes and time are both bounded because AX queries are IPC.
local DEFAULT_MAX_DEPTH = 8
local DEFAULT_MAX_NODES = 400
local DEFAULT_BUDGET = 0.25 -- seconds

-- Wall clock, not os.clock: waiting on another process's accessibility tree
-- burns IPC time, not CPU time, and os.clock would never notice.
local function now()
    if hs and hs.timer and hs.timer.secondsSinceEpoch then
        return hs.timer.secondsSinceEpoch()
    end
    return os.clock()
end

-- Chrome (and Safari) expose tab strip buttons as AXRadioButton; other
-- Chromium builds have used AXTab. Both carry the tab's title in AXTitle.
local TAB_ROLES = {
    AXRadioButton = true,
    AXTab = true,
}

-- After this many unreadable windows in a row, stop asking for a while. The
-- tree may simply not be exposed on this Chrome/Hammerspoon build, and the
-- profile suffix in the title already carries the identity there. State is per
-- bundle: an app that never answers must not silence the one that does.
local MISS_LIMIT = 3
local COOLDOWN = 300 -- seconds
local misses, cooledUntil = {}, {}

--- Forget the cooldown and the miss count. Pass a bundle ID to clear one app,
--- or nothing to clear them all (config reload, feature toggled back on).
function browser.reset(bundleID)
    if bundleID then
        misses[bundleID], cooledUntil[bundleID] = nil, nil
    else
        misses, cooledUntil = {}, {}
    end
end

--- Tabs live inside an AXTabGroup. Reading only that subtree keeps the walk
--- out of the page's own accessibility tree, which is where the depth, the
--- time budget and the false positives (radio buttons in a web form) are.
local TAB_GROUP = "AXTabGroup"
local WEB_AREA = "AXWebArea"

--- The window's AX element. `hs.window:element()` isn't on every Hammerspoon
--- build, so prefer the module function and keep the method as a fallback.
local function windowElement(win)
    if hs and hs.axuielement and hs.axuielement.windowElement then
        local ok, el = pcall(hs.axuielement.windowElement, win)
        if ok and el then return el end
    end
    if type(win.element) == "function" then
        local ok, el = pcall(function() return win:element() end)
        if ok and el then return el end
    end
    return nil
end

-- Record the outcome of a walk: one unreadable window is a fluke, three in a
-- row means this app isn't going to answer.
local function record(bundleID, matched)
    if matched then
        misses[bundleID] = 0
        return
    end
    misses[bundleID] = (misses[bundleID] or 0) + 1
    if misses[bundleID] >= MISS_LIMIT then
        misses[bundleID] = 0
        cooledUntil[bundleID] = now() + COOLDOWN
    end
end

local read

--- Titles of the tabs open in this window, or nil when the tree can't be read.
--- The active tab is included, so a window is identified by everything it has
--- open, not just by what happened to be in front at save time.
---@param win hs.window
---@param opts table|nil {maxDepth, maxNodes, budget, bundleID}
---@return table|nil
function browser.tabTitles(win, opts)
    local bundleID = (opts and opts.bundleID) or "unknown"
    local until_ = cooledUntil[bundleID]
    if until_ and now() < until_ then return nil end

    local titles = read(win, opts)
    record(bundleID, titles ~= nil)
    return titles
end

--- One walk of the tree. Split out so tabTitles can record the outcome
--- without repeating it at every early return.
---@param win hs.window
---@param opts table|nil
---@return table|nil
--- Tabs inside one tab group: the walk that actually collects titles.
---@param group hs.axuielement
---@param maxDepth number
---@param maxNodes number
---@param deadline number
---@return table titles
local function collectFromGroup(group, maxDepth, maxNodes, deadline)
    local titles = {}
    local queue, head, visited = { { el = group, depth = 0 } }, 1, 0

    while head <= #queue and visited < maxNodes do
        local node = queue[head]
        head = head + 1
        visited = visited + 1

        local el = node.el
        local okRole, role = pcall(function() return el:attributeValue("AXRole") end)
        if okRole and TAB_ROLES[role] then
            local okTitle, title = pcall(function() return el:attributeValue("AXTitle") end)
            if okTitle and type(title) == "string" and title ~= "" then
                table.insert(titles, title)
            end
        end

        if node.depth < maxDepth and role ~= WEB_AREA then
            local okKids, kids = pcall(function() return el:attributeValue("AXChildren") end)
            if okKids and type(kids) == "table" then
                for _, kid in ipairs(kids) do
                    if kid then
                        table.insert(queue, { el = kid, depth = node.depth + 1 })
                    end
                end
            end
        end

        if now() > deadline then break end
    end

    return titles
end

function read(win, opts)
    opts = opts or {}
    local maxDepth = opts.maxDepth or DEFAULT_MAX_DEPTH
    local maxNodes = opts.maxNodes or DEFAULT_MAX_NODES
    local budget = opts.budget or DEFAULT_BUDGET

    local root = windowElement(win)
    if not root then return nil end

    local started = now()
    local deadline = started + budget
    local visited = 0

    -- Breadth-first looking for the tab strip, never descending into a web
    -- area: page content is deep, slow, and full of AXRadioButtons that have
    -- nothing to do with tabs. The first tab group that yields titles wins.
    local queue, head = { { el = root, depth = 0 } }, 1
    while head <= #queue and visited < maxNodes do
        local node = queue[head]
        head = head + 1
        visited = visited + 1

        local el = node.el
        local okRole, role = pcall(function() return el:attributeValue("AXRole") end)
        if okRole and role == TAB_GROUP then
            local titles = collectFromGroup(el, maxDepth, maxNodes, deadline)
            if #titles > 0 then return titles end
        elseif node.depth < maxDepth and role ~= WEB_AREA then
            local okKids, kids = pcall(function() return el:attributeValue("AXChildren") end)
            if okKids and type(kids) == "table" then
                for _, kid in ipairs(kids) do
                    if kid then
                        table.insert(queue, { el = kid, depth = node.depth + 1 })
                    end
                end
            end
        end

        if now() > deadline then break end
    end

    return nil
end

return browser
