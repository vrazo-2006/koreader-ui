--[[--
The short settings page that opens first from the home screen and from a book.

Only the handful of settings people change often are here. Everything else is
under "All settings" (KOReader's full menu regrouped into topics, homescreen_topics),
and the search icon finds any setting by name.

Each entry is an ordinary TouchMenu item. Rows with a custom control (a stepper,
the brightness bar, a choice of a few options) set `control_func(menu, enabled)`,
which returns the widget drawn at the right of the row (see homescreen_settings).

@module homescreen_quick
--]]

local Autostart = require("homescreen_autostart")
local Books = require("homescreen_books")
local Device = require("device")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local Reader = require("homescreen_reader")
local StatusBar = require("homescreen_statusbar")
local Topics = require("homescreen_topics")
local UIManager = require("ui/uimanager")
local util = require("util")
local T = require("ffi/util").template
local _ = require("gettext")

local Quick = {}

local BRIGHTNESS_STEPS = 12

-- Side margins (KOReader's units). New books open with MARGIN_DEFAULT.
local MARGINS = {
    { text = _("Narrow"), value = 10 },
    { text = _("Normal"), value = 20 },
    { text = _("Wide"), value = 30 },
}
local MARGIN_DEFAULT = 20
local MARGINS_EVERYWHERE = "homescreen_margins_everywhere" -- one margin setting for all books

--- Is "Same margins in every book" on?
function Quick.marginsEverywhere()
    return G_reader_settings:isTrue(MARGINS_EVERYWHERE)
end

--- The margins every book uses while "Same margins in every book" is on (KOReader's
-- default for new books, which this also keeps in step).
function Quick.sharedMargins()
    return G_reader_settings:readSetting("copt_h_page_margins") or { MARGIN_DEFAULT, MARGIN_DEFAULT }
end

local function setSharedMargins(v)
    G_reader_settings:saveSetting("copt_h_page_margins", { v, v })
end
local PUBLISHER_MARGINS_TWEAK = "margin_body_0" -- KOReader's "Ignore publisher page margins"

--- Is "Ignore publisher page margins" on for every book?
function Quick.ignorePublisherMargins()
    local g = G_reader_settings:readSetting("style_tweaks")
    return g ~= nil and g[PUBLISHER_MARGINS_TWEAK] == true
end

--- Turns "Ignore publisher page margins" on or off for every book (KOReader's global style
-- tweaks), and applies it to the open book (`tweaks` is its ReaderStyleTweak) right away.
function Quick.setIgnorePublisherMargins(on, tweaks)
    local CssTweaks = require("ui/data/css_tweaks")
    local g = G_reader_settings:readSetting("style_tweaks")
    if not g then
        g = {}
        for k, v in pairs(CssTweaks.DEFAULT_GLOBAL_STYLE_TWEAKS or {}) do g[k] = v end
    end
    g[PUBLISHER_MARGINS_TWEAK] = on or nil
    G_reader_settings:saveSetting("style_tweaks", g)
    if tweaks then
        tweaks.global_tweaks = g
        -- a per-book choice would hide the global one in this book
        if tweaks.doc_tweaks then tweaks.doc_tweaks[PUBLISHER_MARGINS_TWEAK] = nil end
        tweaks:updateCssText(true)
    end
end

--- Switches for the two reading changes, shared by the file browser's menu and a book's
-- settings.
function Quick.readingSwitches()
    local items = {}
    if Device:isTouchDevice() then
        table.insert(items, {
            text = _("Reading controls"),
            help_text = _("Tap the top of the page for the book's title, page number, a Home button and a menu button. Also restyles the popup that appears when you select a word. Turn this off to get KOReader's own versions back."),
            checked_func = Reader.enabled,
            callback = function() G_reader_settings:flipNilOrTrue(Reader.SETTING) end,
        })
    end
    table.insert(items, {
        text = _("Center the status bar"),
        help_text = _("When the status bar shows text only, place it midway between the last line of text and the bottom of the screen."),
        checked_func = StatusBar.enabled,
        callback = function()
            G_reader_settings:flipNilOrTrue(StatusBar.SETTING)
            UIManager:setDirty(nil, "ui")
        end,
    })
    return items
end

function Quick.autostartItem()
    return {
        text = _("Start KOReader when the Kindle turns on"),
        help_text = _("Opens KOReader automatically after the Kindle starts. Exit KOReader to get back to the Kindle home screen. Needs a jailbreak with KMC installed."),
        enabled_func = Autostart.isAvailable,
        checked_func = Autostart.isEnabled,
        callback = function()
            local ok, err
            if Autostart.isEnabled() then
                ok, err = Autostart.disable()
            else
                ok, err = Autostart.enable()
            end
            if not ok then
                UIManager:show(InfoMessage:new{ text = T(_("Could not change this setting:\n%1"), err) })
            end
        end,
    }
end

--- Brightness: − / a bar of steps (tap one to jump there) / +.
local function brightnessItem()
    local powerd = Device:getPowerDevice()
    return {
        text = _("Brightness"),
        enabled_func = function() return Device:hasFrontlight() end,
        control_func = function(menu, enabled)
            local lo, hi = powerd.fl_min, powerd.fl_max
            local now = powerd:isFrontlightOn() and powerd:frontlightIntensity() or lo
            local level = math.floor((now - lo) / (hi - lo) * BRIGHTNESS_STEPS + 0.5)
            local function set(l)
                l = math.max(0, math.min(BRIGHTNESS_STEPS, l))
                local v = lo + math.floor((hi - lo) * l / BRIGHTNESS_STEPS + 0.5)
                if v == lo then
                    powerd:turnOffFrontlight()
                else
                    if not powerd:isFrontlightOn() then powerd:turnOnFrontlight() end
                    powerd:setIntensity(v)
                end
                menu:updateItems()
            end
            return menu:levelControl(level, BRIGHTNESS_STEPS, set, enabled)
        end,
    }
end

-- The reading controls' brightness pill draws the same control.
Quick.brightnessItem = brightnessItem

local function darkModeItem()
    return {
        text = _("Dark mode"),
        checked_func = function() return G_reader_settings:isTrue("night_mode") end,
        callback = function()
            UIManager:broadcastEvent(Event:new("ToggleNightMode"))
        end,
    }
end

--- KOReader's whole menu, regrouped into a few plain topics (homescreen_topics).
-- `menu` is the FileManagerMenu or ReaderMenu.
local function allSettingsItem(menu, extra)
    return {
        text = _("All settings"),
        sub_item_table_func = function()
            if menu.tab_item_table == nil then
                menu:setUpdateItemTable()
            end
            return Topics.build(menu.tab_item_table, extra)
        end,
    }
end

--- From the home screen.
function Quick.fileManager(controller)
    local wifi = NetworkMgr:getWifiToggleMenuTable()
    wifi.text = _("Wi-Fi")
    wifi.separator = true

    local display = darkModeItem()
    display.separator = true

    local library_dir = function()
        return Books.getLibraryDir() or Device.home_dir or "/"
    end

    local items = {
        text = _("Settings"),
    }
    if Device:hasFrontlight() then
        table.insert(items, brightnessItem())
    end
    table.insert(items, display)
    if Device:hasWifiToggle() then
        table.insert(items, wifi)
    end
    table.insert(items, {
        text = _("Show home screen at start and after a book"),
        checked_func = function() return G_reader_settings:nilOrTrue("homescreen_enabled") end,
        callback = function() G_reader_settings:flipNilOrTrue("homescreen_enabled") end,
    })
    if Device:isKindle() then
        table.insert(items, Quick.autostartItem())
    end
    for __, item in ipairs({
        {
            text_func = function()
                return _("Library folder") .. ": " .. (select(2, util.splitFilePathName(library_dir())) or "")
            end,
            help_text = _("The folder whose books and comics the home screen shows."),
            chevron = true,
            keep_menu_open = true,
            callback = function(menu)
                local PathChooser = require("ui/widget/pathchooser")
                UIManager:show(PathChooser:new{
                    select_directory = true,
                    select_file = false,
                    path = library_dir(),
                    onConfirm = function(path)
                        G_reader_settings:saveSetting("homescreen_library_dir", path)
                        Books.invalidateLibrary()
                        if controller then controller:refreshScreens() end
                        menu:updateItems()
                    end,
                })
            end,
        },
        {
            text = _("Books per row"),
            help_text = _("How many books sit side by side on the home screen. Fewer means bigger covers."),
            separator = true,
            control_func = function(menu, enabled)
                local options = { { text = "3" }, { text = "4" }, { text = "5" } }
                local cur = tonumber(G_reader_settings:readSetting("homescreen_books_per_row")) or 5
                return menu:choiceControl(options, cur - 2, function(i)
                    G_reader_settings:saveSetting("homescreen_books_per_row", i + 2 ~= 5 and i + 2 or nil)
                    if controller then controller:refreshScreens() end
                    menu:updateItems()
                end, enabled)
            end,
        },
    }) do
        table.insert(items, item)
    end
    -- Everything else: KOReader's whole menu, as topic tiles under these (homescreen_settings).
    local fm_menu = controller.ui.menu
    items.topic_tiles = function()
        if fm_menu.tab_item_table == nil then
            fm_menu:setUpdateItemTable()
        end
        return Topics.build(fm_menu.tab_item_table)
    end
    return items
end

--- One-of-a-few choice, e.g. margins Narrow / Normal / Wide: the option nearest the current value is lit.
local function choiceItem(text, options, current_func, apply)
    return {
        text = text,
        control_func = function(menu, enabled)
            local cur = current_func()
            local best, best_d = nil, math.huge
            for i, o in ipairs(options) do
                local d = math.abs(o.value - cur)
                if d < best_d then best, best_d = i, d end
            end
            return menu:choiceControl(options, best, function(i)
                apply(options[i].value)
                menu:updateItems()
            end, enabled)
        end,
    }
end

--- In a book. `menu` is the ReaderMenu (menu.ui is the ReaderUI).
function Quick.reader(menu)
    local ui = menu.ui
    local items = { text = _("Settings") }
    local function add(item) table.insert(items, item) end
    local extra = {} -- set-and-forget switches, under All settings → Text & layout

    if ui.rolling and ui.document and ui.document.configurable then
        local conf = ui.document.configurable
        add({
            text = _("Text size"),
            control_func = function(m, enabled)
                local size = conf.font_size or 22
                return m:stepperControl(tostring(size), function(delta)
                    ui:handleEvent(Event:new("SetFontSize", size + delta))
                    m:updateItems()
                end, enabled)
            end,
        })
        local font = ui.font
        if font and font.face_table then
            add({
                text_func = function() return _("Font") .. ": " .. (font.font_face or "") end,
                sub_item_table_func = function()
                    if font.face_table.needs_refresh and font.face_table.refresh_func then
                        font.face_table.refresh_func()
                    end
                    local faces = font.face_table
                    for __, f in ipairs(faces) do
                        if f.checked_func then f.radio = true end
                    end
                    return faces
                end,
            })
        end
        add({
            text = _("Bold text"),
            checked_func = function() return (conf.font_base_weight or 0) > 0 end,
            callback = function()
                local on = (conf.font_base_weight or 0) > 0
                ui:handleEvent(Event:new("SetFontBaseWeight", on and 0 or 1))
            end,
        })
        add(choiceItem(_("Line spacing"), {
            { text = _("Tight"), value = 90 },
            { text = _("Normal"), value = 100 },
            { text = _("Loose"), value = 120 },
        }, function() return conf.line_spacing or 100 end, function(v)
            ui:handleEvent(Event:new("SetLineSpace", v))
        end))
        local margins = choiceItem(_("Margins"), MARGINS,
            function() return (conf.h_page_margins or { MARGIN_DEFAULT })[1] end, function(v)
            conf.h_page_margins = { v, v }
            ui:handleEvent(Event:new("SetPageHorizMargins", { v, v }))
            if Quick.marginsEverywhere() then setSharedMargins(v) end
        end)
        add(margins)
        local same = {
            text = _("Same margins in every book"),
            help_text = _("When on, the margins you choose here are used in every book, including books you've already opened. Change them in any book and all books follow."),
            checked_func = Quick.marginsEverywhere,
            callback = function()
                local on = not Quick.marginsEverywhere()
                G_reader_settings:saveSetting(MARGINS_EVERYWHERE, on)
                if on then
                    setSharedMargins((conf.h_page_margins or { MARGIN_DEFAULT })[1])
                end
            end,
            separator = true,
        }
        add(same)
        local tweaks = ui.styletweak
        if tweaks then
            extra.text = extra.text or {}
            table.insert(extra.text, {
                text = _("Ignore the book's own margins"),
                help_text = _("Many books add their own side margins on top of yours, so the same setting looks different from book to book. With this on, only your margin setting counts, in every book."),
                separator = true,
                checked_func = function() return Quick.ignorePublisherMargins() end,
                callback = function()
                    Quick.setIgnorePublisherMargins(not Quick.ignorePublisherMargins(), tweaks)
                end,
            })
        end
        local layout = choiceItem(_("Layout"), {
            { text = _("Pages"), value = 1 },
            { text = _("Scroll"), value = 2 },
        }, function() return ui.view.view_mode == "scroll" and 2 or 1 end, function(v)
            ui:handleEvent(Event:new("SetViewMode", v == 2 and "scroll" or "page"))
        end)
        layout.separator = true
        add(layout)
    end

    if Device:hasFrontlight() then
        add(brightnessItem())
    end
    local dark = darkModeItem()
    dark.separator = true
    add(dark)
    -- The reading controls and centered status bar can be switched off in any book.
    extra.text = extra.text or {}
    for __, item in ipairs(Quick.readingSwitches()) do
        table.insert(extra.text, item)
    end
    add(allSettingsItem(menu, extra))
    return items
end

return Quick
