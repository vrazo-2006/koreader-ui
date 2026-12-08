--[[--
Settings screen: KOReader's file manager menu, drawn in the home screen's style.

It is a TouchMenu underneath, so every menu item, callback and submenu works
exactly as before (callbacks still get a touchmenu_instance with updateItems(),
closeMenu(), item_table...). Only the look and the navigation change:

  * a full-screen page with a serif title, like the home screen
  * text tabs ("Files", "Settings", "Tools"...) instead of unlabeled icons
  * "Back" at the top left, and a breadcrumb showing where you are
  * groups of settings in outlined rounded boxes
  * switches for on/off settings, a dot for choices, a chevron for submenus,
    and the current value ("Sort by: name") shown at the right in gray

It opens on a short page of everyday settings (`simple_tab`, see homescreen_quick).
"All settings" at the bottom of it switches to KOReader's full menu, in tabs;
"‹ Settings" at the top of that comes back.

@module homescreen_settings
--]]

local BaseScreen = require("homescreen_base")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local TextWidget = require("ui/widget/textwidget")
local TouchMenu = require("ui/widget/touchmenu")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local util = require("util")
local T = require("ffi/util").template
local _ = require("gettext")
local Input = Device.input
local Screen = Device.screen

local Theme = BaseScreen.Theme
local Tappable = BaseScreen.Tappable

-- Design units (see homescreen_base).
local ROW_H = 68
local ROW_PAD = 24      -- left and right padding inside a row
local BOX_PAD = 6       -- above the first and below the last row of a box
local BOX_GAP = 16      -- between boxes
local BOX_RADIUS = 12
local LABEL_SIZE = 22
local VALUE_SIZE = 19
local FOOTER_H = 70

--- Names for the tabs, which KOReader only shows as icons.
local TAB_LABELS = {
    ["appbar.filebrowser"] = _("Files"),
    ["appbar.settings"] = _("Settings"),
    ["appbar.tools"] = _("Tools"),
    ["appbar.search"] = _("Search"),
    ["appbar.menu"] = _("More"),
    -- In a book
    ["appbar.navigation"] = _("Navigate"),
    ["appbar.typeset"] = _("Text"),
}

-- In a book the menu is a sheet over the top of the page, at most this much of the screen tall.
local SHEET_MAX = 0.72
local SHEET_ROW_H = 62
local SHEET_FOOTER_H = 58

local function tabLabel(tab, i)
    return TAB_LABELS[tab.icon] or tab.text or T(_("Tab %1"), i)
end

local function itemText(item)
    local text = item.text_func and item.text_func() or item.text
    return text or ""
end

--- "Sort by: name" -> "Sort by", "name". Text without a short value after ": " is all label.
local function splitValue(text)
    local label, value = text:match("^(.-):%s+(.+)$")
    if label and label ~= "" and #value <= 32 and not value:find(":%s") then
        return label, value
    end
    return text, nil
end

local function isEnabled(item)
    if item.enabled_func then
        return item.enabled_func() ~= false
    end
    return item.enabled ~= false
end

local function hasSubmenu(item)
    return item.sub_item_table ~= nil or item.sub_item_table_func ~= nil
end

--- One setting. Tap selects it, long-press shows its help.
local SettingsRow = InputContainer:extend{
    menu = nil,
    item = nil,
    width = nil,
    height = nil,
}

function SettingsRow:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.ges_events = {
        TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } },
        HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    self.enabled = isEnabled(self.item)
    local content, control_w, truncated = self.menu:rowContent(self.item, self.enabled, self.width, self.height)
    self.control_w = control_w
    self.text_truncated = truncated
    self.frame = FrameContainer:new{
        bordersize = 0,
        padding = 0,
        background = Theme.WHITE,
        content,
    }
    self[1] = self.frame
end

function SettingsRow:isEnabled()
    return self.enabled
end

--- Briefly inverts the row, like KOReader's own menus.
function SettingsRow:flash()
    local d = self.frame.dimen
    if G_reader_settings:isFalse("flash_ui") or not d then return end
    self.frame.invert = true
    UIManager:widgetInvert(self.frame, d.x, d.y, d.w)
    UIManager:setDirty(nil, "fast", d)
    UIManager:forceRePaint()
    UIManager:yieldToEPDC()
    self.frame.invert = false
    UIManager:widgetInvert(self.frame, d.x, d.y, d.w)
    UIManager:setDirty(nil, "ui", d)
end

