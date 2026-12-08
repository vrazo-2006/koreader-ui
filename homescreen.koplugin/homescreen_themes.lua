--[[--
"Themes & Settings": the reading settings sheet in a book.

A card that rises from the bottom of the page (the rest of the page stays in
view, and tapping it closes the card) with only the everyday choices:

  * text size (smaller / larger) and page or scroll view
  * brightness (on devices with a frontlight)
  * six themes, each a ready-made combination of font, weight, line spacing,
    margins and light or dark page

Everything else KOReader can do is one tap away: "Fine-tune text" opens
KOReader's own typesetting panel, and "All settings" opens the full menu.

A theme applies to the book that's open and becomes the default for books
opened later, like a reading theme should.

@module homescreen_themes
--]]

local BaseScreen = require("homescreen_base")
local Device = require("device")
local Event = require("ui/event")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local Notification = require("ui/widget/notification")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("gettext")
local Screen = Device.screen

local Theme = BaseScreen.Theme
local Tappable = BaseScreen.Tappable

local FONT_STEP = 2 -- text size change per tap (KOReader font size units)

-- Card faces on e-ink: page shade and the color of the "Aa" sample.
local GRAY = require("ffi/blitbuffer").gray

--- The themes. `font = false` means the reader's own default font (what the book used before
-- any theme was picked). Margins are KOReader's left/right page margins.
local THEMES = {
    { id = "original", name = _("Original"), font = false, line = 100, margin = 15, weight = 0,
      sample = Theme.SERIF, bg = Theme.WHITE, fg = Theme.TEXT },
    { id = "quiet", name = _("Quiet"), font = false, line = 100, margin = 15, weight = 0, night = true,
      sample = Theme.SERIF, bg = GRAY(0.55), fg = GRAY(0.12) },
    { id = "paper", name = _("Paper"), font = "Noto Serif", line = 110, margin = 20, weight = 0.5,
      sample = Theme.SERIF, bg = GRAY(0.1), fg = Theme.TEXT },
    { id = "bold", name = _("Bold"), font = "Noto Sans", line = 105, margin = 15, weight = 1,
      sample = Theme.SANS_BOLD, bg = Theme.WHITE, fg = Theme.TEXT },
    { id = "calm", name = _("Calm"), font = "Noto Serif", line = 125, margin = 30, weight = 0,
      sample = Theme.SERIF, bg = GRAY(0.04), fg = GRAY(0.75) },
    { id = "focus", name = _("Focus"), font = "Noto Sans", line = 120, margin = 50, weight = 0,
      sample = Theme.SANS, bg = Theme.WHITE, fg = GRAY(0.6) },
}

--- The reader's default font before any theme changed it (remembered the first time).
local function originalFont(ui)
    local saved = G_reader_settings:readSetting("homescreen_original_font")
    if saved then return saved end
    local font = G_reader_settings:readSetting("cre_font") or ui.document.default_font
    G_reader_settings:saveSetting("homescreen_original_font", font)
    return font
end

local function isNight()
    return G_reader_settings:isTrue("night_mode")
end

--- Runs fn without KOReader's "Font size set to…" popups (a theme changes several things at once).
local function quietly(fn)
    local orig = Notification.notify
    Notification.notify = function() end
    local ok, err = pcall(fn)
    Notification.notify = orig
    if not ok then error(err, 0) end
end

--- A thin bar showing the frontlight level. Tap anywhere on it to set the level there.
local LevelBar = InputContainer:extend{
    width = nil,
    height = nil,
    fraction = 0,
    on_set = nil, -- function(fraction)
}

