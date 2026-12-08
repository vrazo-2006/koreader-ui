--[[--
Reading controls: a light, easy-to-hit set of controls over the page.

Tapping (or swiping down on) the top of the page shows, instead of KOReader's menu:
  • top:     the book's title; top right: a Home button (back to the home screen)
  • bottom:  "page X of Y"; bottom right: the menu button
The menu button opens a stack of pills (Contents · N%, Bookmarks & Highlights, Search Book,
Themes) over a row of buttons: brightness, settings, go to page and bookmark this page
(filled in when the page is bookmarked).
"Themes" is a sheet with font size, pages/scroll, three themes and "Options" (KOReader's
typography panel). The gear opens the settings sheet. Tap anywhere else to close.

Turned on and off with "Reading controls" in the plugin's settings (setting SETTING).
Touchscreens only: on other devices KOReader's menu is left as it is.

@module homescreen_reader
--]]

local Blitbuffer = require("ffi/blitbuffer")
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
local OverlapGroup = require("ui/widget/overlapgroup")
local ReaderMenu = require("apps/reader/modules/readermenu")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local SETTING = "homescreen_reading_controls"
local THEME_SETTING = "homescreen_theme" -- per book
local function enabled() return G_reader_settings:nilOrTrue(SETTING) end

-- Settings saved under the names used by earlier versions.
local OLD_SETTING, OLD_THEME_SETTING, OLD_SCALE = "applebooks_ui", "applebooks_ui_theme", "applebooks_bubble_scale"

local WHITE, BLACK = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK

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
    local ok, face = pcall(Font.getFace, Font, font_paths[file] or "cfont", size)
    return ok and face or Font:getFace("cfont", size)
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

-- A bubble's background: a white rounded square with a black border
-- (corners rounded a bit over a quarter of the way in), inside a thin white ring that keeps
-- the page's text from running up to the border.
local BUBBLE_CORNER = 0.28
local Circle = Widget:extend{ size = 0, border = 0, clear = 0 }
function Circle:getSize() return Geom:new{ w = self.size, h = self.size } end
function Circle:paintTo(bb, x, y)
    local s = self.size
    local radius = math.floor(s * BUBBLE_CORNER)
    local c = self.clear
    if c > 0 then
        bb:paintRoundedRect(x - c, y - c, s + 2 * c, s + 2 * c, WHITE, radius + c)
    end
    bb:paintRoundedRect(x, y, s, s, WHITE, radius)
    bb:paintBorder(x, y, s, s, self.border, BLACK, radius)
end

-- The menu button's icon: two bars over a row of three dots.
local MenuIcon = Widget:extend{ size = 0 }
function MenuIcon:getSize() return Geom:new{ w = self.size, h = self.size } end
function MenuIcon:paintTo(bb, x, y)
    local s = self.size
    local t = math.max(2, math.floor(s * 0.11))          -- bar thickness
    local w = math.floor(s * 0.80)
    local x0 = x + math.floor((s - w) / 2)
    local gap = math.floor(t * 1.7)
    local y0 = y + math.floor((s - (3 * t + 2 * gap)) / 2)
    bb:paintRoundedRect(x0, y0, w, t, BLACK, math.floor(t / 2))
    bb:paintRoundedRect(x0, y0 + t + gap, w, t, BLACK, math.floor(t / 2))
    local r = math.floor(t * 0.75)
    local cy = y0 + 2 * (t + gap) + math.floor(t / 2)
    for i = 0, 2 do
        bb:paintCircle(x0 + r + math.floor(i * (w - 2 * r) / 2), cy, r, BLACK)
    end
end

-- A small sun: a ring with eight rays.
local SunIcon = Widget:extend{ size = 0 }
function SunIcon:getSize() return Geom:new{ w = self.size, h = self.size } end
function SunIcon:paintTo(bb, x, y)
    local s = self.size
    local cx, cy = x + math.floor(s / 2), y + math.floor(s / 2)
    local t = math.max(2, math.floor(s * 0.09))
    bb:paintCircle(cx, cy, math.floor(s * 0.22), BLACK, t)
    for i = 0, 7 do
        local a = i * math.pi / 4
        local rx, ry = cx + math.floor(math.cos(a) * s * 0.40), cy + math.floor(math.sin(a) * s * 0.40)
        bb:paintCircle(rx, ry, math.floor(t * 0.8), BLACK)
    end
end

