-- Identity spec: the evidence SnapBack uses to tell apart windows of one app
-- that share an application name and a title — Chrome profiles being the case
-- that matters. Pure functions, so the whole scoring model is under test.

return function(t, root)
    local identity = dofile(root .. "SnapBack.spoon/identity.lua")

    t.test("chromiumTitleParts: Chrome's profile suffix is the key", function()
        local parts = identity.chromiumTitleParts(
            "Open Broadcaster Software | OBS - Google Chrome — shep (shep@example.com)",
            "Google Chrome")
        t.eq(parts.tab, "Open Broadcaster Software | OBS")
        t.eq(parts.profile, "shep (shep@example.com)")
    end)

    t.test("chromiumTitleParts: no suffix means no profile", function()
        t.eq(identity.chromiumTitleParts("Inbox - Google Chrome", "Google Chrome"), nil)
        t.eq(identity.chromiumTitleParts("Inbox", "Google Chrome"), nil)
        t.eq(identity.chromiumTitleParts(nil, "Google Chrome"), nil)
        t.eq(identity.chromiumTitleParts("", "Google Chrome"), nil)
    end)

    t.test("chromiumTitleParts: an em dash in the tab title is not a profile", function()
        t.eq(identity.chromiumTitleParts("Q4 — draft - Google Chrome", "Google Chrome"), nil)
    end)

    t.test("chromiumTitleParts: last em dash wins, profile is normalised", function()
        local parts = identity.chromiumTitleParts("Q4 — draft - Google Chrome —  Work ", "Google Chrome")
        t.eq(parts.tab, "Q4 — draft")
        t.eq(parts.profile, "work")
    end)

    t.test("chromiumTitleParts: titles captured from a real Mac", function()
        -- Verbatim from macOS 15 + Chrome 2026: ASCII separator, and a profile
        -- named after the Google account. These broke the em-dash-only parser.
        local a = identity.chromiumTitleParts(
            "Commits · VeryCB/snapback - Google Chrome - VeryCB", "Google Chrome")
        t.eq(a.tab, "Commits · VeryCB/snapback")
        t.eq(a.profile, "verycb")

        local b = identity.chromiumTitleParts(
            "Open Broadcaster Software | OBS - Google Chrome - shep (shep@example.com)",
            "Google Chrome")
        t.eq(b.tab, "Open Broadcaster Software | OBS")
        t.eq(b.profile, "shep (shep@example.com)")
    end)

    t.test("chromiumTitleParts: a profile that contains a separator", function()
        t.eq(identity.chromiumTitleParts("Inbox - Google Chrome - Work - US", "Google Chrome").profile,
             "work - us")
        t.eq(identity.chromiumTitleParts("Inbox - Google Chrome - 工作 - 中国", "Google Chrome").profile,
             "工作 - 中国")
    end)

    t.test("chromiumTitleParts: profile length is bytes, with room for CJK", function()
        local long = string.rep("x", 100)
        t.eq(identity.chromiumTitleParts("Inbox - Google Chrome - " .. long, "Google Chrome").profile, long)
        t.eq(identity.chromiumTitleParts("Inbox - Google Chrome - " .. string.rep("x", 200), "Google Chrome"),
             nil, "a sentence after a dash is not a profile")
    end)

    t.test("chromiumTitleParts: a plain hyphen separator also works", function()
        t.eq(identity.chromiumTitleParts("Inbox - Google Chrome - Work", "Google Chrome").profile, "work")
        t.eq(identity.chromiumTitleParts("Gmail - Inbox - Google Chrome - Work", "Google Chrome").tab,
             "Gmail - Inbox", "the last separator wins")
    end)

    t.test("chromiumTitleParts: en dash and em dash both separate the profile", function()
        t.eq(identity.chromiumTitleParts("Inbox - Google Chrome – Work", "Google Chrome").profile, "work")
        t.eq(identity.chromiumTitleParts("Inbox - Google Chrome — Work", "Google Chrome").profile, "work")
    end)

    t.test("chromiumTitleParts: the app name may differ from the title's browser", function()
        -- hs.application:name() can say "Google Chrome" while the title says
        -- "Chrome"; a known browser name is enough
        t.eq(identity.chromiumTitleParts("Inbox - Chrome — Work", "Google Chrome").profile, "work")
        t.eq(identity.chromiumTitleParts("Inbox - Brave Browser — Work").profile, "work")
        t.eq(identity.chromiumTitleParts("Inbox - Safari — Work"), nil, "not a Chromium browser")
        -- Called with a matching app name the suffix is accepted; the caller
        -- only gets here for Chromium bundles anyway
        t.eq(identity.chromiumTitleParts("Inbox - Safari — Work", "Safari").profile, "work")
    end)

    t.test("hash: stable, fixed width, sensitive to the whole string", function()
        t.eq(identity.hash("gmail"), identity.hash("gmail"))
        t.eq(#identity.hash("anything"), 8)
        t.ok(identity.hash("gmail") ~= identity.hash("gmaiL"), "case is not folded by hash")
        t.ok(identity.hash("a") ~= identity.hash("b"), "different strings, different hashes")
    end)

    t.test("normalizeToken: case, whitespace, and nil", function()
        t.eq(identity.normalizeToken("  Gmail   -  Google Chrome "), "gmail - google chrome")
        t.eq(identity.normalizeToken("New\tTab"), "new tab")
        t.eq(identity.normalizeToken(nil), "")
        t.eq(identity.normalizeToken(42), "")
    end)

    t.test("fingerprint: hashes, de-duplicates, sorts, drops blanks", function()
        local fp = identity.fingerprint({ "Gmail", "gmail", "  ", "Calendar" })
        t.eq(#fp, 2, "case-variants and blanks collapse")
        local sorted = { fp[1], fp[2] }
        table.sort(sorted)
        t.eq(fp, sorted, "sorted")
        t.eq(identity.fingerprint({ "", "   " }), nil, "no usable tabs")
        t.eq(identity.fingerprint(nil), nil)
        t.eq(identity.fingerprint("not a table"), nil)
    end)

    t.test("fingerprint: caps the number of stored tabs", function()
        local titles = {}
        for i = 1, 40 do titles[i] = "tab " .. i end
        t.eq(#identity.fingerprint(titles), identity.tabsLimit)
        t.eq(#identity.fingerprint(titles, 5), 5)
    end)

    t.test("overlap: containment over the smaller set", function()
        local a = identity.fingerprint({ "gmail", "calendar", "jira" })
        local b = identity.fingerprint({ "gmail", "calendar" })
        t.eq(identity.overlap(a, b), 1.0, "smaller set fully contained")
        t.eq(identity.overlap(b, a), 1.0, "symmetric")
        t.eq(identity.overlap(a, identity.fingerprint({ "twitter", "reddit" })), 0)
        t.eq(identity.overlap(nil, a), 0)
        t.eq(identity.overlap(a, nil), 0)
        t.eq(identity.overlap({}, {}), 0)
    end)

    t.test("tabsMatch: needs enough tabs to mean anything", function()
        local one = identity.fingerprint({ "New Tab" })
        local matched = identity.tabsMatch(one, one)
        t.eq(matched, false, "a lone 'New Tab' is not evidence")
        t.eq(identity.tabsMinCount, 2)
    end)

    t.test("tabsMatch: partial overlap above threshold matches", function()
        local work = identity.fingerprint({ "gmail", "calendar", "jira", "docs" })
        local workLater = identity.fingerprint({ "gmail", "calendar", "new tab" })
        local personal = identity.fingerprint({ "twitter", "reddit", "netflix" })
        t.eq(identity.tabsMatch(work, workLater), true, "same profile, tabs changed")
        t.eq(identity.tabsMatch(work, personal), false, "different profiles")
    end)

    t.test("tabsMatch: below threshold is no evidence, not a weak one", function()
        local a = identity.fingerprint({ "gmail", "calendar", "jira", "docs" })
        local b = identity.fingerprint({ "gmail", "twitter", "reddit", "netflix" })
        local matched, score = identity.tabsMatch(a, b)
        t.eq(matched, false)
        t.ok(score > 0 and score < identity.tabsThreshold, "partial overlap scored, not matched")
    end)

    t.test("isChromium: known bundles only", function()
        t.eq(identity.isChromium("com.google.Chrome"), true)
        t.eq(identity.isChromium("com.brave.Browser"), true)
        t.eq(identity.isChromium("company.thebrowser.Browser"), true, "Arc")
        t.eq(identity.isChromium("com.apple.Safari"), false)
        t.eq(identity.isChromium(nil), false)
    end)
end
