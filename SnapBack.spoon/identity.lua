--- === SnapBack.identity ===
---
--- Window identity: evidence that tells apart two windows of the same app when
--- the app name and the window title are not enough. Chrome is the case that
--- motivated this: every profile runs in one process, so every window reports
--- `Google Chrome`, and the title is just the active tab's title — which two
--- profiles routinely share ("New Tab", "Gmail"). Restoring a layout then puts
--- the personal window where the work window was.
---
--- Two kinds of evidence ride along on a saved window record:
---
---  * `identity` — an exact key string (a user-supplied hook, or any app
---    specific reader). Matched by equality, so it is cheap and unambiguous.
---  * `tabs`     — a browser window's tab titles, reduced to short hashes.
---    Matched by overlap, because tabs are opened and closed between saving
---    and restoring; an exact set match would be too strict to be useful.
---
--- Pure Lua — no Hammerspoon, no I/O — so the scoring is testable.

local identity = {}

--- Bundles that report every window under the same application name. Chrome,
--- Edge, Brave, Arc and friends run every profile inside one process, which is
--- why `win:application()` can't separate them.
identity.chromiumBundles = {
    ["com.google.Chrome"] = true,
    ["com.google.Chrome.canary"] = true,
    ["com.google.Chrome.beta"] = true,
    ["com.google.Chrome.dev"] = true,
    ["org.chromium.Chromium"] = true,
    ["com.brave.Browser"] = true,
    ["com.microsoft.edgemac"] = true,
    ["com.microsoft.edgemac.beta"] = true,
    ["company.thebrowser.Browser"] = true, -- Arc
    ["com.vivaldi.Vivaldi"] = true,
    ["com.operasoftware.Opera"] = true,
}

--- The browser names Chrome and its relatives put before the profile suffix,
--- lowercased. Kept separate from the bundle list because the title uses the
--- product name, not the bundle.
identity.browserNames = {
    ["google chrome"] = true,
    chrome = true,
    ["chrome canary"] = true,
    chromium = true,
    ["brave browser"] = true,
    ["microsoft edge"] = true,
    arc = true,
    vivaldi = true,
    opera = true,
}

--- How much tab overlap counts as the same window: intersection over the
--- smaller tab set. Below this, tabs are treated as no evidence rather than as
--- a weak hint — pairing the wrong window is worse than falling through to
--- title matching, because a wrong move is silent.
identity.tabsThreshold = 0.5

--- Tabs are only evidence once the smaller set has at least this many. A lone
--- "New Tab" window would otherwise score a perfect match against every other
--- single-tab window.
identity.tabsMinCount = 2

--- How many tabs per window we store. A window with 40 tabs is still one
--- window; capping keeps the JSON readable and the comparison cheap.
identity.tabsLimit = 24

--- 32-bit djb2, printed as hex. Stability across save/restore matters, not
--- cryptographic strength — this only has to tell tab titles apart locally.
--- Written with arithmetic only: Hammerspoon runs LuaJIT (Lua 5.1), where the
--- bitwise operators don't exist.
---@param s string
---@return string
function identity.hash(s)
    local h = 5381
    for i = 1, #s do
        h = (h * 33 + s:byte(i)) % 4294967296
    end
    return string.format("%08x", h)
end

--- Lowercase, collapse whitespace, trim — so "Gmail  - Google Chrome" and
--- "gmail - google chrome" hash the same. Unread counts and other counters are
--- deliberately left in: two windows differing only by a counter are
--- indistinguishable anyway, and stripping them merges unrelated titles.
---@param s string|nil
---@return string
function identity.normalizeToken(s)
    if type(s) ~= "string" then return "" end
    local out = s:lower():gsub("%s+", " ")
    return (out:gsub("^%s*(.-)%s*$", "%1"))
end

--- Chrome appends the profile to a window's title when more than one profile
--- is in use:
---
---   Inbox - Google Chrome — Work
---
--- That suffix is the profile key we want — it survives restarts, it doesn't
--- depend on which tab is in front, and it needs no accessibility permission.
--- What precedes it is the title the user actually recognises.
---
--- Three details are deliberately loose, because they differ between builds and
--- a missed profile is a silent wrong restore:
---
---  * the separator is usually a typographic dash — em dash on most builds, en
---    dash on others — so the UTF-8 range is matched, not one glyph, with a
---    plain ` - ` as the last resort;
---  * the browser name before it is checked against known names as well as the
---    app's own name, since `hs.application:name()` and the title don't always
---    agree ("Chrome" vs "Google Chrome");
---  * nothing is accepted unless that browser name is there, so a tab title
---    that merely contains a dash is not mistaken for a profile.
---@param title string|nil
---@param appName string|nil e.g. "Google Chrome"
---@return table|nil {tab = string, profile = string}

