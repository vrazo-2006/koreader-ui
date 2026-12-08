--[[--
KOReader's own screens (lists, dialogs, keyboards' input boxes, the bottom settings panel,
the file browser) in the home screen's style, so nothing looks like a different app:

  * outlines in the same gray as the reading controls, with the boxes' rounded corners
  * separator lines in the light gray rule color instead of black
  * button labels in regular-weight sans, like the settings rows
  * titles in the serif used for the home screen and settings titles
  * icons from this plugin's set (same stroke and caps) where there's a match

Only looks change: every dialog, list and button still does what KOReader made it do.
Applied when the plugin loads, if the home screen is on (turning it off takes effect after a
restart, like KOReader's own UI settings).

@module homescreen_style
--]]

local BaseScreen = require("homescreen_base")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local IconWidget = require("ui/widget/iconwidget")
local LineWidget = require("ui/widget/linewidget")
local Menu = require("ui/widget/menu")
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")

local Theme = BaseScreen.Theme

local Style = {}

-- KOReader icon name -> this plugin's icon (icons/<name>.svg).
local ICON_MAP = {
    ["chevron.left"] = "chevron_left",
    ["chevron.right"] = "chevron_right",
    ["chevron.first"] = "chevron_first",
    ["chevron.last"] = "chevron_last",
    ["chevron.up"] = "chevron_up",
    ["back.top"] = "chevron_up",
    ["control.expand"] = "chevron_right",
    ["control.collapse"] = "chevron_down",
    ["close"] = "close",
    ["home"] = "home",
    ["plus"] = "plus",
    ["bookmark"] = "bookmark",
    ["appbar.menu"] = "menu",
    ["appbar.settings"] = "settings",
    ["appbar.search"] = "search",
    ["appbar.navigation"] = "contents",
    ["appbar.filebrowser"] = "library",
}

-- Separator lines made in these KOReader files are recolored. Others (the text cursor,
-- the bottom panel's active-tab marker, progress bars) keep their meaning-carrying black.
local LINE_SOURCES = {
    "ui/widget/titlebar.lua", "ui/widget/buttontable.lua", "ui/widget/buttondialog.lua",
    "ui/widget/keyvaluepage.lua", "ui/widget/sortwidget.lua", "ui/widget/openwithdialog.lua",
    "ui/widget/radiobuttontable.lua", "ui/widget/footnotewidget.lua", "ui/widget/bookstatuswidget.lua",
    "ui/widget/touchmenu.lua", "apps/reader/modules/readerbookmark.lua",
    "apps/reader/modules/readersearch.lua", "ui/widget/configdialog.lua",
}

local function fromSeparatorSource()
    local info = debug.getinfo(3, "S") -- 1: this, 2: LineWidget.new below, 3: its caller
    local src = info and info.source or ""
    for __, s in ipairs(LINE_SOURCES) do
        if src:find(s, 1, true) then return true end
    end
    return false
end

local ICONS_DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/icons"

function Style.install(enabled)
    local icons_dir = ICONS_DIR
    if Style._installed or not enabled() then return end
    Style._installed = true
    local m = BaseScreen.metrics()

    -- Outlines: the floating gray, with the boxes' corners.
    FrameContainer.color = Theme.FLOAT_BORDER
    Size.radius.window = m.px(Theme.RADIUS)
    Size.radius.button = m.px(Theme.RADIUS)

    -- Separator lines: the light rule gray.
    local line_new = LineWidget.new
    LineWidget.new = function(class, o)
        o = o or {}
        -- (type() first: comparing a color with nil makes Blitbuffer's __eq crash)
        local bg = o.background
        local white = type(bg) == "cdata" and bg == Blitbuffer.COLOR_WHITE
        if not white and fromSeparatorSource() then
            o.background = Theme.RULE
        end
        return line_new(class, o)
    end

    -- Lists (contents, bookmarks, search results, the file browser): light rules between
    -- rows, and the numbers at the right (pages, sizes) in the secondary gray.
    Menu.line_color = Theme.RULE
    local MenuItem -- local to menu.lua: found through Menu:updateItems, which creates them
    for i = 1, 60 do
        local name, value = debug.getupvalue(Menu.updateItems, i)
        if not name then break end
        if name == "MenuItem" then MenuItem = value break end
    end
    if MenuItem then
        local item_init = MenuItem.init
        MenuItem.init = function(self, ...)
            if self.mandatory or self.mandatory_func then self.mandatory_dim = true end
            return item_init(self, ...)
        end
    end

    -- Buttons: regular-weight sans.
    Button.text_font_face = "cfont" -- NotoSans, Theme.SANS
    Button.text_font_bold = false

    -- Titles: the serif, regular weight.
    TitleBar.title_face_fullscreen = Font:getFace(Theme.SERIF, 26)
    TitleBar.title_face_not_fullscreen = Font:getFace(Theme.SERIF, 23)
    TitleBar.subtitle_face = Font:getFace(Theme.SANS, 17)

    -- Text boxes: the boxes' rounded corners, gray when not being typed in.
    local InputText = require("ui/widget/inputtext")
    local radius = m.px(Theme.RADIUS)
    local input_init = InputText.initTextBox
    InputText.initTextBox = function(self, ...)
        input_init(self, ...)
        local frame = self._frame_textwidget
        if frame then
            frame.radius = radius
            if not self.focused then frame.color = Theme.BORDER end
        end
    end
    local input_unfocus = InputText.unfocus
    InputText.unfocus = function(self, ...)
        input_unfocus(self, ...)
        if self._frame_textwidget then self._frame_textwidget.color = Theme.BORDER end
    end

    -- Switches (the bottom settings panel): the picked option filled black, like the
    -- settings page's choices; labels in regular weight; a gray outline.
    local ToggleSwitch = require("ui/widget/toggleswitch")
    ToggleSwitch.fgcolor = Theme.TEXT
    for i = 1, 60 do
        local name, value = debug.getupvalue(ToggleSwitch.init, i)
        if not name then break end
        if name == "ToggleLabel" then value.bold = false break end
    end
    local toggle_init = ToggleSwitch.init
    ToggleSwitch.init = function(self, ...)
        toggle_init(self, ...)
        if self.toggle_frame then self.toggle_frame.color = Theme.BORDER end
    end

    -- Icons: this plugin's set where there's a match.
    local icon_init = IconWidget.init
    IconWidget.init = function(self, ...)
        if not self.image and not self.file and self.icon and ICON_MAP[self.icon] then
            self.file = icons_dir .. "/" .. ICON_MAP[self.icon] .. ".svg"
        end
        return icon_init(self, ...)
    end
end

return Style
