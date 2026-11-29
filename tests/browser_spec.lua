-- Browser spec: the accessibility-tree walk that harvests a window's tab
-- titles. Driven by fake AX nodes so the traversal, the budgets, the web-area
-- guard, and the "unreadable tree means no evidence" contract are all testable
-- without Chrome or Hammerspoon.

return function(t, root)
    local browser = dofile(root .. "SnapBack.spoon/browser.lua")

    --- A fake hs.axuielement node: attributes in a plain table, children in a
    --- list, and attributeValue raising for anything unknown (as the real one
    --- does for unsupported attributes).
    local function node(attrs, kids)
        return {
            attributeValue = function(self, name)
                if name == "AXChildren" then return kids or {} end
                if attrs and attrs[name] ~= nil then return attrs[name] end
                error("unsupported attribute " .. tostring(name))
            end,
        }
    end

    local function tab(title)
        return node({ AXRole = "AXRadioButton", AXTitle = title })
    end

    local function tabGroup(kids)
        return node({ AXRole = "AXTabGroup" }, kids)
    end

    local function window(rootNode)
        return { element = function() return rootNode end }
    end

    t.test("prefers hs.axuielement.windowElement when the build has it", function()
        browser.reset()
        -- hs.window:element() is missing on some Hammerspoon builds (the one
        -- this feature was reported against); the module function is the one
        -- that exists everywhere
        local tree = node({ AXRole = "AXWindow" }, { tabGroup({ tab("Gmail"), tab("Docs") }) })
        local calls = 0
        local saved = rawget(_G, "hs")
        _G.hs = { axuielement = { windowElement = function() calls = calls + 1; return tree end } }

        local titles = browser.tabTitles({ element = function() error("must not be called") end })
        _G.hs = saved

        t.eq(titles, { "Gmail", "Docs" })
        t.eq(calls, 1)
    end)

    t.test("falls back to the window method when the module call yields nothing", function()
        browser.reset()
        local tree = node({ AXRole = "AXWindow" }, { tabGroup({ tab("Docs") }) })
        local saved = rawget(_G, "hs")
        _G.hs = { axuielement = { windowElement = function() return nil end } }

        local titles = browser.tabTitles({ element = function() return tree end })
        _G.hs = saved

        t.eq(titles, { "Docs" })
    end)

    t.test("collects tab titles from a Chrome-shaped tree", function()
        browser.reset()
        local tree = node({ AXRole = "AXWindow" }, {
            node({ AXRole = "AXGroup" }, {
                node({ AXRole = "AXGroup" }, {
                    tabGroup({ tab("Gmail"), tab("Calendar") }),
                }),
            }),
            node({ AXRole = "AXButton", AXTitle = "Reload" }),
        })
        t.eq(browser.tabTitles(window(tree)), { "Gmail", "Calendar" })
    end)

    t.test("other roles and untitled tabs are ignored", function()
        browser.reset()
        local tree = node({ AXRole = "AXWindow" }, {
            node({ AXRole = "AXButton", AXTitle = "Reload" }),
            tabGroup({
                node({ AXRole = "AXRadioButton" }),          -- no title
                node({ AXRole = "AXRadioButton", AXTitle = "" }),
                tab("Docs"),
            }),
        })
        t.eq(browser.tabTitles(window(tree)), { "Docs" })
    end)

    t.test("no tab group means no evidence, not an empty list", function()
        browser.reset()
        local tree = node({ AXRole = "AXWindow" }, {
            node({ AXRole = "AXButton", AXTitle = "Reload" }),
        })
        t.eq(browser.tabTitles(window(tree)), nil)
    end)

    t.test("web content is never walked", function()
        browser.reset()
        -- A page can contain radio buttons (a form, DevTools, a picker). They
        -- are not tabs, and the page tree is where the budget would go
        local page = node({ AXRole = "AXWebArea" }, {
            tabGroup({ tab("Not A Tab") }),
            node({ AXRole = "AXRadioButton", AXTitle = "Also Not A Tab" }),
        })
        local tree = node({ AXRole = "AXWindow" }, { page })
        t.eq(browser.tabTitles(window(tree)), nil)
    end)

    t.test("the first tab group that yields titles wins", function()
        browser.reset()
        local tree = node({ AXRole = "AXWindow" }, {
            tabGroup({}),                              -- empty strip
            tabGroup({ tab("Gmail"), tab("Docs") }),
            tabGroup({ tab("Third Strip") }),
        })
        t.eq(browser.tabTitles(window(tree)), { "Gmail", "Docs" })
    end)

    t.test("unreadable window means no evidence", function()
        browser.reset()
        local exploding = { element = function() error("AX unavailable") end }
        t.eq(browser.tabTitles(exploding), nil)

        local broken = { element = function() return nil end }
        t.eq(browser.tabTitles(broken), nil)
    end)

    t.test("depth cap stops before a tab strip that is too deep", function()
        browser.reset()
        local deep = tabGroup({ tab("Too Deep") })
        for _ = 1, 4 do deep = node({ AXRole = "AXGroup" }, { deep }) end
        local tree = node({ AXRole = "AXWindow" }, { deep })
        t.eq(browser.tabTitles(window(tree), { maxDepth = 2 }), nil)
        t.eq(browser.tabTitles(window(tree), { maxDepth = 8 }), { "Too Deep" })
    end)

    t.test("node cap bounds the walk", function()
        browser.reset()
        local kids = {}
        for i = 1, 20 do kids[i] = tab("tab " .. i) end
        local tree = node({ AXRole = "AXWindow" }, { tabGroup(kids) })
        local titles = browser.tabTitles(window(tree), { maxNodes = 5 })
        t.ok(titles and #titles > 0 and #titles < 20, "read some tabs, not all 20")
    end)

    t.test("repeated unreadable windows cool the reader down", function()
        browser.reset()
        local empty = node({ AXRole = "AXWindow" }, {})
        for _ = 1, 3 do
            t.eq(browser.tabTitles(window(empty)), nil)
        end

        -- Now even a readable window is skipped: this app isn't answering
        local good = node({ AXRole = "AXWindow" }, { tabGroup({ tab("Gmail") }) })
        t.eq(browser.tabTitles(window(good)), nil, "cooling down")

        browser.reset()
        t.eq(browser.tabTitles(window(good)), { "Gmail" }, "reset clears the cooldown")
    end)

    t.test("the cooldown is per app, not global", function()
        browser.reset()
        local empty = node({ AXRole = "AXWindow" }, {})
        local good = node({ AXRole = "AXWindow" }, { tabGroup({ tab("Docs") }) })

        for _ = 1, 3 do
            browser.tabTitles(window(empty), { bundleID = "company.thebrowser.Browser" })
        end
        t.eq(browser.tabTitles(window(good), { bundleID = "company.thebrowser.Browser" }), nil,
             "Arc cooled down")
        t.eq(browser.tabTitles(window(good), { bundleID = "com.google.Chrome" }), { "Docs" },
             "Chrome unaffected")

        browser.reset("com.google.Chrome")
        t.eq(browser.tabTitles(window(good), { bundleID = "com.google.Chrome" }), { "Docs" })
        browser.reset()
    end)

    t.test("a successful read clears the miss count", function()
        browser.reset()
        local empty = node({ AXRole = "AXWindow" }, {})
        local good = node({ AXRole = "AXWindow" }, { tabGroup({ tab("Docs") }) })
        browser.tabTitles(window(empty))
        browser.tabTitles(window(empty))
        browser.tabTitles(window(good))
        browser.tabTitles(window(empty))
        t.eq(browser.tabTitles(window(good)), { "Docs" }, "not cooled down")
        browser.reset()
    end)
end