function SettingsRow:onTapSelect(arg, ges)
    if not self.enabled then
        self.menu:showHelp(self.item, true)
        return true
    end
    -- Rows with their own buttons (steppers, choices): taps on those were handled already.
    if self.item.control_func and not self.item.callback then
        return true
    end
    -- Items with both a submenu and a switch: the switch toggles, the rest opens the submenu.
    local on_control = false
    if self.item.checkmark_callback and ges and ges.pos and self.dimen.x then
        on_control = ges.pos.x >= self.dimen.x + self.dimen.w - self.control_w
    end
    self:flash()
    self.menu:onMenuSelect(self.item, on_control)
    UIManager:forceRePaint()
    return true
end

function SettingsRow:onHoldSelect()
    if not self.enabled then
        self.menu:showHelp(self.item, true)
        return true
    end
    self.menu:onMenuHold(self.item, self.text_truncated)
    return true
end

local SettingsMenu = TouchMenu:extend{
    controller = nil, -- the home screen plugin
    icons_dir = nil,
    -- true in a book: drop down over the top of the page instead of covering the screen,
    -- so the book stays in view. Tapping the book below closes it.
    sheet = false,
    simple_tab = nil,   -- the short page of everyday settings shown first (homescreen_quick)
}

-- Share the home screen's metrics and building blocks.
for __, name in ipairs({ "setupMetrics", "px", "fontSize", "text", "row", "rule", "vspan", "icon",
                         "splitRow", "statusIcons", "batteryIcon" }) do
    SettingsMenu[name] = BaseScreen[name]
end