-- "Go to page": a page with a # on it (KOReader has no icon for it).
local GotoIcon = Widget:extend{ size = 0 }
function GotoIcon:getSize() return Geom:new{ w = self.size, h = self.size } end
function GotoIcon:paintTo(bb, x, y)
    local s = self.size
    local t = math.max(2, math.floor(s * 0.055))
    local pw, ph = math.floor(s * 0.70), math.floor(s * 0.92)
    local px, py = x + math.floor((s - pw) / 2), y + math.floor((s - ph) / 2)
    bb:paintBorder(px, py, pw, ph, t, BLACK, math.floor(s * 0.10))
    local hash = TextWidget:new{ text = "#", face = Font:getFace("cfont", math.max(8, math.floor(s * 0.40))) }
    local hs = hash:getSize()
    hash:paintTo(bb, px + math.floor((pw - hs.w) / 2), py + math.floor((ph - hs.h) / 2))
    hash:free()
end

-- `icon` is a KOReader icon name, or a function(size) returning a widget.
-- The button is drawn smaller than the area that takes the tap, so it looks light on the page
-- but stays as easy to hit as before.
local BUBBLE_LOOK = 0.82
local BUTTON_BORDER = math.max(2, Size.border.thick - 1)
local CLEAR = Screen:scaleBySize(4)
-- `selected`: drawn filled in (black, white icon), e.g. "this page is bookmarked".
local function bubble(icon, size, callback, selected)
    local look = math.floor(size * BUBBLE_LOOK)
    local icon_size = math.floor(look * 0.5)
    local glyph = type(icon) == "function" and icon(icon_size)
        or IconWidget:new{ icon = icon, width = icon_size, height = icon_size, invert = selected or nil }
    local Back = selected and Widget:extend{
        getSize = function() return Geom:new{ w = look, h = look } end,
        paintTo = function(_, bb, x, y)
            local r = math.floor(look * BUBBLE_CORNER)
            bb:paintRoundedRect(x - CLEAR, y - CLEAR, look + 2 * CLEAR, look + 2 * CLEAR, WHITE, r + CLEAR)
            bb:paintRoundedRect(x, y, look, look, BLACK, r)
        end,
    }:new{} or Circle:new{ size = look, border = BUTTON_BORDER, clear = CLEAR }
    return Tap:new{
        callback = callback,
        OverlapGroup:new{
            dimen = Geom:new{ w = size, h = size },
            CenterContainer:new{ dimen = Geom:new{ w = size, h = size }, Back },
            CenterContainer:new{ dimen = Geom:new{ w = size, h = size }, glyph },
        },
    }
end

-- One of the menu's pills: a white capsule with the buttons' outline, a label at the left and an
-- icon or a count at the right, inside the same white ring that keeps the page's text away.
local LeftContainer = require("ui/widget/container/leftcontainer")
local RightContainer = require("ui/widget/container/rightcontainer")
local function menuPill(w, h, label_face, label, right, callback)
    local inner = Geom:new{ w = w - 2 * BUTTON_BORDER, h = h - 2 * BUTTON_BORDER }
    local pad = math.floor(h * 0.42)
    local right_w = right and right:getSize().w or 0
    local text = TextWidget:new{ text = label, face = label_face, fgcolor = BLACK,
        max_width = inner.w - 2 * pad - right_w - pad }
    local content = OverlapGroup:new{
        dimen = inner:copy(), allow_mirroring = false,
        LeftContainer:new{ dimen = inner:copy(), HorizontalGroup:new{ HorizontalSpan:new{ width = pad }, text } },
    }
    if right then
        table.insert(content, RightContainer:new{ dimen = inner:copy(),
            HorizontalGroup:new{ align = "center", right, HorizontalSpan:new{ width = pad } } })
    end
    local capsule = FrameContainer:new{
        background = WHITE, color = BLACK, bordersize = BUTTON_BORDER, padding = 0, margin = 0,
        -- FrameContainer adds the border to the radius, so this makes a full capsule
        radius = math.floor(h / 2) - BUTTON_BORDER - 1,
        content,
    }
    local ring = FrameContainer:new{ background = WHITE, bordersize = 0, margin = 0, padding = CLEAR,
        radius = math.floor(h / 2) + CLEAR - 1, capsule }
    return callback and Tap:new{ callback = callback, ring } or ring
end

-- A rounded tile of fixed size; inverted when selected.
local function tile(w, h, content_fn, selected, callback)
    local fg = selected and WHITE or BLACK
    return Tap:new{
        callback = callback,
        FrameContainer:new{
            width = w, height = h, padding = 0, margin = 0,
            radius = Size.radius.window, bordersize = Size.border.thick,
            background = selected and BLACK or WHITE,
            CenterContainer:new{
                dimen = Geom:new{ w = w - 2 * Size.border.thick, h = h - 2 * Size.border.thick },
                content_fn(fg),
            },
        },
    }
