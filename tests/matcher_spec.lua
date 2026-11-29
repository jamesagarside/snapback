-- Smart Matching spec: the full cascade (ID → exact → fuzzy → slot) over
-- plain records — the part test_suite.lua could never reach when the
-- matcher demanded live hs.window objects.

return function(t, root)
    local matcher = dofile(root .. "SnapBack.spoon/matcher.lua")

    local function saved(id, app, title)
        return { id = id, app = app, title = title }
    end

    t.test("normalizeTitle strips suffixes, counters, punctuation", function()
        t.eq(matcher.normalizeTitle("My Doc - Google Chrome"), matcher.normalizeTitle("my doc"))
        t.eq(matcher.normalizeTitle("init.lua - Visual Studio Code"), matcher.normalizeTitle("initlua"))
        -- Counter is stripped; the space before "(2)" survives (quirk kept
        -- from the original — substring similarity still matches "inbox")
        t.eq(matcher.normalizeTitle("Inbox (2)"), "inbox ")
        t.ok(matcher.similarity(matcher.normalizeTitle("Inbox (2)"),
                                matcher.normalizeTitle("Inbox")) > 0.5)
        t.eq(matcher.normalizeTitle(nil), "")
    end)

    t.test("similarity: substring containment scores 0.9", function()
        t.ok(matcher.similarity("short", "longer with short inside") > 0.8)
        t.eq(matcher.similarity("abc", "xyz"), 0.0)
    end)

    t.test("similarity: empty normalized titles carry no signal", function()
        t.eq(matcher.similarity("", "anything"), 0.0)
        t.eq(matcher.similarity("anything", ""), 0.0)
        t.eq(matcher.similarity("", ""), 0.0)
    end)

    t.test("cascade: digit-only title slots instead of fuzzy-stealing", function()
        -- "14:32" normalizes to "" — it must NOT fuzzy-match the busy
        -- document window; app slotting picks the first free candidate
        local cand, matchType = matcher.findBestMatch(
            saved(1, "Terminal", "14:32"),
            { saved(7, "Terminal", "important long-running job"),
              saved(8, "Terminal", "scratch") },
            {})
        t.eq(matchType, "Slot")
        t.eq(cand.id, 7)
    end)

    t.test("cascade: ID match wins even when titles changed", function()
        local cand, matchType = matcher.findBestMatch(
            saved(42, "Chrome", "Old Title"),
            { saved(41, "Chrome", "Old Title"), saved(42, "Chrome", "Totally New") },
            {})
        t.eq(cand.id, 42)
        t.eq(matchType, "ID")
    end)

    t.test("cascade: exact app+title match when the ID is gone", function()
        local cand, matchType = matcher.findBestMatch(
            saved(42, "Chrome", "Docs"),
            { saved(7, "Chrome", "Docs"), saved(8, "Chrome", "Other") },
            {})
        t.eq(cand.id, 7)
        t.eq(matchType, "Exact")
    end)

    t.test("normalizeTitle keeps what follows a dash in a tab title", function()
        -- Chrome's profile suffix is stripped when the record is built; the
        -- normaliser must not truncate an ordinary em dash on top of that
        t.ok(matcher.normalizeTitle("Q4 Roadmap — Backend"):find("backend", 1, true),
             "the part after the dash survives")
        local cand, matchType = matcher.findBestMatch(
            saved(1, "Google Chrome", "Q4 Roadmap — Backend"),
            { saved(7, "Google Chrome", "Q4 Roadmap — Frontend") },
            {})
        t.ok(matchType ~= "Fuzzy", "two different tabs are not the same window")
        t.eq(cand.id, 7)
    end)

    t.test("cascade: fuzzy title match within the same app", function()
        local cand, matchType = matcher.findBestMatch(
            saved(42, "Chrome", "Project Plan - Google Chrome"),
            { saved(7, "Chrome", "Project Plan v2"), saved(8, "Safari", "Project Plan") },
            {})
        t.eq(cand.id, 7, "same-app fuzzy candidate")
        t.eq(matchType, "Fuzzy")
    end)

    t.test("cascade: app slot as last resort", function()
        local cand, matchType = matcher.findBestMatch(
            saved(42, "Terminal", "zsh — 80x24"),
            { saved(7, "Terminal", "completely unrelated telemetry 9000") },
            {})
        t.eq(cand.id, 7)
        t.eq(matchType, "Slot")
    end)

    t.test("cascade: no candidate from another app", function()
        local cand = matcher.findBestMatch(
            saved(42, "Terminal", "zsh"),
            { saved(7, "Safari", "zsh") },
            {})
        t.eq(cand, nil)
    end)

    t.test("used candidates are skipped at every tier", function()
        local cands = { saved(42, "Chrome", "Docs") }
        local cand = matcher.findBestMatch(saved(42, "Chrome", "Docs"), cands, { [42] = true })
        t.eq(cand, nil)
    end)

    t.test("assign: each candidate used at most once, in saved order", function()
        local savedWins = {
            saved(1, "Chrome", "Docs"),
            saved(2, "Chrome", "Docs"), -- same title: must take the other window
        }
        local cands = { saved(10, "Chrome", "Docs"), saved(11, "Chrome", "Docs") }
        local matches, unmatched = matcher.assign(savedWins, cands)
        t.eq(#matches, 2)
        t.eq(#unmatched, 0)
        t.ok(matches[1].candidate.id ~= matches[2].candidate.id, "distinct candidates")
    end)

    t.test("assign: reports unmatched saved windows", function()
        local matches, unmatched = matcher.assign(
            { saved(1, "Chrome", "Docs"), saved(2, "Figma", "Board") },
            { saved(10, "Chrome", "Docs") })
        t.eq(#matches, 1)
        t.eq(#unmatched, 1)
        t.eq(unmatched[1].app, "Figma")
    end)

    t.test("assign: extra record fields pass through untouched", function()
        local liveWin = { marker = "live" }
        local matches = matcher.assign(
            { saved(1, "Chrome", "Docs") },
            { { id = 1, app = "Chrome", title = "Docs", win = liveWin } })
        t.eq(matches[1].candidate.win.marker, "live")
    end)

    -- ===== Identity evidence: several Chrome profiles, one app name =====

    local identity = dofile(root .. "SnapBack.spoon/identity.lua")

    local function chrome(id, title, extra)
        local rec = { id = id, app = "Google Chrome", title = title }
        for k, v in pairs(extra or {}) do rec[k] = v end
        return rec
    end

    local function tabs(list) return identity.fingerprint(list) end

    t.test("identity: a window from another profile is never eligible", function()
        -- Both live windows are titled "Gmail"; only one belongs to this
        -- saved window's profile, and the title tier must not reach past it
        local cand, matchType = matcher.findBestMatch(
            chrome(1, "Gmail", { identity = "chrome-profile:work" }),
            { chrome(7, "Gmail", { identity = "chrome-profile:personal" }),
              chrome(8, "Inbox", { identity = "chrome-profile:work" }) },
            {})
        t.eq(cand.id, 8)
        t.eq(matchType, "Slot", "the only window of this profile, titles aside")
    end)

    t.test("identity: an unmatched profile leaves the window alone", function()
        -- The work window is gone; the personal one must stay where it is
        -- rather than be slotted into the work window's frame
        local cand = matcher.findBestMatch(
            chrome(1, "Gmail", { identity = "chrome-profile:work" }),
            { chrome(7, "Gmail", { identity = "chrome-profile:personal" }) },
            {})
        t.eq(cand, nil)
    end)

    t.test("identity: a recycled window ID cannot cross profiles", function()
        -- The same CGWindowID now belongs to the other profile's window; the
        -- ID tier must decline it instead of dragging it into this frame
        local cand, matchType = matcher.findBestMatch(
            chrome(42, "Gmail", { identity = "chrome-profile:work" }),
            { chrome(42, "Gmail", { identity = "chrome-profile:personal" }),
              chrome(43, "Calendar", { identity = "chrome-profile:work" }) },
            {})
        t.eq(cand.id, 43)
        t.ok(matchType ~= "ID", "the recycled ID was refused")
    end)

    t.test("identity: only trusted within the same app", function()
        local cand = matcher.findBestMatch(
            { id = 1, app = "Google Chrome", title = "Docs", identity = "Work" },
            { { id = 7, app = "iTerm2", title = "Docs", identity = "Work" } },
            {})
        t.eq(cand, nil)
    end)

    t.test("identity: a candidate without identity cannot win by title", function()
        -- The profile's window has a different title, the unkeyed window has
        -- the matching one: the named window still wins, because the unkeyed
        -- one is only a guess
        local cand, matchType = matcher.findBestMatch(
            chrome(1, "Gmail", { identity = "chrome-profile:work" }),
            { chrome(7, "Gmail", {}),
              chrome(8, "Inbox", { identity = "chrome-profile:work" }) },
            {})
        t.eq(cand.id, 8)
        t.eq(matchType, "Slot")
    end)

    t.test("identity: an unkeyed saved window does not steal a keyed candidate", function()
        -- Saved order puts the anonymous window first; assigning in that order
        -- would hand it the only named window and leave the named one empty
        local matches, unmatched = matcher.assign(
            { chrome(1, "Docs", {}),
              chrome(2, "Docs", { identity = "chrome-profile:work" }) },
            { chrome(9, "Docs", { identity = "chrome-profile:work" }) })

        t.eq(#matches, 1)
        t.eq(matches[1].saved.id, 2, "the named window claimed it")
        t.eq(#unmatched, 1)
        t.eq(unmatched[1].id, 1)
    end)

    t.test("tabs: windows pair by what is open, not by title", function()
        -- Both profiles have a window titled "New Tab"; only the tab sets
        -- say which is which, and the live list is in the wrong order
        local work = tabs({ "Gmail", "Calendar", "Jira", "Docs" })
        local personal = tabs({ "Twitter", "Reddit", "Netflix" })

        local cand, matchType = matcher.findBestMatch(
            chrome(1, "New Tab", { tabs = work }),
            { chrome(7, "New Tab", { tabs = personal }),
              chrome(8, "New Tab", { tabs = work }) },
            {})
        t.eq(cand.id, 8)
        t.eq(matchType, "Tabs")
    end)

    t.test("tabs: best overlap wins when several windows are close", function()
        local savedTabs = tabs({ "Gmail", "Calendar", "Jira", "Docs", "Drive" })
        local cand, matchType = matcher.findBestMatch(
            chrome(1, "New Tab", { tabs = savedTabs }),
            { chrome(7, "New Tab", { tabs = tabs({ "Twitter", "Reddit" }) }),
              chrome(8, "New Tab", { tabs = tabs({ "Gmail", "Calendar", "Drive" }) }),
              chrome(9, "New Tab", { tabs = tabs({ "Gmail", "Docs" }) }) },
            {})
        t.eq(cand.id, 8, "three of five tabs, not two of five")
        t.eq(matchType, "Tabs")
    end)

    t.test("tabs: a lone tab is no evidence, titles still decide", function()
        local one = tabs({ "New Tab" })
        local cand, matchType = matcher.findBestMatch(
            chrome(1, "Docs", { tabs = one }),
            { chrome(7, "Docs", { tabs = one }) },
            {})
        t.eq(cand.id, 7)
        t.eq(matchType, "Exact", "fell through to the title tier")
    end)

    t.test("tabs: disjoint tab sets fall through to the title tier", function()
        local cand, matchType = matcher.findBestMatch(
            chrome(1, "Gmail", { tabs = tabs({ "Gmail", "Calendar", "Jira" }) }),
            { chrome(7, "Gmail", { tabs = tabs({ "Twitter", "Reddit", "Netflix" }) }) },
            {})
        t.eq(cand.id, 7)
        t.eq(matchType, "Exact")
    end)

    t.test("tabs: a saved window with no tabs still matches by title", function()
        local cand, matchType = matcher.findBestMatch(
            chrome(1, "Docs", {}),
            { chrome(7, "Docs", { tabs = tabs({ "Gmail", "Calendar" }) }) },
            {})
        t.eq(cand.id, 7)
        t.eq(matchType, "Exact")
    end)

    t.test("assign: two Chrome profiles restore to their own frames", function()
        -- The bug this exists for: undock, both windows get recreated, and the
        -- saved order and the live order disagree
        local workTabs = tabs({ "Gmail", "Calendar", "Jira" })
        local personalTabs = tabs({ "Twitter", "Reddit", "Netflix" })

        local savedWins = {
            chrome(101, "New Tab", { tabs = workTabs, identity = "Work" }),
            chrome(102, "New Tab", { tabs = personalTabs, identity = "Personal" }),
        }
        local cands = {
            chrome(201, "New Tab", { tabs = personalTabs, identity = "Personal" }),
            chrome(202, "New Tab", { tabs = workTabs, identity = "Work" }),
        }

        local matches = matcher.assign(savedWins, cands)
        t.eq(#matches, 2)
        t.eq(matches[1].candidate.id, 202, "work window takes the work frame")
        t.eq(matches[2].candidate.id, 201, "personal window takes the personal frame")
        t.eq(matches[1].matchType, "Tabs", "tab evidence picks within the profile")
    end)
end