function SettingsMenu:init()
    self.screen_size = Screen:getSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.screen_size.w, h = self.screen_size.h }
    self.width = self.dimen.w
    self.show_parent = self.show_parent or self
    if not self.close_callback then
        self.close_callback = function()
            UIManager:close(self.show_parent)
        end
    end
    self:setupMetrics()
    self.layout = {}
    self.title_stack = {}

    if self.sheet then
        self.ges_events.TapCloseAllMenus = {
            GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = self.screen_size.w, h = self.screen_size.h } },
        }
    end
    self.ges_events.Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    self.ges_events.Pan = { GestureRange:new{ ges = "pan", range = self.dimen } } -- mouse wheel
    self.key_events.Back = { { Input.group.Back } }
    self.key_events.Close = { { "Menu" } }
    if Device:hasFewKeys() then
        self.key_events.Back = { { "Left" } }
    end
    self.key_events.NextPage = { { Input.group.PgFwd } }
    self.key_events.PrevPage = { { Input.group.PgBack } }

    self.all_tabs = self.tab_item_table
    local index = math.min(self.last_index or 1, #self.all_tabs)
    if not self:isPageTab(self.all_tabs[index]) then
        index = 1
    end
    self.all_index = index
    self:setMode(self.simple_tab ~= nil)
end

--- true: the short page of everyday settings; false: KOReader's full menu in tabs.
function SettingsMenu:setMode(simple)
    self.simple = simple and self.simple_tab ~= nil
    self.title_stack = {}
    self.pending_title = nil
    self.page = 1
    if self.simple then
        self.tab_item_table = { self.simple_tab }
        self:switchMenuTab(1)
    else
        self.tab_item_table = self.all_tabs
        self:switchMenuTab(self.all_index or 1)
    end
end

-- Navigation -------------------------------------------------------------------

function SettingsMenu:switchMenuTab(tab_num)
    self.highlight_id = nil
    TouchMenu.switchMenuTab(self, tab_num)
    -- The menu that opened us remembers last_index: keep it pointing at a tab of the full menu.
    if self.simple then
        self.last_index = self.all_index
    else
        self.all_index = self.last_index
    end
end

--- Back at the top of the full menu returns to the short page.
function SettingsMenu:backToUpperMenu(no_close)
    if #(self.item_table_stack or {}) == 0 and not self.simple and self.simple_tab then
        self:setMode(true)
        return
    end
    return TouchMenu.backToUpperMenu(self, no_close)
end

--- Searching looks through every setting, so it starts from the full menu.
function SettingsMenu:onShowMenuSearch()
    if self.simple then
        self:setMode(false)
    end
    return TouchMenu.onShowMenuSearch(self)
end

function SettingsMenu:onMenuSelect(item, tap_on_checkmark)
    self.highlight_id = nil
    -- Becomes the title if this item opens a submenu (see syncTitles).
    self.pending_title = (splitValue(itemText(item)))
    return TouchMenu.onMenuSelect(self, item, tap_on_checkmark)
end

--- Keeps one title per submenu level in step with TouchMenu's item_table_stack.
function SettingsMenu:syncTitles()
    local depth = #(self.item_table_stack or {})
    while #self.title_stack > depth do
        table.remove(self.title_stack)
    end
    while #self.title_stack < depth do
        table.insert(self.title_stack, self.pending_title or "")
    end
    self.pending_title = nil
end

--- Opens a menu path like "2.3.1" (from the settings search) and marks the item found.
function SettingsMenu:openMenu(path)
    if self.not_shown then
        self.not_shown = nil
        UIManager:show(self.show_parent)
    end
    local parts = {}
    for part in util.gsplit(path, "%.", false) do
        table.insert(parts, tonumber(part))
    end
    self:switchMenuTab(table.remove(parts, 1))
    while #parts > 1 do
        local item = self.item_table[table.remove(parts, 1)]
        if not item or not isEnabled(item) then return end
        self:onMenuSelect(item)
    end
    local target = self.item_table[parts[1]]
    if target then
        target.menu_item_id = target.menu_item_id or tostring(target)
        self.highlight_id = target.menu_item_id
        self:updateItems(nil, target.menu_item_id)
    end
end

function SettingsMenu:showHelp(item, disabled)
    local help_text = item.help_text_func and item.help_text_func(self) or item.help_text
    if help_text then
        UIManager:show(InfoMessage:new{ text = help_text })
    elseif disabled then
        UIManager:show(InfoMessage:new{
            text = _("This setting isn't available right now."),
            timeout = 2,
        })
    end
end

function SettingsMenu:goHome()
    local controller = self.controller
    self:closeMenu()
    if controller then
        controller:goHome()
    end
end

--- Tabs like "file browser" and "home" in a book are buttons, not pages of settings:
-- they get links in the header instead of tabs.
function SettingsMenu:isPageTab(tab)
    return not (tab.callback and tab.remember == false)
end

--- Runs one of the home screen plugin's "Home screen" / "Browse files" menu items.
function SettingsMenu:runShortcut(kind)
    for __, tab in ipairs(self.all_tabs or self.tab_item_table) do
        for ___, item in ipairs(tab) do
            if item.homescreen_shortcut == kind and item.callback then
                item.callback(self)
                return
            end
        end
    end
end

function SettingsMenu:hasShortcut(kind)
    local tab = (self.all_tabs or self.tab_item_table)[1]
    for __, item in ipairs(tab or {}) do
        if item.homescreen_shortcut == kind then return true end
    end
    return false
end

-- Pieces -----------------------------------------------------------------------

--- On/off switch: a pill with a knob, filled black when on.
function SettingsMenu:switch(on, enabled)
    local w, h = self:px(60), self:px(34)
    local border = math.max(1, self:px(2))
    local pad = self:px(4)
    local knob = h - 2 * (border + pad)
    local ink = enabled and Theme.TEXT or Theme.SECONDARY
    local knob_widget = FrameContainer:new{
        bordersize = 0,
        padding = 0,
        radius = math.floor(knob / 2),
        background = on and Theme.WHITE or (enabled and Theme.BORDER or Theme.PLACEHOLDER),
        CenterContainer:new{ dimen = Geom:new{ w = knob, h = knob }, VerticalSpan:new{ width = 0 } },
    }
    local inner = Geom:new{ w = w - 2 * (border + pad), h = knob }
    return FrameContainer:new{
        bordersize = border,
        color = on and ink or Theme.BORDER,
        background = on and ink or Theme.WHITE,
        radius = math.floor(h / 2),
        padding = pad,
        on and RightContainer:new{ dimen = inner, knob_widget }
            or LeftContainer:new{ dimen = inner, knob_widget },
    }
end

--- Choice marker: a ring, with a dot in it when selected.
function SettingsMenu:radio(on, enabled)
    local size = self:px(32)
    local border = math.max(1, self:px(2))
    local dot = self:px(14)
    local ink = enabled and Theme.TEXT or Theme.SECONDARY
    local inner = Geom:new{ w = size - 2 * border, h = size - 2 * border }
    local mark = on and FrameContainer:new{
        bordersize = 0,
        padding = 0,
        radius = math.floor(dot / 2),
        background = ink,
        CenterContainer:new{ dimen = Geom:new{ w = dot, h = dot }, VerticalSpan:new{ width = 0 } },
    } or VerticalSpan:new{ width = 0 }
    return FrameContainer:new{
        bordersize = border,
        color = on and ink or Theme.BORDER,
        radius = math.floor(size / 2),
        padding = 0,
        CenterContainer:new{ dimen = inner, mark },
    }
end

--- A small round button with a sign in it ("−", "+").
-- Screens that borrow these controls (the reading controls) can make them bigger and easier to
-- hit by setting, in design units: `control_size` (buttons and chips, default 46 and 44),
-- `target_h` (the invisible tap area's height) and `level_width` (stretch the brightness bar
-- to this total width).

--- A tap area `h` tall around `widget` (as tall as the widget when h is nil).
function SettingsMenu:target(widget, h)
    if not h or h <= widget:getSize().h then return widget end
    return CenterContainer:new{ dimen = Geom:new{ w = widget:getSize().w, h = h }, widget }
end

function SettingsMenu:roundButton(sign, callback, enabled)
    local size = self:px(self.control_size or 46)
    local border = math.max(1, self.rule_h)
    local button = FrameContainer:new{
        bordersize = border,
        color = enabled and Theme.TEXT or Theme.BORDER,
        background = Theme.WHITE,
        radius = math.floor(size / 2),
        padding = 0,
        CenterContainer:new{
            dimen = Geom:new{ w = size - 2 * border, h = size - 2 * border },
            self:text(sign, Theme.SANS, 26, { color = enabled and Theme.TEXT or Theme.SECONDARY }),
        },
    }
    button = self:target(button, self.target_h and self:px(self.target_h))
    if not enabled then return button end
    return Tappable:new{ callback = callback, button }
end

--- "−  22  +": on_change(delta) gets -1 or +1.
function SettingsMenu:stepperControl(value, on_change, enabled)
    local label = self:text(value, Theme.SANS, VALUE_SIZE + 2, { color = enabled and Theme.TEXT or Theme.SECONDARY })
    return HorizontalGroup:new{
        align = "center",
        self:roundButton("−", function() on_change(-1) end, enabled),
        CenterContainer:new{ dimen = Geom:new{ w = math.max(self:px(64), label:getSize().w + self:px(16)),
            h = self:px(46) }, label },
        self:roundButton("+", function() on_change(1) end, enabled),
    }
end

--- "−  ▮▮▮▮▯▯▯▯  +": a row of steps, the first `level` filled; tap a step to jump to it.
function SettingsMenu:levelControl(level, steps, on_set, enabled)
    local seg_w, seg_h, gap = self:px(15), self:px(24), self:px(5)
    local button_w = self:px(self.control_size or 46)
    local side_gap = self:px(16)
    if self.level_width then
        -- Steps widen to fill the space between − and +.
        local room = self:px(self.level_width) - 2 * (button_w + side_gap)
        -- each step takes seg_w + gap (its tap area) plus the gap before the next
        seg_w = math.max(seg_w, math.floor((room - (steps - 1) * gap) / steps) - gap)
    end
    local target_h = self:px(self.target_h or self.control_size or 46)
    local border = math.max(1, self.rule_h)
    local ink = enabled and Theme.TEXT or Theme.SECONDARY
    local bar = HorizontalGroup:new{ align = "center" }
    for i = 1, steps do
        if i > 1 then table.insert(bar, HorizontalSpan:new{ width = gap }) end
        -- Sized by its content, so it reports its real height and centers next to − and +.
        local seg = FrameContainer:new{
            bordersize = border,
            color = i <= level and ink or Theme.BORDER,
            background = i <= level and ink or Theme.WHITE,
            radius = self:px(3),
            padding = 0,
            CenterContainer:new{
                dimen = Geom:new{ w = seg_w - 2 * border, h = seg_h - 2 * border },
                VerticalSpan:new{ width = 0 },
            },
        }
        -- A taller invisible target than the step itself.
        local target = CenterContainer:new{ dimen = Geom:new{ w = seg_w + gap, h = target_h }, seg }
        table.insert(bar, enabled and Tappable:new{ callback = function() on_set(i) end, target } or target)
    end
    return HorizontalGroup:new{
        align = "center",
        self:roundButton("−", function() on_set(level - 1) end, enabled and level > 0),
        HorizontalSpan:new{ width = side_gap },
        bar,
        HorizontalSpan:new{ width = side_gap },
        self:roundButton("+", function() on_set(level + 1) end, enabled and level < steps),
    }
end

--- A few options side by side; the selected one is filled black, like the tabs.
function SettingsMenu:choiceControl(options, selected, on_select, enabled)
    local group = HorizontalGroup:new{ align = "center" }
    local height = self:px(self.control_size or 44)
    local border = math.max(1, self.rule_h)
    for i, o in ipairs(options) do
        if i > 1 then table.insert(group, HorizontalSpan:new{ width = self:px(8) }) end
        local on = i == selected
        local text = self:text(o.text, on and Theme.SANS_BOLD or Theme.SANS, 18, {
            color = on and Theme.WHITE or (enabled and Theme.TEXT or Theme.SECONDARY),
        })
        local pad_v = math.floor((height - 2 * border - text:getSize().h) / 2)
        -- At least as wide as a short word, so "3 4 5" are capsules like "Tight Normal Loose".
        local pad_h = math.max(self:px(18), math.floor((self:px(76) - 2 * border - text:getSize().w) / 2))
        local chip = FrameContainer:new{
            bordersize = border,
            color = on and Theme.TEXT or Theme.BORDER,
            background = on and Theme.TEXT or Theme.WHITE,
            radius = math.floor(height / 2),
            padding = 0,
            padding_left = pad_h,
            padding_right = pad_h,
            padding_top = pad_v,
            padding_bottom = height - 2 * border - text:getSize().h - pad_v,
            text,
        }
        chip = self:target(chip, self.target_h and self:px(self.target_h))
        table.insert(group, (enabled and not on) and Tappable:new{ callback = function() on_select(i) end, chip } or chip)
    end
    return group
end

--- "All settings" as a grid of topic tiles under the short page, so every setting is one tap
-- from the first screen. Each tile opens its topic like a submenu row would.
function SettingsMenu:topicTiles(topics)
    local cols, gap = 2, self:px(14)
    local tw = math.floor((self.content_w - gap) / cols)
    local th = self:px(70)
    local border = self.rule_h
    local grid = VerticalGroup:new{ align = "left" }
    table.insert(grid, self:row(self:px(36), self:text(_("All settings"), Theme.SANS, 16, { color = Theme.SECONDARY })))
    table.insert(grid, VerticalSpan:new{ width = self:px(4) })
    local row
    for i, topic in ipairs(topics) do
        if (i - 1) % cols == 0 then
            if row then table.insert(grid, VerticalSpan:new{ width = gap }) end
            row = HorizontalGroup:new{ align = "top" }
            table.insert(grid, row)
        else
            table.insert(row, HorizontalSpan:new{ width = gap })
        end
        local inner = Geom:new{ w = tw - 2 * border, h = th - 2 * border }
        local label = self:text(topic.text, Theme.SANS, LABEL_SIZE, { max_width = inner.w - self:px(70) })
        local content = OverlapGroup:new{
            dimen = inner:copy(),
            allow_mirroring = false,
            LeftContainer:new{ dimen = inner:copy(),
                HorizontalGroup:new{ HorizontalSpan:new{ width = self:px(ROW_PAD) }, label } },
            RightContainer:new{ dimen = inner:copy(),
                HorizontalGroup:new{ self:chevron("chevron_right", true), HorizontalSpan:new{ width = self:px(16) } } },
        }
        table.insert(row, Tappable:new{
            callback = function() self:onMenuSelect(topic) end,
            FrameContainer:new{
                bordersize = border,
                color = Theme.BORDER,
                background = Theme.WHITE,
                radius = self:px(BOX_RADIUS),
                padding = 0,
                content,
            },
        })
    end
    return grid
end

function SettingsMenu:chevron(name, enabled)
    local widget = self:icon(name, self:px(26))
    if not enabled then
        widget.dim = true
    end
    return widget
end

--- Label at the left; value and switch / dot / chevron at the right.
-- Returns the widget, the width of the control area, and whether the label was cut short.
function SettingsMenu:rowContent(item, enabled, width, height)
    local pad = self:px(ROW_PAD)
    local inner_w = width - 2 * pad
    local label, value = splitValue(itemText(item))
    local checked
    if item.checked_func then
        checked = item.checked_func() and true or false
    elseif item.checked ~= nil then
        checked = item.checked and true or false
    end
    local submenu = hasSubmenu(item)

    local right = HorizontalGroup:new{ align = "center" }
    local control
    if item.control_func then
        control = item.control_func(self, enabled)
    elseif submenu or item.chevron then
        if checked ~= nil and not value and not item.radio then
            value = checked and _("On") or _("Off")
        end
        control = self:chevron("chevron_right", enabled)
    elseif item.radio and checked ~= nil then
        control = self:radio(checked, enabled)
    elseif checked ~= nil then
        control = self:switch(checked, enabled)
    end
    local value_max = math.floor(inner_w * 0.4)
    if value then
        table.insert(right, self:text(value, Theme.SANS, VALUE_SIZE,
            { color = Theme.SECONDARY, max_width = value_max }))
    end
    if control then
        if value then
            table.insert(right, HorizontalSpan:new{ width = self:px(14) })
        end
        table.insert(right, control)
    end
    local right_w = right:getSize().w
    local control_w = control and (control:getSize().w + 2 * pad) or 0

    local size = LABEL_SIZE
    local face
    local highlighted = self.highlight_id and item.menu_item_id == self.highlight_id
    if item.font_func then
        face = item.font_func(math.floor(self:fontSize(size)))
    end
    face = face or Font:getFace(highlighted and Theme.SANS_BOLD or Theme.SANS, self:fontSize(size))
    local label_widget = TextWidget:new{
        text = label,
        face = face,
        fgcolor = enabled and Theme.TEXT or Theme.SECONDARY,
        max_width = math.max(self:px(80), inner_w - right_w - (right_w > 0 and self:px(20) or 0)),
        padding = 0,
    }

    local dimen = Geom:new{ w = inner_w, h = height }
    local group = OverlapGroup:new{
        dimen = dimen:copy(),
        allow_mirroring = false,
        LeftContainer:new{ dimen = dimen:copy(), label_widget },
    }
    if right_w > 0 then
        table.insert(group, RightContainer:new{ dimen = dimen:copy(), right })
    end
    if highlighted then
        -- The item found by a settings search: a bar at its left edge.
        table.insert(group, LeftContainer:new{
            dimen = Geom:new{ w = self:px(8), h = height },
            LineWidget:new{ dimen = Geom:new{ w = self:px(5), h = math.floor(height * 0.5) },
                background = Theme.TEXT },
        })
        group[#group].overlap_offset = { -self:px(16), 0 }
    end
    return HorizontalGroup:new{
        HorizontalSpan:new{ width = pad },
        group,
        HorizontalSpan:new{ width = pad },
    }, control_w, label_widget:isTruncated()
end

--- A tab: pill-shaped, filled black when selected (like the shelf tags on the home screen).
function SettingsMenu:chip(label, selected, callback)
    local height = self:px(52)
    local border = self.rule_h
    local text = self:text(label, selected and Theme.SANS_BOLD or Theme.SANS, 19, {
        color = selected and Theme.WHITE or Theme.TEXT,
        max_width = self:px(240),
    })
    local pad_v = math.floor((height - 2 * border - text:getSize().h) / 2)
    return Tappable:new{
        callback = callback,
        FrameContainer:new{
            bordersize = border,
            color = selected and Theme.TEXT or Theme.BORDER,
            background = selected and Theme.TEXT or Theme.WHITE,
            radius = math.floor(height / 2),
            padding = 0,
            padding_left = self:px(24),
            padding_right = self:px(24),
            padding_top = pad_v,
            padding_bottom = height - 2 * border - text:getSize().h - pad_v,
            text,
        },
    }
end

function SettingsMenu:tabRow()
    local row = HorizontalGroup:new{ align = "center" }
    local gap = self:px(12)
    local used = 0
    for i, tab in ipairs(self.tab_item_table) do
        if not self:isPageTab(tab) then goto continue end
        local chip = self:chip(tabLabel(tab, i), i == self.cur_tab, function()
            self:switchMenuTab(i)
        end)
        local w = chip:getSize().w
        if i > 1 then
            if used + gap + w > self.content_w then break end
            table.insert(row, HorizontalSpan:new{ width = gap })
            used = used + gap
        end
        table.insert(row, chip)
        used = used + w
        ::continue::
    end
    return row
end

--- "‹ Home" at the top level, "‹ Back" in a submenu.
function SettingsMenu:backLink()
    local at_top = #self.title_stack == 0
    local label
    if not at_top then
        label = _("Back")
    elseif not self.simple and self.simple_tab then
        label = _("Settings")
    elseif self.sheet then
        label = _("Back to book")
    else
        label = _("Home")
    end
    return Tappable:new{
        callback = function()
            if at_top and not self.simple and self.simple_tab then
                self:setMode(true)
            elseif at_top and self.sheet then
                self:closeMenu()
            elseif at_top then
                self:goHome()
            else
                self:backToUpperMenu()
            end
        end,
        HorizontalGroup:new{
            align = "center",
            self:icon("chevron_left", self:px(26)),
            HorizontalSpan:new{ width = self:px(6) },
            self:text(label, Theme.SANS, 21),
            HorizontalSpan:new{ width = self:px(20) }, -- a bigger target
        },
    }
end

function SettingsMenu:header()
    local tab = self.tab_item_table[self.cur_tab]
    local tab_name = tabLabel(tab, self.cur_tab)
    local at_top = #self.title_stack == 0
    local title = at_top and tab_name or self.title_stack[#self.title_stack]
    local search_size = self:px(34)

    -- At the right of the top row: in a book, ways out of it; otherwise Wi-Fi and battery.
    local top_right
    if self.sheet then
        top_right = HorizontalGroup:new{ align = "center" }
        -- Icons only, like the icons in every other page's title row.
        local function add(kind, icon)
            if not self:hasShortcut(kind) then return end
            if #top_right > 0 then
                table.insert(top_right, HorizontalSpan:new{ width = self:px(30) })
            end
            table.insert(top_right, Tappable:new{
                callback = function() self:runShortcut(kind) end,
                self:icon(icon, self:px(34)),
            })
        end
        add("home", "home")
        add("browse", "library")
    else
        top_right = self:statusIcons()
    end

    local header = VerticalGroup:new{
        align = "left",
        self:vspan(self.sheet and 4 or 9),
        self:splitRow(self.sheet and 64 or 70, self:backLink(), top_right),
        self:vspan(self.sheet and 2 or 8),
        self:splitRow(self.sheet and 56 or 64,
            self:text(title, Theme.SERIF, self.sheet and 38 or 46, { max_width = self.content_w - self:px(80) }),
            Tappable:new{
                callback = function() self:onShowMenuSearch() end,
                self:icon("search", search_size),
            }),
        self:vspan(4),
    }
    local subtitle
    if at_top and self.simple then
        subtitle = nil
    elseif at_top then
        subtitle = _("Long-press any setting to learn what it does.")
    else
        local trail = { tab_name }
        for i = 1, #self.title_stack - 1 do
            table.insert(trail, self.title_stack[i])
        end
        subtitle = table.concat(trail, "  ›  ")
    end
    if subtitle then
        table.insert(header, self:row(self:px(32), self:text(subtitle, Theme.SANS, 19,
            { color = Theme.SECONDARY, max_width = self.content_w })))
    end
    if at_top and not self.simple then
        table.insert(header, self:vspan(self.sheet and 14 or 20))
        table.insert(header, self:tabRow())
    end
    table.insert(header, self:vspan(self.sheet and 18 or 24))
    return header
end

--- Splits the items into groups (at separators) and the groups into pages that fit `avail_h`.
-- A group that doesn't fit continues in a box of its own on the next page.
function SettingsMenu:paginate(items, avail_h)
    local row_h = self:rowHeight()
    local chrome = 2 * self.rule_h + 2 * self:px(BOX_PAD)
    local box_gap = self:px(BOX_GAP)
    local pages = {}
    local page, box, used
    local function newPage()
        page, box, used = { boxes = {} }, nil, 0
        table.insert(pages, page)
    end
    newPage()
    local break_after = false
    for __, item in ipairs(items) do
        local new_box = box == nil or break_after
        local cost = new_box and ((#page.boxes > 0 and box_gap or 0) + chrome + row_h) or (self.rule_h + row_h)
        if used + cost > avail_h and #page.boxes > 0 then
            newPage()
            new_box = true
            cost = chrome + row_h
        end
        if new_box then
            box = {}
            table.insert(page.boxes, box)
        end
        table.insert(box, item)
        used = used + cost
        break_after = item.separator and true or false
    end
    return pages
end

function SettingsMenu:box(items)
    local border = self.rule_h
    local row_w = self.content_w - 2 * border
    local pad = self:px(ROW_PAD)
    local rows = VerticalGroup:new{ align = "left" }
    for i, item in ipairs(items) do
        if i > 1 then
            table.insert(rows, HorizontalGroup:new{
                HorizontalSpan:new{ width = pad },
                LineWidget:new{ dimen = Geom:new{ w = row_w - 2 * pad, h = self.rule_h }, background = Theme.RULE },
            })
        end
        local row = SettingsRow:new{ menu = self, item = item, width = row_w, height = self:rowHeight() }
        table.insert(rows, row)
        if row:isEnabled() then
            table.insert(self.layout, { row })
        end
    end
    return FrameContainer:new{
        bordersize = border,
        color = Theme.BORDER,
        background = Theme.WHITE,
        radius = self:px(BOX_RADIUS),
        padding = 0,
        padding_top = self:px(BOX_PAD),
        padding_bottom = self:px(BOX_PAD),
        rows,
    }
end

function SettingsMenu:rowHeight()
    return self:px(self.sheet and SHEET_ROW_H or ROW_H)
end

function SettingsMenu:footerHeight()
    return self:px(self.sheet and SHEET_FOOTER_H or FOOTER_H)
end

--- "‹  2 / 3  ›" at the bottom when the list has more than one page. A sheet also says, right
-- above the book, that tapping the book goes back to it.
function SettingsMenu:footer()
    local height = self:footerHeight()
    if self.page_num <= 1 and not self.sheet then
        return VerticalSpan:new{ width = height }
    end
    local pager = self.page_num > 1 and self:pagerGroup()
    if not self.sheet then
        return self:row(height, pager, self.dimen.w, CenterContainer)
    end
    local hint = self:text(_("Tap the book below to close"), Theme.SANS, 17, { color = Theme.SECONDARY,
        max_width = self.content_w - (pager and pager:getSize().w + self:px(20) or 0) })
    return HorizontalGroup:new{
        HorizontalSpan:new{ width = self.margin },
        self:splitRow(SHEET_FOOTER_H, hint, pager or nil),
    }
end

function SettingsMenu:pagerGroup()
    local size = self:px(30)
    local function arrow(icon, delta, enabled)
        local widget = self:icon(icon, size)
        if not enabled then
            widget.dim = true
        end
        return Tappable:new{
            callback = function() self:onGotoPage(self.page + delta) end,
            FrameContainer:new{ bordersize = 0, padding = self:px(10), widget },
        }
    end
    return HorizontalGroup:new{
        align = "center",
        arrow("chevron_left", -1, self.page > 1),
        HorizontalSpan:new{ width = self:px(28) },
        self:text(T("%1 / %2", self.page, self.page_num), Theme.SANS, 19, { color = Theme.SECONDARY }),
        HorizontalSpan:new{ width = self:px(28) },
        arrow("chevron_right", 1, self.page < self.page_num),
    }
end

-- Items the home screen plugin adds to every tab. "Home" is already at the top left,
-- so only "Browse files" is kept, at the top of the Files tab.
function SettingsMenu:visibleItems()
    local items = {}
    local at_top = #self.title_stack == 0
    local files_tab = self.tab_item_table[self.cur_tab].icon == "appbar.filebrowser"
    for i, item in ipairs(self.item_table) do
        item.idx = i
        local shortcut = item.homescreen_shortcut
        if not shortcut or (shortcut == "browse" and at_top and files_tab and not self.sheet) then
            table.insert(items, item)
        end
    end
    return items
end

function SettingsMenu:updateItems(target_page, target_item_id)
    if #self.item_table == 0 then return end
    self:syncTitles()
    self.layout = {}

    local header = self:header()
    local footer_h = self:footerHeight()
    local max_h = self.sheet and math.floor(self.screen_size.h * SHEET_MAX) or self.screen_size.h
    -- The short page can end with topic tiles (see topicTiles).
    local tiles
    local tab = self.tab_item_table[self.cur_tab]
    if self.simple and #self.title_stack == 0 and tab.topic_tiles then
        tiles = self:topicTiles(tab.topic_tiles())
    end
    local avail_h = max_h - header:getSize().h - footer_h
        - (tiles and (tiles:getSize().h + self:px(BOX_GAP)) or 0)
    local items = self:visibleItems()
    local pages = self:paginate(items, avail_h)
    self.page_num = #pages
    self.perpage = 0
    for __, p in ipairs(pages) do
        local n = 0
        for ___, b in ipairs(p.boxes) do n = n + #b end
        self.perpage = math.max(self.perpage, n)
    end

    if target_item_id ~= nil then
        for p, page in ipairs(pages) do
            for __, b in ipairs(page.boxes) do
                for ___, item in ipairs(b) do
                    if item.menu_item_id == target_item_id then
                        target_page = p
                    end
                end
            end
        end
    end
    self.page = math.max(1, math.min(target_page or self.page or 1, self.page_num))

    local body = VerticalGroup:new{ align = "left", header }
    for i, b in ipairs(pages[self.page].boxes) do
        if i > 1 then
            table.insert(body, self:vspan(BOX_GAP))
        end
        table.insert(body, self:box(b))
    end
    if tiles and self.page == self.page_num then
        table.insert(body, self:vspan(BOX_GAP))
        table.insert(body, tiles)
    end
    local footer = self:footer()
    local old_dimen = self.dimen:copy()
    local page_h
    if self.sheet then
        -- Only as tall as its content; a heavy rule marks where the book starts.
        page_h = body:getSize().h + footer:getSize().h
    else
        page_h = self.screen_size.h
    end
    local filler = math.max(0, page_h - body:getSize().h - footer:getSize().h)
    local page = VerticalGroup:new{
        align = "left",
        FrameContainer:new{
            background = Theme.WHITE,
            bordersize = 0,
            padding = 0,
            width = self.screen_size.w, -- paint the right margin too
            VerticalGroup:new{
                align = "left",
                HorizontalGroup:new{
                    HorizontalSpan:new{ width = self.margin },
                    body,
                },
                VerticalSpan:new{ width = filler },
                footer,
            },
        },
    }
    if self.sheet then
        table.insert(page, LineWidget:new{
            dimen = Geom:new{ w = self.screen_size.w, h = math.max(2, self:px(Theme.FLOAT_BORDER_W)) },
            background = Theme.FLOAT_BORDER,
        })
    end
    self[1] = page
    -- Mutated in place: the gesture ranges refer to it.
    self.dimen.w = self.screen_size.w
    self.dimen.h = page:getSize().h

    local fresh = self.is_fresh
    self.is_fresh = false
    -- A sheet that got shorter uncovers the book: repaint what's under it too.
    local shrunk = self.dimen.h < old_dimen.h
    UIManager:setDirty((shrunk and not fresh) and "all" or self.show_parent, function()
        return fresh and "flashui" or "ui", old_dimen:combine(self.dimen)
    end)
end

-- Full screen: taps never land outside. A sheet closes on a tap on the book below it.
function SettingsMenu:onTapCloseAllMenus(arg, ges)
    if self.sheet then
        return TouchMenu.onTapCloseAllMenus(self, arg, ges)
    end
end

return SettingsMenu