end

-- ---------------------------------------------------------------- the overlay

local Overlay = InputContainer:extend{
    ui = nil,
    mode = "controls", -- "controls" | "menu" | "light" (brightness) | "sheet"
    page_band = 0,
}

function Overlay:init()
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
    self.label = Font:getFace("cfont", 20)
    self.title = Font:getFace("smalltfont", 26)
    self:build()
end

function Overlay:layout()
    self.sw, self.sh = Screen:getWidth(), Screen:getHeight()
    self.dimen.w, self.dimen.h = self.sw, self.sh -- in place: the gesture ranges point at it
    -- button size: 54 px base × scale (default 1.3); setting "homescreen_button_scale"
    local scale = G_reader_settings:readSetting("homescreen_button_scale")
        or G_reader_settings:readSetting(OLD_SCALE) or 1.3
    self.B = Screen:scaleBySize(math.floor(54 * scale))
    self.M = Screen:scaleBySize(16)        -- edge margin
end

function Overlay:place(widget, x, y)
    widget.overlap_offset = { x, y }
    return widget
end

function Overlay:build()
    local ui, B, M = self.ui, self.B, self.M
    local group = OverlapGroup:new{ dimen = self.dimen:copy(), allow_mirroring = false }

    if self.mode ~= "sheet" then
        -- The title at the top, "page X of Y" at the bottom.
        self:addTitleAndPage(group)
        -- top right: Home
        table.insert(group, self:place(bubble("home", B, function() self:dismiss(); ui:onHome() end), self.sw - M - B, M))
    end

    if self.mode == "controls" then
        -- bottom right: the menu bubble
        table.insert(group, self:place(bubble(function(sz) return MenuIcon:new{ size = sz } end, B, function()
            self:setMode("menu")
        end), self.sw - M - B, self.sh - M - B))
    elseif self.mode == "menu" or self.mode == "light" then
        local row = self:buildButtonRow()
        local rs = row:getSize()
        local ry = self.sh - M - B - self.page_band
        table.insert(group, self:place(row, self.sw - M - rs.w, ry))
        local stack = self.mode == "menu" and self:buildStack() or self:buildLightPill()
        local ss = stack:getSize()
        local sx, sy = self.sw - M - ss.w, ry - Size.span.vertical_large - ss.h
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

local SECONDARY = Blitbuffer.gray(0.55)

-- A white band across the screen with gray text in the middle.
function Overlay:band(text, y, h, max_w)
    local t = TextWidget:new{ text = text, face = self.label, fgcolor = SECONDARY, max_width = max_w }
    return self:place(FrameContainer:new{
        background = WHITE, bordersize = 0, padding = 0, margin = 0,
        CenterContainer:new{ dimen = Geom:new{ w = self.sw, h = h }, t },
    }, 0, y)
end