function LevelBar:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.ges_events = { TapLevel = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    local bar_h = math.max(2, math.floor(self.height / 7))
    local done = math.floor(self.width * math.max(0, math.min(1, self.fraction)))
    self[1] = CenterContainer:new{
        dimen = Geom:new{ w = self.width, h = self.height },
        HorizontalGroup:new{
            LineWidget:new{ dimen = Geom:new{ w = done, h = bar_h }, background = Theme.TEXT },
            LineWidget:new{ dimen = Geom:new{ w = self.width - done, h = bar_h }, background = Theme.TRACK },
        },
    }
end

function LevelBar:onTapLevel(arg, ges)
    if self.dimen.x and self.on_set then
        self.on_set((ges.pos.x - self.dimen.x) / self.dimen.w)
    end
    return true
end


local ThemesSheet = InputContainer:extend{
    ui = nil,
    icons_dir = nil,
    on_fine_tune = nil,    -- opens KOReader's typesetting panel
    on_all_settings = nil, -- opens the full menu
    covers_footer = true,
}

for __, name in ipairs({ "setupMetrics", "px", "fontSize", "text", "row", "vspan", "splitRow" }) do
    ThemesSheet[name] = BaseScreen[name]
end

--- Icons keep their transparency here: several sit on gray.
function ThemesSheet:icon(name, size)
    return IconWidget:new{ file = self.icons_dir .. "/" .. name .. ".svg", width = size, height = size, alpha = true }
end

function ThemesSheet:init()
    local size = Screen:getSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = size.w, h = size.h }
    self:setupMetrics()
    self.card_dimen = Geom:new{ x = 0, y = 0, w = size.w, h = 0 }
    self.ges_events = {
        TapOutside = { GestureRange:new{ ges = "tap", range = self.dimen } },
        SwipeSheet = { GestureRange:new{ ges = "swipe", range = self.card_dimen } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    self:build()
end

function ThemesSheet:isText()
    return self.ui.rolling ~= nil
end

-- Actions ---------------------------------------------------------------------

function ThemesSheet:close()
    UIManager:close(self, "ui", self.card_dimen)
end

function ThemesSheet:onClose()
    self:close()
    return true
end

function ThemesSheet:onTapOutside(arg, ges)
    if ges.pos:notIntersectWith(self.card_dimen) then
        self:close()
    end
    return true
end

function ThemesSheet:onSwipeSheet(arg, ges)
    if ges.direction == "south" then
        self:close()
    end
    return true
end

function ThemesSheet:refresh()
    self:build()
    UIManager:setDirty(self, "ui", self.card_dimen)
end

function ThemesSheet:changeSize(delta)
    local conf = self.ui.document.configurable
    quietly(function()
        self.ui:handleEvent(Event:new("SetFontSize", conf.font_size + delta))
    end)
    G_reader_settings:saveSetting("copt_font_size", conf.font_size)
    self:refresh()
end

function ThemesSheet:setViewMode(mode)
    if self.ui.view.view_mode == mode then return end
    local conf = self.ui.document.configurable
    quietly(function()
        self.ui:handleEvent(Event:new("SetViewMode", mode))
    end)
    -- ConfigDialog normally stores this; do it so the book remembers it.
    conf.view_mode = mode == "page" and 0 or 1
    G_reader_settings:saveSetting("copt_view_mode", conf.view_mode)
    self:refresh()
end

function ThemesSheet:setBrightness(fraction)
    local powerd = Device:getPowerDevice()
    local level = powerd.fl_min + math.floor(fraction * (powerd.fl_max - powerd.fl_min) + 0.5)
    level = math.max(powerd.fl_min, math.min(powerd.fl_max, level))
    powerd:setIntensity(level)
    self:refresh()
end

function ThemesSheet:applyTheme(theme)
    local ui = self.ui
    if self:isText() then
        local conf = ui.document.configurable
        local face = theme.font or originalFont(ui)
        quietly(function()
            ui:handleEvent(Event:new("SetFont", face))
            ui:handleEvent(Event:new("SetLineSpace", theme.line))
            ui:handleEvent(Event:new("SetFontBaseWeight", theme.weight))
            conf.h_page_margins = { theme.margin, theme.margin }
            ui:handleEvent(Event:new("SetPageHorizMargins", { theme.margin, theme.margin }))
        end)
        -- The default for books opened later.
        G_reader_settings:saveSetting("cre_font", face)
        G_reader_settings:saveSetting("copt_line_spacing", theme.line)
        G_reader_settings:saveSetting("copt_font_base_weight", theme.weight)
        G_reader_settings:saveSetting("copt_h_page_margins", { theme.margin, theme.margin })
    end
    if (theme.night or false) ~= isNight() then
        ui:handleEvent(Event:new("SetNightMode", theme.night or false))
    end
    self:refresh()
end

--- The theme matching the current settings, or nil when they've been customized.
function ThemesSheet:currentTheme()
    local night = isNight()
    if not self:isText() then
        return night and "quiet" or "original"
    end
    local ui = self.ui
    local conf = ui.document.configurable
    local margins = conf.h_page_margins or {}
    for __, theme in ipairs(THEMES) do
        local face = theme.font or originalFont(ui)
        if ui.font.font_face == face and conf.line_spacing == theme.line
                and conf.font_base_weight == theme.weight
                and margins[1] == theme.margin and margins[2] == theme.margin
                and (theme.night or false) == night then
            return theme.id
        end
    end
end

-- Pieces ------------------------------------------------------------------------

function ThemesSheet:closeButton()
    local size = self:px(52)
    return Tappable:new{
        callback = function() self:close() end,
        FrameContainer:new{
            bordersize = 0,
            padding = 0,
            radius = math.floor(size / 2),
            background = Theme.PLACEHOLDER,
            CenterContainer:new{
                dimen = Geom:new{ w = size, h = size },
                IconWidget:new{ icon = "close", width = self:px(26), height = self:px(26), alpha = true },
            },
        },
    }
end

--- "Fine-tune text ›"
function ThemesSheet:moreLink(label, callback)
    return Tappable:new{
        callback = callback,
        HorizontalGroup:new{
            align = "center",
            self:text(label, Theme.SANS, 19),
            HorizontalSpan:new{ width = self:px(4) },
            IconWidget:new{ icon = "chevron.right", width = self:px(22), height = self:px(22) },
        },
    }
end

--- A rounded gray track holding equal segments. A selected segment is a white pill with a border.
-- segments: { { widget, selected = bool, callback = fn }, ... }
function ThemesSheet:segmented(width, segments)
    local pad = self:px(5)
    local inner_w = width - 2 * pad
    local seg_h = self:px(62) - 2 * pad
    local seg_w = math.floor(inner_w / #segments)
    local row = OverlapGroup:new{ dimen = Geom:new{ w = inner_w, h = seg_h }, allow_mirroring = false }
    for i, seg in ipairs(segments) do
        local x = (i - 1) * seg_w
        if i > 1 and not seg.selected and not segments[i - 1].selected then
            -- a divider between two plain segments
            local divider = LineWidget:new{
                dimen = Geom:new{ w = self.rule_h, h = math.floor(seg_h / 2) },
                background = Theme.BORDER,
            }
            divider.overlap_offset = { x, math.floor(seg_h / 4) }
            table.insert(row, divider)
        end
        local border = seg.selected and self.rule_h or 0
        local button = Tappable:new{
            callback = seg.callback,
            FrameContainer:new{
                bordersize = border,
                color = Theme.BORDER,
                background = seg.selected and Theme.WHITE or nil,
                radius = self:px(12),
                padding = 0,
                CenterContainer:new{
                    dimen = Geom:new{ w = seg_w - 2 * border, h = seg_h - 2 * border },
                    seg[1],
                },
            },
        }
        button.overlap_offset = { x, 0 }
        table.insert(row, button)
    end
    return FrameContainer:new{
        bordersize = 0,
        padding = pad,
        radius = self:px(16),
        background = Theme.FIELD,
        row,
    }
end

function ThemesSheet:sizeAndLayoutRow()
    local gap = self:px(18)
    local w = self.content_w
    local view_mode = self.ui.view.view_mode
    local size_w = math.floor((w - gap) * 0.58)
    local mode_w = w - gap - size_w
    return HorizontalGroup:new{
        align = "center",
        self:segmented(size_w, {
            { self:text("A", Theme.SANS, 20), callback = function() self:changeSize(-FONT_STEP) end },
            { self:text("A", Theme.SANS_BOLD, 30), callback = function() self:changeSize(FONT_STEP) end },
        }),
        HorizontalSpan:new{ width = gap },
        self:segmented(mode_w, {
            { self:icon("page", self:px(32)), selected = view_mode == "page",
              callback = function() self:setViewMode("page") end },
            { self:icon("scroll", self:px(32)), selected = view_mode == "scroll",
              callback = function() self:setViewMode("scroll") end },
        }),
    }
end

function ThemesSheet:brightnessRow()
    local powerd = Device:getPowerDevice()
    local range = math.max(1, powerd.fl_max - powerd.fl_min)
    local level = powerd:isFrontlightOn() and powerd:frontlightIntensity() or powerd.fl_min
    local small, big = self:px(26), self:px(36)
    local step = 1 / range
    local fraction = (level - powerd.fl_min) / range
    local bar_w = self.content_w - small - big - 2 * self:px(28)
    return HorizontalGroup:new{
        align = "center",
        Tappable:new{ callback = function() self:setBrightness(math.max(0, fraction - step)) end,
            self:icon("sun", small) },
        HorizontalSpan:new{ width = self:px(28) },
        LevelBar:new{ width = bar_w, height = self:px(48), fraction = fraction,
            on_set = function(f) self:setBrightness(f) end },
        HorizontalSpan:new{ width = self:px(28) },
        Tappable:new{ callback = function() self:setBrightness(math.min(1, fraction + step)) end,
            self:icon("sun", big) },
    }
end

function ThemesSheet:themeCard(theme, width, selected)
    local height = self:px(128)
    local border = selected and math.max(2, self:px(4)) or self.rule_h
    local content = VerticalGroup:new{
        align = "center",
        TextWidget:new{
            text = "Aa",
            face = Font:getFace(theme.sample, self:fontSize(40)),
            fgcolor = theme.night and Theme.WHITE or theme.fg,
            padding = 0,
        },
        self:vspan(2),
        TextWidget:new{
            text = theme.name,
            face = Font:getFace(Theme.SANS_BOLD, self:fontSize(16)),
            fgcolor = theme.night and Theme.WHITE or (theme.id == "focus" and GRAY(0.6) or Theme.TEXT),
            padding = 0,
        },
    }
    return Tappable:new{
        callback = function() self:applyTheme(theme) end,
        FrameContainer:new{
            bordersize = border,
            color = selected and Theme.TEXT or Theme.BORDER,
            background = theme.bg,
            radius = self:px(16),
            padding = 0,
            CenterContainer:new{
                dimen = Geom:new{ w = width - 2 * border, h = height - 2 * border },
                content,
            },
        },
    }
end

function ThemesSheet:themeGrid()
    local cols, gap = 3, self:px(16)
    local themes = THEMES
    if not self:isText() then
        themes = { THEMES[1], THEMES[2] } -- PDFs and comics: light or dark page only
    end
    local current = self:currentTheme()
    local card_w = math.floor((self.content_w - (cols - 1) * gap) / cols)
    local grid = VerticalGroup:new{ align = "left" }
    local line
    for i, theme in ipairs(themes) do
        if (i - 1) % cols == 0 then
            if line then table.insert(grid, VerticalSpan:new{ width = gap }) end
            line = HorizontalGroup:new{ align = "top" }
            table.insert(grid, line)
        else
            table.insert(line, HorizontalSpan:new{ width = gap })
        end
        table.insert(line, self:themeCard(theme, card_w, theme.id == current))
    end
    return grid
end

function ThemesSheet:build()
    local body = VerticalGroup:new{
        align = "left",
        self:vspan(26),
        self:splitRow(56, self:text(_("Themes & Settings"), Theme.SANS_BOLD, 28), self:closeButton()),
        self:vspan(2),
    }
    local links = HorizontalGroup:new{ align = "center" }
    if self.on_fine_tune and self:isText() then
        table.insert(links, self:moreLink(_("Fine-tune text"), function()
            self:close()
            self.on_fine_tune()
        end))
        table.insert(links, HorizontalSpan:new{ width = self:px(36) })
    end
    if self.on_all_settings then
        table.insert(links, self:moreLink(_("All settings"), function()
            self:close()
            self.on_all_settings()
        end))
    end
    table.insert(body, self:row(self:px(36), links))
    table.insert(body, self:vspan(22))
    if self:isText() then
        table.insert(body, self:sizeAndLayoutRow())
        table.insert(body, self:vspan(18))
    end
    if Device:hasFrontlight() then
        table.insert(body, self:brightnessRow())
        table.insert(body, self:vspan(14))
    end
    table.insert(body, self:themeGrid())
    table.insert(body, self:vspan(34))

    local border = self.rule_h
    local card = FrameContainer:new{
        bordersize = border,
        color = Theme.BORDER,
        background = Theme.WHITE,
        radius = self:px(28),
        padding = 0,
        padding_left = self.margin - border,
        padding_right = self.margin - border,
        body,
    }
    local card_h = card:getSize().h
    -- Mutated in place: the gesture ranges refer to it.
    self.card_dimen.y = self.dimen.h - card_h
    self.card_dimen.h = card_h
    self[1] = VerticalGroup:new{
        VerticalSpan:new{ width = self.dimen.h - card_h }, -- the page shows through here
        card,
    }
end

function ThemesSheet:onShow()
    UIManager:setDirty(self, "ui", self.card_dimen)
    return true
end

ThemesSheet.THEMES = THEMES

return ThemesSheet
