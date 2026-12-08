--[[--
Reading controls: a light, easy-to-hit set of controls over the page.

Tapping (or swiping down on) the top of the page shows, instead of KOReader's menu:
  • top:     the book's title; top right: a Home button (back to the home screen)
  • bottom:  "page X of Y"; bottom right: the menu button
The menu button opens a stack of pills (Contents · N%, Bookmarks & highlights, Search book,
Themes) over a row of buttons: brightness, settings, go to page and bookmark this page
(filled in when the page is bookmarked).
"Themes" is a sheet with three themes, text size, pages or scroll, and "Options" (KOReader's
typography panel). The gear opens the settings sheet. Tap anywhere else to close.

Everything here is drawn with the home screen's theme (homescreen_base): its fonts, grays,
design units and icons, and the settings page's controls (homescreen_settings). Things that
sit over the page get Theme.FLOAT_BORDER, a slightly heavier gray outline.

Turned on and off with "Reading controls" in the plugin's settings (setting SETTING).
Touchscreens only: on other devices KOReader's menu is left as it is.

@module homescreen_reader
--]]

local BaseScreen = require("homescreen_base")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Event = require("ui/event")
local Font = require("ui/font")
local FontList = require("fontlist")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local ReaderMenu = require("apps/reader/modules/readermenu")
local RightContainer = require("ui/widget/container/rightcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local Theme = BaseScreen.Theme
local WHITE, BLACK = Theme.WHITE, Theme.TEXT
local ICONS_DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/icons"

local SETTING = "homescreen_reading_controls"
local THEME_SETTING = "homescreen_theme" -- per book
local function enabled() return G_reader_settings:nilOrTrue(SETTING) end

-- Settings saved under the names used by earlier versions.
local OLD_SETTING, OLD_THEME_SETTING, OLD_SCALE = "applebooks_ui", "applebooks_ui_theme", "applebooks_bubble_scale"

-- Design values, in design units (homescreen_base): one place to tune the look.
local LOOK = {
    margin = 24,        -- from the screen edge to the buttons
    clear = 6,          -- white ring around buttons, keeping the page's text off their outline
    label = 28,         -- menu labels
    band_label = 24,    -- the book's title and the page number
    pill_h = 78,        -- a menu row (the whole row takes the tap)
    pill_gap = 5,
    pill_icon = 30,
    stack_w = 0.80,     -- menu width, as a share of the screen
    light_h = 96,       -- the brightness pill
    band_h = 69,        -- the title and page-number bands
    sheet_pad = 24,
    sheet_title = 38,   -- like the in-book settings sheet's title
    tile_h = 150,       -- a theme preview (as easy to hit as the earlier version's)
    tile_gap = 14,
    row_h = 84,         -- a row in the Themes sheet; its controls take taps across its full height
    control = 60,       -- −/+ buttons and choice chips here, bigger than on the settings page
    row_pad = 24,
}

-- Themes that look the same on black-and-white and color screens: they only change the text's
-- weight and day/night, so your font, size, spacing and margins stay as you set them (fonts live
-- under Options). Tinted backgrounds are left out: they'd look muddy on color e-ink and do nothing
-- on black-and-white.
local THEMES = {
    { id = "original", name = _("Light"), file = "NotoSerif-Regular.ttf", weight = 0 },
    { id = "quiet",    name = _("Dark"),  file = "NotoSerif-Regular.ttf", weight = 0, night = true },
    { id = "bold",     name = _("Bold"),  file = "NotoSerif-Bold.ttf",    weight = 1 },
}

local font_paths
local function faceFor(file, size)
    if not font_paths then
        font_paths = {}
        for _, p in ipairs(FontList:getFontList()) do font_paths[p:match("([^/]+)$")] = p end
    end
    local ok, face = pcall(Font.getFace, Font, font_paths[file] or Theme.SERIF, size)
    return ok and face or Font:getFace(Theme.SERIF, size)
end

local function icon(name, size, invert)
    return IconWidget:new{ file = ICONS_DIR .. "/" .. name .. ".svg", width = size, height = size,
        invert = invert or nil }
end

-- ---------------------------------------------------------------- small building blocks

-- A tappable area wrapping any widget.
local Tap = InputContainer:extend{ callback = nil }
function Tap:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self[1]:getSize().w, h = self[1]:getSize().h }
    self.ges_events = { TapIt = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
end
function Tap:onTapIt()
    if self.callback then self.callback() end
    return true
end

-- A button's background: a white (or, when selected, black) rounded square, its corners
-- rounded 28% of the way in, with the floating outline, inside a thin white ring that keeps the page's text off it.
local Square = Widget:extend{ size = 0, border = 0, clear = 0, filled = false, radius = 0 }
function Square:getSize() return Geom:new{ w = self.size, h = self.size } end
function Square:paintTo(bb, x, y)
    local s, c = self.size, self.clear
    local r = self.radius
    if c > 0 then
        bb:paintRoundedRect(x - c, y - c, s + 2 * c, s + 2 * c, WHITE, r + c)
    end
    if self.filled then
        bb:paintRoundedRect(x, y, s, s, BLACK, r)
    else
        bb:paintRoundedRect(x, y, s, s, WHITE, r)
        bb:paintBorder(x, y, s, s, self.border, Theme.FLOAT_BORDER, r)
    end
end

-- ---------------------------------------------------------------- the overlay

local Overlay = InputContainer:extend{
    ui = nil,
    mode = "controls", -- "controls" | "menu" | "light" (brightness) | "sheet"
    page_band = 0,
    icons_dir = ICONS_DIR,
}

-- The home screen's metrics and text helpers, so sizes and fonts are the same design units.
for __, name in ipairs({ "setupMetrics", "px", "fontSize", "text", "icon", "row", "splitRow", "vspan" }) do
    Overlay[name] = BaseScreen[name]
end

-- The settings page's controls (choices, steppers, the brightness bar), drawn the same here.
local settings_controls
local function borrowSettingsControls()
    if settings_controls then return end
    local SettingsMenu = require("homescreen_settings")
    for __, name in ipairs({ "choiceControl", "stepperControl", "levelControl", "roundButton", "chevron", "target" }) do
        Overlay[name] = SettingsMenu[name]
    end
    settings_controls = true
end

function Overlay:init()
    borrowSettingsControls()
    self.sw, self.sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.sw, h = self.sh }
    self.ges_events = {
        TapOutside = { GestureRange:new{ ges = "tap", range = self.dimen } },
        SwipeOutside = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = {
            Close = { { Device.input.group.Back } },
            -- Page-turn buttons (Oasis, Voyage...) still turn the page: close and pass it on.
            PageForward = { { Device.input.group.PgFwd } },
            PageBack = { { Device.input.group.PgBack } },
        }
    end
    self:layout()
    self:build()
end

function Overlay:layout()
    self.sw, self.sh = Screen:getWidth(), Screen:getHeight()
    self.dimen.w, self.dimen.h = self.sw, self.sh -- in place: the gesture ranges point at it
    self:setupMetrics()
    self.float_border = BaseScreen.metrics().float_border
    self.clear = self:px(LOOK.clear)
    self.label = Font:getFace(Theme.SANS, self:fontSize(LOOK.label))
    self.band_label = Font:getFace(Theme.SANS, self:fontSize(LOOK.band_label))
    -- button size: 54 px base × scale (default 1.3); setting "homescreen_button_scale"
    local scale = G_reader_settings:readSetting("homescreen_button_scale")
        or G_reader_settings:readSetting(OLD_SCALE) or 1.3
    self.B = Screen:scaleBySize(math.floor(54 * scale))
    self.M = self:px(LOOK.margin)
end

function Overlay:place(widget, x, y)
    widget.overlap_offset = { x, y }
    return widget
end

-- A button. `name` is an icon in icons/. The button is drawn smaller than the area that takes
-- the tap (self.B square), so it looks light on the page but stays easy to hit.
-- `selected`: filled black with a white icon, e.g. "this page is bookmarked".
local BUBBLE_LOOK = 0.82
function Overlay:bubble(name, callback, selected)
    local size = self.B
    local look = math.floor(size * BUBBLE_LOOK)
    local glyph = icon(name, math.floor(look * 0.46), selected)
    local back = Square:new{ size = look, border = self.float_border, clear = self.clear, filled = selected,
        radius = math.floor(look * 0.28) }
    return Tap:new{
        callback = callback,
        OverlapGroup:new{
            dimen = Geom:new{ w = size, h = size },
            CenterContainer:new{ dimen = Geom:new{ w = size, h = size }, back },
            CenterContainer:new{ dimen = Geom:new{ w = size, h = size }, glyph },
        },
    }
end

-- A white capsule (fully rounded ends) with the floating outline, inside the white ring
-- that keeps the page's text away from it. `content` is laid out in its inner size.
function Overlay:floatBox(w, h, content)
    local b = self.float_border
    local r = math.floor(h / 2) - 1
    local box = FrameContainer:new{
        background = WHITE, color = Theme.FLOAT_BORDER, bordersize = b, padding = 0, margin = 0,
        radius = r - b, -- FrameContainer adds the border to the radius
        content,
    }
    return FrameContainer:new{ background = WHITE, bordersize = 0, margin = 0, padding = self.clear,
        radius = r + self.clear, box }
end

-- One of the menu's rows: a label at the left and an icon or a count at the right.
function Overlay:menuPill(w, h, label, right, callback)
    local inner = Geom:new{ w = w - 2 * self.float_border, h = h - 2 * self.float_border }
    local pad = math.floor(h * 0.42)
    local right_w = right and right:getSize().w or 0
    local text = TextWidget:new{ text = label, face = self.label, fgcolor = BLACK,
        max_width = inner.w - 2 * pad - right_w - pad }
    local content = OverlapGroup:new{
        dimen = inner:copy(), allow_mirroring = false,
        LeftContainer:new{ dimen = inner:copy(), HorizontalGroup:new{ HorizontalSpan:new{ width = pad }, text } },
    }
    if right then
        table.insert(content, RightContainer:new{ dimen = inner:copy(),
            HorizontalGroup:new{ align = "center", right, HorizontalSpan:new{ width = pad } } })
    end
    local ring = self:floatBox(w, h, content)
    return callback and Tap:new{ callback = callback, ring } or ring
end

function Overlay:build()
    local ui, B, M = self.ui, self.B, self.M
    local group = OverlapGroup:new{ dimen = self.dimen:copy(), allow_mirroring = false }

    if self.mode ~= "sheet" then
        -- The title at the top, "page X of Y" at the bottom.
        self:addTitleAndPage(group)
        -- top right: Home
        table.insert(group, self:place(self:bubble("home", function() self:dismiss(); ui:onHome() end), self.sw - M - B, M))
    end

    if self.mode == "controls" then
        -- bottom right: the menu button
        table.insert(group, self:place(self:bubble("menu", function()
            self:setMode("menu")
        end), self.sw - M - B, self.sh - M - B))
    elseif self.mode == "menu" or self.mode == "light" then
        local row = self:buildButtonRow()
        local rs = row:getSize()
        local ry = self.sh - M - B - self.page_band
        table.insert(group, self:place(row, self.sw - M - rs.w, ry))
        local stack = self.mode == "menu" and self:buildStack() or self:buildLightPill()
        local ss = stack:getSize()
        local sx, sy = self.sw - M - ss.w, ry - self:px(12) - ss.h
        self.card_region = Geom:new{ x = sx, y = sy, w = ss.w, h = ss.h }
        table.insert(group, self:place(stack, sx, sy))
    elseif self.mode == "sheet" then
        local sheet = self:buildSheet()
        table.insert(group, self:place(sheet, M, self.sh - M - sheet:getSize().h))
    end

    self[1] = group
    self.interactive = group
end

function Overlay:setMode(mode)
    self.mode = mode
    self:build()
    UIManager:setDirty(self.ui, "ui", self.dimen) -- redraw the page underneath, then us on top
    UIManager:setDirty(self, "ui", self.dimen)
end

-- ---------------------------------------------------------------- title, page number, menu

-- A white band across the screen with gray text in the middle.
function Overlay:band(text, y, h, max_w)
    local t = TextWidget:new{ text = text, face = self.band_label, fgcolor = Theme.SECONDARY, max_width = max_w }
    return self:place(FrameContainer:new{
        background = WHITE, bordersize = 0, padding = 0, margin = 0,
        CenterContainer:new{ dimen = Geom:new{ w = self.sw, h = h }, t },
    }, 0, y)
end

function Overlay:addTitleAndPage(group)
    local ui = self.ui
    local h = self:px(LOOK.band_h)
    self.page_band = h
    local props = ui.document and ui.document:getProps() or {}
    local title = props.title and props.title ~= "" and props.title
        or (ui.document and ui.document.file or ""):match("([^/]+)%.[^.]+$") or ""
    -- keep clear of the Home button at the top right
    table.insert(group, self:band(title, 0, h, self.sw - 2 * (self.M + self.B) - self:px(20)))
    local page, total = ui:getCurrentPage(), ui.document:getPageCount()
    table.insert(group, self:band(T(_("%1 of %2"), page, total), self.sh - h, h))
end

-- run an action once the overlay is gone, so its dialog opens on a clean page
function Overlay:closeThen(fn)
    return function()
        self:dismiss()
        UIManager:nextTick(fn)
    end
end

-- The menu: separate pills, one per destination.
function Overlay:buildStack()
    local ui = self.ui
    local w = math.floor(self.sw * LOOK.stack_w)
    local h = self:px(LOOK.pill_h)
    local icon_size = self:px(LOOK.pill_icon)
    local page, total = ui:getCurrentPage(), ui.document:getPageCount()
    local pct = total > 0 and math.floor(page / total * 100) or 0
    local marks = 0
    pcall(function() marks = #ui.annotation.annotations end)
    local count = TextWidget:new{ text = tostring(marks), face = self.label, fgcolor = Theme.SECONDARY }
    local items = {
        { T(_("Contents · %1%"), pct), icon("contents", icon_size), self:closeThen(function() ui:handleEvent(Event:new("ShowToc")) end) },
        { _("Bookmarks & highlights"), count, self:closeThen(function() ui:handleEvent(Event:new("ShowBookmark")) end) },
        { _("Search book"), icon("search", icon_size), self:closeThen(function() ui:handleEvent(Event:new("ShowFulltextSearchInput")) end) },
        { _("Themes"), icon("themes", icon_size), function() self:setMode("sheet") end },
    }
    local vg = VerticalGroup:new{ align = "right" }
    for i, it in ipairs(items) do
        if i > 1 then table.insert(vg, VerticalSpan:new{ width = self:px(LOOK.pill_gap) }) end
        table.insert(vg, self:menuPill(w, h, it[1], it[2], it[3]))
    end
    return vg
end

-- The row under the stack: brightness, settings, go to page, bookmark this page.
function Overlay:buildButtonRow()
    local ui = self.ui
    local marked = ui.bookmark and ui.bookmark:isPageBookmarked()
    local row = HorizontalGroup:new{ align = "center" }
    if Device:hasFrontlight() then
        table.insert(row, self:bubble("sun", function()
            self:setMode(self.mode == "light" and "menu" or "light")
        end, self.mode == "light"))
    end
    table.insert(row, self:bubble("settings", self:closeThen(function() ui.menu:onShowMenu() end)))
    table.insert(row, self:bubble("goto",
        self:closeThen(function() ui:handleEvent(Event:new("ShowGotoDialog")) end)))
    table.insert(row, self:bubble("bookmark", function()
        ui:handleEvent(Event:new("ToggleBookmark"))
        self:setMode(self.mode) -- show the new state
    end, marked))
    return row
end

-- Brightness, shown in place of the stack when the sun is tapped: the settings page's
-- brightness control (homescreen_quick) in a floating box.
function Overlay:buildLightPill()
    local w = math.floor(self.sw * LOOK.stack_w)
    local h = self:px(LOOK.light_h)
    local inner = Geom:new{ w = w - 2 * self.float_border, h = h - 2 * self.float_border }
    -- The settings control, bigger and stretched to fill the pill (no empty space at the ends).
    self.control_size, self.target_h = LOOK.control, LOOK.light_h - 8
    self.level_width = math.floor(inner.w / self.unit) - 2 * LOOK.row_pad
    local control = require("homescreen_quick").brightnessItem().control_func(self, true)
    self.control_size, self.target_h, self.level_width = nil, nil, nil
    return self:floatBox(w, h, CenterContainer:new{ dimen = inner, control })
end

-- The settings controls call menu:updateItems() after a change: redraw just the card
-- (fast e-ink refresh).
function Overlay:updateItems()
    self:refreshCard()
end

function Overlay:refreshCard()
    self:build()
    UIManager:setDirty(self, "fast", self.card_region)
end

-- ---------------------------------------------------------------- Themes sheet

function Overlay:applyTheme(th)
    local ui = self.ui
    if ui.rolling then
        ui:handleEvent(Event:new("SetFontBaseWeight", th.weight))
    end
    if (th.night or false) ~= G_reader_settings:isTrue("night_mode") then
        ui:handleEvent(Event:new("ToggleNightMode"))
    end
    ui.doc_settings:saveSetting(THEME_SETTING, th.id)
end

-- A theme preview: a box like the settings page's, filled black when it's the current theme.
function Overlay:themeTile(th, w, h, selected, callback)
    local b = self.rule_h
    local fg = selected and WHITE or BLACK
    return Tap:new{
        callback = callback,
        FrameContainer:new{
            width = w, height = h, padding = 0, margin = 0,
            radius = self:px(Theme.RADIUS), bordersize = b,
            color = selected and BLACK or Theme.BORDER,
            background = selected and BLACK or WHITE,
            CenterContainer:new{
                dimen = Geom:new{ w = w - 2 * b, h = h - 2 * b },
                VerticalGroup:new{ align = "center",
                    TextWidget:new{ text = "Aa", face = faceFor(th.file, self:fontSize(34)), fgcolor = fg,
                        bold = th.weight > 0 },
                    VerticalSpan:new{ width = self:px(4) },
                    TextWidget:new{ text = th.name, face = Font:getFace(Theme.SANS, self:fontSize(17)), fgcolor = fg },
                },
            },
        },
    }
end

-- A row like the settings page's: label at the left, a control at the right.
function Overlay:sheetRow(w, label, control, callback)
    local pad = self:px(LOOK.row_pad)
    local dimen = Geom:new{ w = w - 2 * pad, h = self:px(LOOK.row_h) }
    local group = OverlapGroup:new{ dimen = dimen:copy(), allow_mirroring = false,
        LeftContainer:new{ dimen = dimen:copy(), self:text(label, Theme.SANS, 22) } }
    if control then
        table.insert(group, RightContainer:new{ dimen = dimen:copy(), control })
    end
    local row = HorizontalGroup:new{ HorizontalSpan:new{ width = pad }, group, HorizontalSpan:new{ width = pad } }
    return callback and Tap:new{ callback = callback, row } or row
end

-- Rows in an outlined box with light rules between them (the settings page's box).
function Overlay:sheetBox(w, rows)
    local b = self.rule_h
    local pad = self:px(LOOK.row_pad)
    local vg = VerticalGroup:new{ align = "left" }
    for i, r in ipairs(rows) do
        if i > 1 then
            table.insert(vg, HorizontalGroup:new{ HorizontalSpan:new{ width = pad },
                LineWidget:new{ dimen = Geom:new{ w = w - 2 * b - 2 * pad, h = self.rule_h }, background = Theme.RULE } })
        end
        table.insert(vg, r)
    end
    return FrameContainer:new{
        bordersize = b, color = Theme.BORDER, background = WHITE,
        radius = self:px(Theme.RADIUS), padding = 0, padding_top = self:px(6), padding_bottom = self:px(6),
        vg,
    }
end

function Overlay:buildSheet()
    local ui = self.ui
    local W = self.sw - 2 * self.M
    local P = self:px(LOOK.sheet_pad)
    local inner = W - 2 * P
    local vg = VerticalGroup:new{ align = "left" }

    -- header: serif title, close at the right
    local close = Tap:new{ callback = function() self:setMode("controls") end,
        FrameContainer:new{ bordersize = 0, padding = self:px(6), icon("close", self:px(34)) } }
    table.insert(vg, OverlapGroup:new{
        dimen = Geom:new{ w = inner, h = self:px(64) }, allow_mirroring = false,
        LeftContainer:new{ dimen = Geom:new{ w = inner, h = self:px(64) },
            self:text(_("Themes"), Theme.SERIF, LOOK.sheet_title) },
        RightContainer:new{ dimen = Geom:new{ w = inner, h = self:px(64) }, close },
    })
    table.insert(vg, self:vspan(16))

    -- themes (all three for books; Light/Dark only for PDFs and comics)
    local current = ui.doc_settings:readSetting(THEME_SETTING) or ui.doc_settings:readSetting(OLD_THEME_SETTING)
    local themes = {}
    for _, th in ipairs(THEMES) do
        if ui.rolling or th.id == "original" or th.id == "quiet" then themes[#themes + 1] = th end
    end
    local gap = self:px(LOOK.tile_gap)
    local tw = math.floor((inner - 2 * gap) / 3)
    local row = HorizontalGroup:new{}
    for i, th in ipairs(themes) do
        if i > 1 then table.insert(row, HorizontalSpan:new{ width = gap }) end
        local selected = (current == th.id) or (current == nil and th.id == "original" and not G_reader_settings:isTrue("night_mode"))
        table.insert(row, self:themeTile(th, tw, self:px(LOOK.tile_h), selected, function()
            self:applyTheme(th)
            self:setMode("sheet")
        end))
    end
    table.insert(vg, row)
    table.insert(vg, self:vspan(16))

    -- text size and layout (reflowable books only), then Options: rows like the settings page's
    local rows = {}
    self.control_size, self.target_h = LOOK.control, LOOK.row_h
    local conf = ui.rolling and ui.document and ui.document.configurable
    if conf then
        local size = conf.font_size or 22
        table.insert(rows, self:sheetRow(inner, _("Text size"), self:stepperControl(tostring(size), function(delta)
            ui:handleEvent(Event:new("SetFontSize", size + delta))
            self:setMode("sheet")
        end, true)))
        local mode = ui.view.view_mode
        table.insert(rows, self:sheetRow(inner, _("Layout"), self:choiceControl(
            { { text = _("Pages") }, { text = _("Scroll") } }, mode == "scroll" and 2 or 1, function(i)
                ui:handleEvent(Event:new("SetViewMode", i == 2 and "scroll" or "page"))
                self:setMode("sheet")
            end, true)))
    end
    -- "Options" opens KOReader's own typography panel
    table.insert(rows, self:sheetRow(inner, _("Options"), self:chevron("chevron_right", true), function()
        self:dismiss(); UIManager:nextTick(function() ui:handleEvent(Event:new("ShowConfigMenu")) end)
    end))
    self.control_size, self.target_h = nil, nil
    table.insert(vg, self:sheetBox(inner, rows))

    return FrameContainer:new{
        width = W, background = WHITE, bordersize = self.float_border, color = Theme.FLOAT_BORDER,
        radius = self:px(Theme.RADIUS), padding = P, margin = 0, vg,
    }
end

-- ---------------------------------------------------------------- dismissal

function Overlay:dismiss()
    UIManager:close(self, "ui", self.dimen)
end

function Overlay:onTapOutside(_, ges)
    -- Taps on bubbles/cards are consumed by their own Tap handlers first; anything else closes.
    if self.mode == "menu" or self.mode == "light" or self.mode == "sheet" then
        self:setMode("controls")
    else
        self:dismiss()
    end
    return true
end

function Overlay:onSwipeOutside()
    self:dismiss()
    return true
end

function Overlay:onPageForward()
    self:dismiss()
    self.ui:handleEvent(Event:new("GotoViewRel", 1))
    return true
end

function Overlay:onPageBack()
    self:dismiss()
    self.ui:handleEvent(Event:new("GotoViewRel", -1))
    return true
end

function Overlay:onClose()
    self:dismiss()
    return true
end

function Overlay:paintTo(bb, x, y)
    -- Rotated while open: lay out again for the new screen size.
    if Screen:getWidth() ~= self.sw or Screen:getHeight() ~= self.sh then
        self:layout()
        self:build()
    end
    -- Paint only our buttons and cards; the page underneath stays visible.
    self[1]:paintTo(bb, x, y)
end

-- ---------------------------------------------------------------- hook into the reader

local Reader = { SETTING = SETTING, Overlay = Overlay, enabled = enabled }

local function show(menu)
    UIManager:show(Overlay:new{ ui = menu.ui }, "ui")
    return true
end

--- Takes over the tap and swipe that open KOReader's menu in a book. Runs once; turning the
-- setting off hands those gestures straight back to KOReader.
function Reader.install()
    if ReaderMenu._homescreen_reader_installed or not Device:isTouchDevice() then return end
    ReaderMenu._homescreen_reader_installed = true
    -- Carry over the on/off choice from the earlier stand-alone version.
    if G_reader_settings:readSetting(SETTING) == nil and G_reader_settings:isFalse(OLD_SETTING) then
        G_reader_settings:saveSetting(SETTING, false)
    end

    local orig_tap = ReaderMenu.onTapShowMenu
    local orig_swipe = ReaderMenu.onSwipeShowMenu
    ReaderMenu.onTapShowMenu = function(self, ges)
        if not enabled() then return orig_tap(self, ges) end
        if self.activation_menu == "swipe" then return end
        return show(self)
    end
    ReaderMenu.onSwipeShowMenu = function(self, ges)
        if not enabled() then return orig_swipe(self, ges) end
        if self.activation_menu ~= "tap" and ges.direction == "south" then
            self.ui:handleEvent(Event:new("HandledAsSwipe"))
            return show(self)
        end
    end
end

return Reader