--- Longest profile name accepted, in bytes (UTF-8 names are 2-3 bytes per
--- character). Long enough for an address, short enough that a sentence after a
--- dash isn't mistaken for a profile.
local MAX_PROFILE_BYTES = 128

-- Split "<tab title> - <Browser> <sep> <profile>" and keep it only when
-- <Browser> is a name we know (or the app's own name).
local function profileParts(head, profile, appName)
    if not head or profile == nil then return nil end

    profile = identity.normalizeToken(profile)
    -- Bytes, not characters: a profile named in Chinese, or after a long work
    -- address, runs past 64 bytes without being unusual
    if profile == "" or #profile > MAX_PROFILE_BYTES then return nil end

    -- The greedy head keeps the space before the separator; trim it before the
    -- browser-name check, or the tail never matches
    head = (head:gsub("%s+$", ""))

    local tabTitle, browser = head:match("^(.*)%s+%-%s+([^%-]+)$")
    if not tabTitle then return nil end

    browser = identity.normalizeToken(browser)
    if not identity.browserNames[browser]
       and not (type(appName) == "string" and browser == identity.normalizeToken(appName)) then
        return nil
    end

    -- Trim only: the tab title is matched against another copy of itself and
    -- shown in logs, so keep its case
    return { tab = (tabTitle:gsub("^%s*(.-)%s*$", "%1")), profile = profile }
end

-- Try every separator from the right, and take the rightmost split that leaves
-- a known browser name in front of it. The rightmost is the common case; the
-- loop is for profiles that themselves contain a separator ("Work - US"), where
-- the last " - " belongs to the profile, not to the browser boundary.
local function splitAtSeparator(title, pattern, appName)
    local seps, init = {}, 1
    while true do
        local s, e = title:find(pattern, init)
        if not s then break end
        table.insert(seps, { s = s, e = e })
        init = e + 1
    end

    for i = #seps, 1, -1 do
        local sep = seps[i]
        local parts = profileParts(title:sub(1, sep.s - 1), title:sub(sep.e + 1), appName)
        if parts then return parts end
    end
    return nil
end

function identity.chromiumTitleParts(title, appName)
    if type(title) ~= "string" or title == "" then return nil end

    -- Typographic dashes first: \226\128\144-\149 is U+2010–U+2015 in UTF-8
    -- (hyphen, en dash, em dash, horizontal bar and friends). Some builds
    -- separate with a plain " - " instead.
    return splitAtSeparator(title, "\226\128[\144-\149]", appName)
        or splitAtSeparator(title, "%s%-%s", appName)
end

--- Reduce a window's tab titles to a sorted, de-duplicated list of hashes.
--- Returns nil when nothing usable is left, so callers can just omit the field.
---@param titles table|nil array of tab titles
---@param limit number|nil
---@return table|nil
function identity.fingerprint(titles, limit)
    if type(titles) ~= "table" then return nil end
    limit = limit or identity.tabsLimit

    local seen, out = {}, {}
    for _, title in ipairs(titles) do
        local token = identity.normalizeToken(title)
        if token ~= "" then
            local h = identity.hash(token)
            if not seen[h] then
                seen[h] = true
                table.insert(out, h)
            end
        end
    end
    if #out == 0 then return nil end

    table.sort(out)
    while #out > limit do table.remove(out) end
    return out
end

--- Containment score between two fingerprints: shared tabs over the smaller
--- set. 1.0 means every tab of the smaller window is also in the larger one —
--- the same window with extra tabs opened since the save.
---@param a table|nil
---@param b table|nil
---@return number
function identity.overlap(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return 0 end
    local smaller = math.min(#a, #b)
    if smaller == 0 then return 0 end

    local set = {}
    for _, h in ipairs(a) do set[h] = true end

    local hits = 0
    for _, h in ipairs(b) do
        if set[h] then hits = hits + 1 end
    end
    return hits / smaller
end

--- Do these two tab fingerprints describe the same window?
---@param a table|nil
---@param b table|nil
---@return boolean matched
---@return number score
function identity.tabsMatch(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false, 0 end
    if math.min(#a, #b) < identity.tabsMinCount then return false, 0 end
    local score = identity.overlap(a, b)
    return score >= identity.tabsThreshold, score
end

--- Is this bundle one whose windows need tab evidence to be told apart?
---@param bundleID string|nil
---@return boolean
function identity.isChromium(bundleID)
    if type(bundleID) ~= "string" then return false end
    return identity.chromiumBundles[bundleID] == true
end

return identity