function Overlay:addTitleAndPage(group)
    local ui = self.ui
    local h = Screen:scaleBySize(46)
    self.page_band = h
    local props = ui.document and ui.document:getProps() or {}
    local title = props.title and props.title ~= "" and props.title
        or (ui.document and ui.document.file or ""):match("([^/]+)%.[^.]+$") or ""
    -- keep clear of the Home bubble at the top right
    table.insert(group, self:band(title, 0, h, self.sw - 2 * (self.M + self.B) - Screen:scaleBySize(20)))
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
    local w = math.floor(self.sw * 0.80)
    local h = Screen:scaleBySize(48)
    local icon_size = Screen:scaleBySize(20)
    local function icon(name) return IconWidget:new{ icon = name, width = icon_size, height = icon_size } end
    local page, total = ui:getCurrentPage(), ui.document:getPageCount()
    local pct = total > 0 and math.floor(page / total * 100) or 0
    local marks = 0
    pcall(function() marks = #ui.annotation.annotations end)
    local count = TextWidget:new{ text = tostring(marks), face = self.label, fgcolor = BLACK }
    local items = {
        { T(_("Contents · %1%"), pct), icon("appbar.navigation"), self:closeThen(function() ui:handleEvent(Event:new("ShowToc")) end) },
        { _("Bookmarks & Highlights"), count, self:closeThen(function() ui:handleEvent(Event:new("ShowBookmark")) end) },
        { _("Search Book"), icon("appbar.search"), self:closeThen(function() ui:handleEvent(Event:new("ShowFulltextSearchInput")) end) },
        { _("Themes"), icon("appbar.textsize"), function() self:setMode("sheet") end },
    }
    local vg = VerticalGroup:new{ align = "right" }
    for i, it in ipairs(items) do
        if i > 1 then table.insert(vg, VerticalSpan:new{ width = Screen:scaleBySize(3) }) end
        table.insert(vg, menuPill(w, h, self.label, it[1], it[2], it[3]))
    end
    return vg
end

-- The row under the stack: brightness, settings, go to page, bookmark this page.
function Overlay:buildButtonRow()
    local ui, B = self.ui, self.B
    local marked = ui.bookmark and ui.bookmark:isPageBookmarked()
    local row = HorizontalGroup:new{ align = "center" }
    if Device:hasFrontlight() then
        table.insert(row, bubble(function(sz) return SunIcon:new{ size = sz } end, B, function()
            self:setMode(self.mode == "light" and "menu" or "light")
        end))
    end
    table.insert(row, bubble("appbar.settings", B, self:closeThen(function() ui.menu:onShowMenu() end)))
    table.insert(row, bubble(function(sz) return GotoIcon:new{ size = sz } end, B,
        self:closeThen(function() ui:handleEvent(Event:new("ShowGotoDialog")) end)))
    table.insert(row, bubble("bookmark", B, function()
        ui:handleEvent(Event:new("ToggleBookmark"))
        self:setMode(self.mode) -- show the new state
    end, marked))
    return row
end

-- Brightness, shown in place of the stack when the sun is tapped.
function Overlay:buildLightPill()
    local w = math.floor(self.sw * 0.80)
    local h = Screen:scaleBySize(56)
    local inner_w = w - 2 * BUTTON_BORDER
    local capsule = FrameContainer:new{
        background = WHITE, color = BLACK, bordersize = BUTTON_BORDER, padding = 0, margin = 0,
        radius = math.floor(h / 2) - BUTTON_BORDER - 1,
        self:buildBrightnessRow(inner_w, h - 2 * BUTTON_BORDER),
    }
    return FrameContainer:new{ background = WHITE, bordersize = 0, margin = 0, padding = CLEAR,
        radius = math.floor(h / 2) + CLEAR - 1, capsule }
end

-- Brightness: sun · − · a bar of 12 steps (tap anywhere on it) · +
local Bar = InputContainer:extend{ width = 0, height = 0, steps = 12, level = 0, max = 24, on_set = nil }
function Bar:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.ges_events = { TapBar = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
end
function Bar:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local gap = math.max(2, math.floor(self.width / (self.steps * 6)))
    local sw = math.floor((self.width - gap * (self.steps - 1)) / self.steps)
    local per = self.max / self.steps
    for i = 1, self.steps do
        local sx = x + (i - 1) * (sw + gap)
        if self.level >= i * per - per / 2 then
            bb:paintRoundedRect(sx, y, sw, self.height, BLACK, Size.radius.default)
        else
            bb:paintBorder(sx, y, sw, self.height, Size.border.thick, BLACK, Size.radius.default)
        end
    end
end
function Bar:onTapBar(_, ges)
    local frac = (ges.pos.x - self.dimen.x) / self.dimen.w
    local step = math.max(0, math.min(self.steps, math.ceil(frac * self.steps)))
    if self.on_set then self.on_set(math.floor(step * self.max / self.steps + 0.5)) end
    return true
end

function Overlay:buildBrightnessRow(W, row_h)
    local powerd = Device:getPowerDevice()
    local level = powerd:isFrontlightOn() and powerd:frontlightIntensity() or 0
    local function set(v)
        v = math.max(powerd.fl_min, math.min(powerd.fl_max, v))
        powerd:setIntensity(v)
        self:refreshCard()
    end
    -- − and + move one step of the bar, from the step the light is nearest to now.
    local steps = 12
    local per = powerd.fl_max / steps
    local function step(delta)
        local now = math.floor(level / per + 0.5)
        set(math.floor((now + delta) * per + 0.5))
    end
    local P = Size.padding.large * 2
    local icon = Screen:scaleBySize(26)
    local btn = Screen:scaleBySize(40)
    local gap = Size.padding.large
    local bar_w = W - 2 * P - icon - 2 * btn - 4 * gap
    local function sign(s) return function(fg) return TextWidget:new{ text = s, face = Font:getFace("cfont", 22), bold = true, fgcolor = fg } end end
    return CenterContainer:new{
        dimen = Geom:new{ w = W, h = row_h },
        HorizontalGroup:new{ align = "center",
            SunIcon:new{ size = icon },
            HorizontalSpan:new{ width = gap },
            tile(btn, btn, sign("−"), false, function() step(-1) end),
            HorizontalSpan:new{ width = gap },
            Bar:new{ width = bar_w, height = Screen:scaleBySize(18), steps = steps, level = level,
                max = powerd.fl_max, on_set = set },
            HorizontalSpan:new{ width = gap },
            tile(btn, btn, sign("+"), false, function() step(1) end),
        },
    }
end

-- Redraw just the card (fast e-ink refresh) after a brightness change.
function Overlay:refreshCard()
    self:build()
    UIManager:setDirty(self, "fast", self.card_region)
end

-- ---------------------------------------------------------------- Themes & Settings sheet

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

function Overlay:buildSheet()
    local ui = self.ui
    local W = self.sw - 2 * self.M
    local P = Size.padding.large * 2
    local inner = W - 2 * P
    local gap = Size.padding.large
    local vg = VerticalGroup:new{ align = "left" }

    -- header: title + close
    local title = TextWidget:new{ text = _("Themes"), face = self.title, bold = true }
    local close = Tap:new{ callback = function() self:setMode("controls") end,
        IconWidget:new{ icon = "close", width = Screen:scaleBySize(30), height = Screen:scaleBySize(30) } }
    table.insert(vg, HorizontalGroup:new{ align = "center", title,
        HorizontalSpan:new{ width = inner - title:getSize().w - close:getSize().w }, close })
    -- "Options ›" opens KOReader's own typography panel
    table.insert(vg, Tap:new{
        callback = function() self:dismiss(); UIManager:nextTick(function() ui:handleEvent(Event:new("ShowConfigMenu")) end) end,
        TextWidget:new{ text = _("Options") .. " ›", face = self.label, fgcolor = Blitbuffer.COLOR_DARK_GRAY },
    })
    table.insert(vg, VerticalSpan:new{ width = gap * 2 })

    -- size and layout row (reflowable books only)
    if ui.rolling then
        local h = Screen:scaleBySize(52)
        local w4 = math.floor((inner - 3 * gap) / 4)
        local mode = ui.view.view_mode
        local function txt(s, size, bold) return function(fg) return TextWidget:new{ text = s, face = Font:getFace("cfont", size), bold = bold, fgcolor = fg } end end
        table.insert(vg, HorizontalGroup:new{
            tile(w4, h, txt("A", 18), false, function() ui:handleEvent(Event:new("ChangeSize", -1)) end),
            HorizontalSpan:new{ width = gap },
            tile(w4, h, txt("A", 30, true), false, function() ui:handleEvent(Event:new("ChangeSize", 1)) end),
            HorizontalSpan:new{ width = gap },
            tile(w4, h, txt(_("Pages"), 18), mode == "page", function()
                ui:handleEvent(Event:new("SetViewMode", "page")); self:setMode("sheet") end),
            HorizontalSpan:new{ width = gap },
            tile(w4, h, txt(_("Scroll"), 18), mode == "scroll", function()
                ui:handleEvent(Event:new("SetViewMode", "scroll")); self:setMode("sheet") end),
        })
        table.insert(vg, VerticalSpan:new{ width = gap * 2 })
    end

    -- themes (all three for books; Light/Dark only for PDFs and comics)
    local current = ui.doc_settings:readSetting(THEME_SETTING) or ui.doc_settings:readSetting(OLD_THEME_SETTING)
    local themes = {}
    for _, th in ipairs(THEMES) do
        if ui.rolling or th.id == "original" or th.id == "quiet" then themes[#themes + 1] = th end
    end
    local tw = math.floor((inner - 2 * gap) / 3)
    local th_h = Screen:scaleBySize(96)
    local row
    for i, th in ipairs(themes) do
        if (i - 1) % 3 == 0 then
            if row then table.insert(vg, row); table.insert(vg, VerticalSpan:new{ width = gap }) end
            row = HorizontalGroup:new{}
        else
            table.insert(row, HorizontalSpan:new{ width = gap })
        end
        local selected = (current == th.id) or (current == nil and th.id == "original" and not G_reader_settings:isTrue("night_mode"))
        table.insert(row, tile(tw, th_h, function(fg)
            return VerticalGroup:new{ align = "center",
                TextWidget:new{ text = "Aa", face = faceFor(th.file, 30), fgcolor = fg, bold = th.weight > 0 },
                TextWidget:new{ text = th.name, face = Font:getFace("cfont", 15), fgcolor = fg, bold = true },
            }
        end, selected, function()
            self:applyTheme(th)
            self:setMode("sheet")
        end))
    end
    if row then table.insert(vg, row) end

    return FrameContainer:new{
        width = W, background = WHITE, bordersize = Size.border.thick,
        radius = Size.radius.window * 3, padding = P, margin = 0, vg,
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
