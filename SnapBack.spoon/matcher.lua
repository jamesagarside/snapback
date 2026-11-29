--- === SnapBack.matcher ===
---
--- Smart Matching: pairs saved windows with currently-open ones. Operates on
--- plain records — {id, app, title} — never live hs.window objects, so the
--- whole cascade (ID → tabs → exact title → fuzzy title → app slot) is testable
--- under plain Lua. Callers snapshot live windows into records; extra fields
--- on a record (like a reference to the live window) pass through untouched.
---
--- Records may also carry the identity evidence described in
--- SnapBack.identity: `identity` (an exact key — a Chrome profile, a user
--- hook) and `tabs` (a fingerprint of a browser window's tab titles). Identity
--- acts as a constraint on every tier, so a window from another Chrome profile
--- can never be assigned to this saved frame; tabs are a tier of their own.
--- Without either field the cascade behaves exactly as it always has.

local identity = dofile((debug.getinfo(1, "S").source:sub(2):match("(.*/)") or "") .. "identity.lua")

local matcher = {}

--- Normalize title for fuzzy matching (remove " - AppName", numbers, special chars)
function matcher.normalizeTitle(title)
    if not title then return "" end
    local s = string.lower(title)
    -- Chrome's profile suffix is stripped when the record is built (see
    -- windowFacts in init.lua), so nothing is truncated here: a tab title that
    -- legitimately contains a dash ("Q4 Roadmap — Backend") must survive for
    -- every app, Chrome included
    -- Remove common browser suffixes
    s = s:gsub(" %- google chrome$", "")
    s = s:gsub(" %- visual studio code$", "")
    -- Remove notification counters like "(1)"
    s = s:gsub("%s?%d+%s?", "")
    -- Remove special chars
    s = s:gsub("[%p%c]", "")
    return s
end

--- Calculate string similarity (0.0 to 1.0) — substring containment
function matcher.similarity(s1, s2)
    local longer = #s1 > #s2 and s1 or s2
    local shorter = #s1 > #s2 and s2 or s1
    -- A title that normalizes to nothing ("12:34", "(3)") would substring-
    -- match anything; empty means "no signal", not "perfect match" — let
    -- these fall through to app slotting instead of stealing a window
    if #shorter == 0 then return 0.0 end

    -- Exact substring check is usually good enough for windows
    if string.find(longer, shorter, 1, true) then
        return 0.9 -- High score for substring match
    end

    return 0.0
end

--- Same app on both sides — the only place identity evidence is trusted, since
--- a key like "Work" is meaningful within an app, not across apps.
local function sameApp(a, b)
    return a.app ~= nil and a.app == b.app
end

--- Two records carrying different identity keys are different windows, however
--- well their IDs agree: macOS recycles window IDs, and a stale ID must not
--- drag a window from one Chrome profile into another profile's saved frame.
local function identityConflict(saved, cand)
    return saved.identity ~= nil and cand.identity ~= nil
       and saved.identity ~= cand.identity
end

--- May this candidate stand in for this saved window at all? Identity is a
--- constraint rather than a tier: a window known to belong to another Chrome
--- profile is excluded from every tier, so no amount of title or slot luck can
--- put it in the wrong frame. Windows without identity evidence stay eligible
--- everywhere, which keeps the cascade's old behaviour for everything else.
local function eligible(saved, cand, usedIds)
    return not usedIds[cand.id]
       and sameApp(cand, saved)
       and not identityConflict(saved, cand)
end

--- Find the best candidate for one saved window.
--- savedWin: {id, app, title[, identity][, tabs]}; candidates: array of the
--- same shape; usedIds: set of candidate ids already assigned.
--- Returns candidate, matchType
--- ("ID" | "Tabs" | "Exact" | "Fuzzy" | "Slot") or nil.
function matcher.findBestMatch(savedWin, candidates, usedIds)
    -- 1. ID Match (Perfect)
    for _, cand in ipairs(candidates) do
        if not usedIds[cand.id] and cand.id == savedWin.id
           and not identityConflict(savedWin, cand) then
            return cand, "ID"
        end
    end

    -- Everything below draws from a pool. A saved window that knows its
    -- identity ignores candidates that don't share it, as long as one does:
    -- a window whose identity couldn't be read (another Space, a failed parse)
    -- must not win the slot on a luckier title, and must not take a window
    -- that another saved window can name. When no candidate carries the
    -- identity, the pool stays open — degraded, not broken.
    local pool = {}
    for _, cand in ipairs(candidates) do
        if eligible(savedWin, cand, usedIds) then
            table.insert(pool, cand)
        end
    end
    if savedWin.identity ~= nil then
        local keyed = {}
        for _, cand in ipairs(pool) do
            if cand.identity == savedWin.identity then
                table.insert(keyed, cand)
            end
        end
        if #keyed > 0 then pool = keyed end
    end

    -- 2. Tabs Match (Strong) — what a browser window has open identifies it
    -- even when the profile name isn't in its title. Best overlap wins; below
    -- the threshold in identity.tabsMatch this is no evidence at all.
    local bestTab, bestScore = nil, 0
    for _, cand in ipairs(pool) do
        local matched, score = identity.tabsMatch(savedWin.tabs, cand.tabs)
        if matched and score > bestScore then
            bestTab, bestScore = cand, score
        end
    end
    if bestTab then return bestTab, "Tabs" end

    -- 3. Exact Title Match (Good)
    for _, cand in ipairs(pool) do
        if cand.title == savedWin.title then
            return cand, "Exact"
        end
    end

    -- 4. Fuzzy Title Match (Okay)
    local best = nil
    local bestScore = 0
    local savedNorm = matcher.normalizeTitle(savedWin.title)

    for _, cand in ipairs(pool) do
        local score = matcher.similarity(savedNorm, matcher.normalizeTitle(cand.title))
        if score > 0.5 and score > bestScore then
            bestScore = score
            best = cand
        end
    end

    if best then return best, "Fuzzy" end

    -- 5. App Slotting (Last Resort) — any unused window of the same app that
    -- isn't known to belong to another profile
    for _, cand in ipairs(pool) do
        return cand, "Slot"
    end

    return nil, nil
end

--- Pair every saved window with a candidate. Assignment bookkeeping lives
--- here — each candidate is used at most once, in saved-window order.
--- Returns:
---  * matches   - array of {saved, candidate, matchType}
---  * unmatched - array of saved windows with no candidate left
function matcher.assign(savedWindows, candidates)
    local usedIds = {}
    local results = {}

    -- Windows that can name themselves go first. Otherwise a window with no
    -- evidence at all — matched by slot, the weakest tier — can take the only
    -- window of a profile and leave the keyed saved window with nothing.
    for pass = 1, 2 do
        for i, saved in ipairs(savedWindows) do
            local keyed = saved.identity ~= nil or saved.tabs ~= nil
            if ((pass == 1) == keyed) and results[i] == nil then
                local cand, matchType = matcher.findBestMatch(saved, candidates, usedIds)
                if cand then
                    usedIds[cand.id] = true
                    results[i] = { saved = saved, candidate = cand, matchType = matchType }
                else
                    results[i] = false
                end
            end
        end
    end

    -- Report in saved order, whatever order the assignment happened in
    local matches, unmatched = {}, {}
    for i, saved in ipairs(savedWindows) do
        local result = results[i]
        if result then
            table.insert(matches, result)
        else
            table.insert(unmatched, saved)
        end
    end

    return matches, unmatched
end

return matcher
