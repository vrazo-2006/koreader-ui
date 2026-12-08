--[[--
Shared building blocks for the home and library screens: metrics, text,
covers, book tiles, status bar, bottom navigation and pager.

All dimensions are "design units" from a 971 px wide mock-up, scaled to the
actual screen width so the proportions hold on any device.

Screens extend BaseScreen, implement build(), and set self.page_count when
they paginate. `controller` (the plugin) handles navigation and dialogs.

@module homescreen_base
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Books = require("homescreen_books")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local datetime = require("datetime")
local T = require("ffi/util").template
local _ = require("gettext")
local Screen = Device.screen

local DESIGN_WIDTH = 971

local Theme = {
    SERIF = "NotoSerif-Regular.ttf",
    SANS = "NotoSans-Regular.ttf",
    SANS_BOLD = "NotoSans-Bold.ttf",
    -- Blitbuffer.gray(level): 0 is white, 1 is black.
    TEXT = Blitbuffer.COLOR_BLACK,
    SECONDARY = Blitbuffer.gray(0.6),
    MUTED = Blitbuffer.gray(0.2),
    TRACK = Blitbuffer.gray(0.3), -- unfilled part of the book-tile progress bar
    RULE = Blitbuffer.gray(0.2),
    BORDER = Blitbuffer.gray(0.45),
    FIELD = Blitbuffer.gray(0.06),
    PLACEHOLDER = Blitbuffer.gray(0.12),
    WHITE = Blitbuffer.COLOR_WHITE,
}

--- Tile geometries, in design units.
-- "large" is the mock-up's 4-across shelf; "compact" is 4 across too (a little smaller) and is used
-- for multiple shelves on the home screen and for the library grid.
local TILE = {
    large = {
        cols = 4, tile_w = 200, cover_h = 290,
        title = 19, author = 16, status = 15,
        gap_cover = 15, title_h = 26, gap_line = 6, author_h = 24, status_h = 24,
    },
    compact = {
        cols = 4, tile_w = 192, cover_h = 278,
        title = 17, author = 15, status = 14,
        gap_cover = 12, title_h = 24, gap_line = 4, author_h = 22, status_h = 22,
    },
}

--- A container that calls `callback` on tap and `hold_callback` on long-press.
local Tappable = InputContainer:extend{
    callback = nil,
    hold_callback = nil,
}

function Tappable:init()
    local size = self[1]:getSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = size.w, h = size.h }
    self.ges_events = {
        TapHomeItem = { GestureRange:new{ ges = "tap", range = self.dimen } },
        HoldHomeItem = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
end

function Tappable:onTapHomeItem()
    if self.callback then
        self.callback()
    end
    return true
end

function Tappable:onHoldHomeItem()
    if self.hold_callback then
        self.hold_callback()
        return true
    end
end

local BaseScreen = InputContainer:extend{
    covers_fullscreen = true, -- hint for UIManager:_repaint()
    controller = nil,
    icons_dir = nil,
    page = 1,
    page_count = 1,
}

BaseScreen.Theme = Theme
BaseScreen.TILE = TILE
BaseScreen.Tappable = Tappable

function BaseScreen:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events.Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    if Device:hasKeys() then
        self.key_events.NextPage = { { Device.input.group.PgFwd } }
        self.key_events.PrevPage = { { Device.input.group.PgBack } }
    end
    self:setupMetrics()
    self:rebuild()
end

--- build() plus starting background extraction for any covers it couldn't show yet.
function BaseScreen:rebuild()
    self:build()
    local controller = self.controller
    Books.extractPending(function()
        if controller and controller.refreshScreens then
            controller:refreshScreens()
        end
    end)
end

function BaseScreen:setupMetrics()
    self.unit = self.dimen.w / DESIGN_WIDTH
    -- Font:getFace() applies Screen:scaleBySize(); undo it so font sizes are design units too.
    self.font_unit = self.unit / (Screen:scaleBySize(1000) / 1000)
    self.margin = self:px(50)
    self.content_w = self.dimen.w - 2 * self.margin
    self.rule_h = math.max(1, math.floor(self.unit * 1.5))
    -- Screen height in design units, for layout budgets.
    self.design_h = self.dimen.h / self.unit
end

-- Design units to pixels.
function BaseScreen:px(n)
    return math.max(1, math.floor(n * self.unit + 0.5))
end

function BaseScreen:fontSize(n)
    return n * self.font_unit
end

function BaseScreen:text(str, font, size, opts)
    opts = opts or {}
    return TextWidget:new{
        text = str,
        face = Font:getFace(font, self:fontSize(size)),
        fgcolor = opts.color or Theme.TEXT,
        max_width = opts.max_width,
        padding = 0,
    }
end

--- A fixed-height row; content is centered vertically (and horizontally with CenterContainer).
function BaseScreen:row(height, widget, width, container)
    container = container or LeftContainer
    return container:new{
        dimen = Geom:new{ w = width or self.content_w, h = height },
        widget,
    }
end

function BaseScreen:rule(width)
    return LineWidget:new{
        dimen = Geom:new{ w = width or self.content_w, h = self.rule_h },
        background = Theme.RULE,
    }
end

function BaseScreen:vspan(n)
    return VerticalSpan:new{ width = self:px(n) }
end

function BaseScreen:icon(name, size)
    return IconWidget:new{
        file = self.icons_dir .. "/" .. name .. ".svg",
        width = size,
        height = size,
    }
end

--- Underlined text link.
function BaseScreen:link(label, size, callback)
    local text = self:text(label, Theme.SANS, size)
    return Tappable:new{
        callback = callback,
        VerticalGroup:new{
            align = "left",
            text,
            VerticalSpan:new{ width = self:px(3) },
            LineWidget:new{
                dimen = Geom:new{ w = text:getSize().w, h = self.rule_h },
                background = Theme.TEXT,
            },
        },
    }
end

--- Wraps the content column in the page margins and a white full-screen background,
-- adding filler so `footer` (full width) sits at the bottom.
function BaseScreen:pageLayout(body, footer)
    local filler = math.max(0, self.dimen.h - body:getSize().h - footer:getSize().h)
    return FrameContainer:new{
        background = Theme.WHITE,
        bordersize = 0,
        padding = 0,
        VerticalGroup:new{
            align = "left",
            HorizontalGroup:new{
                HorizontalSpan:new{ width = self.margin },
                body,
            },
            VerticalSpan:new{ width = filler },
            footer,
        },
    }
end

-- Status bar -----------------------------------------------------------------

function BaseScreen:clockText()
    return datetime.secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock"))
end

function BaseScreen:batteryIcon(capacity)
    local border = math.max(1, self:px(2))
    local pad = math.max(1, self:px(2))
    local inner_w = self:px(24) - 2 * (border + pad)
    local inner_h = self:px(13) - 2 * (border + pad)
    local fill_w = math.max(1, math.floor(inner_w * capacity / 100))
    local body = FrameContainer:new{
        bordersize = border,
        padding = pad,
        radius = border,
        color = Theme.TEXT,
        HorizontalGroup:new{
            LineWidget:new{ dimen = Geom:new{ w = fill_w, h = inner_h }, background = Theme.TEXT },
            HorizontalSpan:new{ width = inner_w - fill_w },
        },
    }
    return HorizontalGroup:new{
        align = "center",
        body,
        LineWidget:new{ dimen = Geom:new{ w = self:px(3), h = self:px(6) }, background = Theme.TEXT },
    }
end

--- Wi-Fi and battery, as a row. `quiet` makes the battery text small and gray.
function BaseScreen:statusIcons(quiet)
    local right = HorizontalGroup:new{ align = "center" }
    local NetworkMgr = require("ui/network/manager")
    local ok, wifi_on = pcall(NetworkMgr.isWifiOn, NetworkMgr)
    if ok and wifi_on then
        table.insert(right, self:icon("wifi", self:px(28)))
        table.insert(right, HorizontalSpan:new{ width = self:px(14) })
    end
    if Device:hasBattery() then
        local capacity = Device:getPowerDevice():getCapacity()
        table.insert(right, self:text(T("%1%", capacity), Theme.SANS, quiet and 16 or 17,
            { color = quiet and Theme.SECONDARY or Theme.TEXT }))
        table.insert(right, HorizontalSpan:new{ width = self:px(10) })
        table.insert(right, self:batteryIcon(capacity))
    end
    return right
end

function BaseScreen:statusBar()
    local dimen = Geom:new{ w = self.content_w, h = self:px(70) }
    local right = self:statusIcons()

    return OverlapGroup:new{
        dimen = dimen:copy(),
        allow_mirroring = false,
        LeftContainer:new{ dimen = dimen:copy(), self:text("koreader", Theme.SERIF, 27) },
        RightContainer:new{ dimen = dimen:copy(), right },
    }
end

--- A row with `left` and `right` widgets at either end of the content column.
function BaseScreen:splitRow(height, left, right)
    local dimen = Geom:new{ w = self.content_w, h = self:px(height) }
    local group = OverlapGroup:new{
        dimen = dimen:copy(),
        allow_mirroring = false,
        LeftContainer:new{ dimen = dimen:copy(), left },
    }
    if right then
        table.insert(group, RightContainer:new{ dimen = dimen:copy(), right })
    end
    return group
end

-- Book covers and tiles -------------------------------------------------------

--- A book cover scaled to fit (box_w x box_h), bottom-aligned and horizontally centered.
-- Falls back to a typographic placeholder when the book has no cover image.
function BaseScreen:cover(meta, box_w, box_h)
    local border = self.rule_h
    local cover_bb = meta.cover_bb
    if cover_bb then
        local bb_w, bb_h = cover_bb:getWidth(), cover_bb:getHeight()
        local scale = math.min((box_w - 2 * border) / bb_w, (box_h - 2 * border) / bb_h)
        local img_w = math.max(1, math.floor(bb_w * scale))
        local img_h = math.max(1, math.floor(bb_h * scale))
        local framed = FrameContainer:new{
            bordersize = border,
            color = Theme.BORDER,
            padding = 0,
            ImageWidget:new{
                image = cover_bb,
                image_disposable = false, -- owned by the homescreen_books cache
                width = img_w,
                height = img_h,
            },
        }
        local framed_h = img_h + 2 * border
        return VerticalGroup:new{
            align = "center",
            VerticalSpan:new{ width = box_h - framed_h },
            CenterContainer:new{ dimen = Geom:new{ w = box_w, h = framed_h }, framed },
        }
    end

    local pad = math.floor(box_w * 0.1)
    local inner_w = box_w - 2 * (border + pad)
    local inner_h = box_h - 2 * (border + pad)
    local title_size = box_w / 7 / self.unit
    local children = VerticalGroup:new{
        align = "left",
        TextBoxWidget:new{
            text = meta.title,
            face = Font:getFace(Theme.SERIF, self:fontSize(title_size)),
            width = inner_w,
            height = math.floor(inner_h * 0.75),
            height_overflow_show_ellipsis = true,
            bgcolor = Theme.PLACEHOLDER,
        },
    }
    if meta.authors then
        table.insert(children, VerticalSpan:new{ width = self:px(8) })
        table.insert(children, TextBoxWidget:new{
            text = meta.authors:upper(),
            face = Font:getFace(Theme.SANS, self:fontSize(title_size * 0.45)),
            width = inner_w,
            height = math.floor(inner_h * 0.2),
            height_overflow_show_ellipsis = true,
            bgcolor = Theme.PLACEHOLDER,
        })
    end
    return FrameContainer:new{
        bordersize = border,
        color = Theme.BORDER,
        background = Theme.PLACEHOLDER,
        padding = pad,
        LeftContainer:new{
            dimen = Geom:new{ w = inner_w, h = inner_h },
            children,
        },
    }
end

--- Text for a book that's unread or on hold, or nil when it gets a progress bar
-- (mid-read, or finished: a full bar at 100%).
local function statusText(progress)
    if progress.status == "abandoned" then
        return _("On hold")
    elseif progress.status == "new" then
        return _("Unread")
    end
    return nil
end

--- A thin bar filled to `percent` (0 to 1).
function BaseScreen:progressBar(width, percent)
    local h = self:px(4)
    local done = math.floor(width * math.max(0, math.min(1, percent or 0)))
    return HorizontalGroup:new{
        LineWidget:new{ dimen = Geom:new{ w = done, h = h }, background = Theme.SECONDARY },
        LineWidget:new{ dimen = Geom:new{ w = width - done, h = h }, background = Theme.TRACK },
    }
end

--- Height of a tile in design units.
function BaseScreen.tileHeight(geometry, cover_h)
    local g = geometry
    local author = g.hide_author and 0 or (g.author_h + g.gap_line)
    return (cover_h or g.cover_h) + g.gap_cover + author + g.status_h
end

--- Progress bar with the percentage at its right end, on one line `width` wide.
function BaseScreen:progressLine(width, percent, font_size)
    local label = self:text(T("%1%", math.floor(math.max(0, math.min(1, percent or 0)) * 100)),
        Theme.SANS, font_size, { color = Theme.SECONDARY })
    local gap = self:px(6)
    local bar_w = math.max(0, width - label:getSize().w - gap)
    return HorizontalGroup:new{
        align = "center",
        self:progressBar(bar_w, percent),
        HorizontalSpan:new{ width = gap },
        label,
    }
end

--- Cover with author and reading status. Tap opens, long-press shows book actions.
function BaseScreen:bookTile(file, geometry, cover_h)
    local g = geometry
    local tile_w = self:px(g.tile_w)
    local meta = Books.getMeta(file)
    local progress = Books.getProgress(file)
    local tile = VerticalGroup:new{
        align = "left",
        self:cover(meta, tile_w, self:px(cover_h or g.cover_h)),
        self:vspan(g.gap_cover),
    }
    if not g.hide_author then
        table.insert(tile, self:row(self:px(g.author_h), self:text(meta.authors or "", Theme.SANS, g.author,
            { color = Theme.SECONDARY, max_width = tile_w }), tile_w))
        table.insert(tile, self:vspan(g.gap_line))
    end
    local status = statusText(progress)
    table.insert(tile, self:row(self:px(g.status_h), status
        and self:text(status, Theme.SANS, g.status, { color = Theme.SECONDARY, max_width = tile_w })
        or self:progressLine(tile_w, progress.status == "complete" and 1 or progress.percent, g.status), tile_w))
    return Tappable:new{
        callback = function() self.controller:openBook(file) end,
        hold_callback = function() self.controller:showBookMenu(file) end,
        tile,
    }
end

--- One row of tiles spread across the content width (empty slots keep the spacing).
function BaseScreen:tileRow(files, geometry, cover_h)
    local tile_w = self:px(geometry.tile_w)
    local cols = geometry.cols
    local gap = math.floor((self.content_w - cols * tile_w) / (cols - 1))
    local row = HorizontalGroup:new{ align = "top" }
    for i, file in ipairs(files) do
        if i > 1 then
            table.insert(row, HorizontalSpan:new{ width = gap })
        end
        table.insert(row, self:bookTile(file, geometry, cover_h))
    end
    return row
end

-- Pager ------------------------------------------------------------------------

--- "‹  2 / 3  ›" (design height 44). Returns an empty spacer when there's one page.
function BaseScreen:pager()
    local height = self:px(44)
    if self.page_count <= 1 then
        return VerticalSpan:new{ width = height }
    end
    local arrow_size = self:px(30)
    local function arrow(icon, delta, enabled)
        local widget = IconWidget:new{ icon = icon, width = arrow_size, height = arrow_size }
        if not enabled then
            widget.dim = true
        end
        return Tappable:new{
            callback = function() self:changePage(delta) end,
            FrameContainer:new{ bordersize = 0, padding = self:px(8), widget },
        }
    end
    return self:row(height, HorizontalGroup:new{
        align = "center",
        arrow("chevron.left", -1, self.page > 1),
        HorizontalSpan:new{ width = self:px(28) },
        self:text(T("%1 / %2", self.page, self.page_count), Theme.SANS, 17, { color = Theme.SECONDARY }),
        HorizontalSpan:new{ width = self:px(28) },
        arrow("chevron.right", 1, self.page < self.page_count),
    }, self.dimen.w, CenterContainer) -- placed in the full-width footer
end

function BaseScreen:changePage(delta)
    local new_page = math.max(1, math.min(self.page_count, self.page + delta))
    if new_page ~= self.page then
        self.page = new_page
        self:rebuild()
        UIManager:setDirty(self, "partial")
    end
    return true
end

function BaseScreen:onSwipe(_, ges)
    local direction = ges.direction
    if direction == "west" or direction == "north" then
        return self:changePage(1)
    elseif direction == "east" or direction == "south" then
        return self:changePage(-1)
    end
end

function BaseScreen:onNextPage() return self:changePage(1) end
function BaseScreen:onPrevPage() return self:changePage(-1) end

-- Bottom navigation --------------------------------------------------------------

local function formatDuration(seconds)
    local hours = math.floor(seconds / 3600)
    local minutes = math.floor((seconds % 3600) / 60)
    if hours > 0 then
        return T(_("%1h %2m"), hours, minutes)
    elseif minutes > 0 then
        return T(_("%1m"), minutes)
    end
    return _("<1m")
end

function BaseScreen:navItem(icon_name, label, active, callback)
    local group = VerticalGroup:new{
        align = "center",
        self:icon(icon_name, self:px(34)),
        self:vspan(6),
        self:row(self:px(30),
            self:text(label, active and Theme.SANS_BOLD or Theme.SANS, 21,
                { color = active and Theme.TEXT or Theme.SECONDARY }),
            self:px(180), CenterContainer),
        self:vspan(4),
    }
    if active then
        table.insert(group, LineWidget:new{
            dimen = Geom:new{ w = self:px(56), h = self:px(4) },
            background = Theme.TEXT,
        })
    end
    return Tappable:new{ callback = callback, group }
end

--- Full-width bottom bar (design height 280): Home, Continue reading, Shelves.
-- `active` is "home" or "shelves".
function BaseScreen:bottomNav(active, current_book)
    local width = self.dimen.w
    local nav_h = self:px(280)
    local cover_w, cover_h = self:px(126), self:px(175)
    local cover_x = math.floor((width - cover_w) / 2)
    -- Divider crosses the lower part of the current book's cover (cover spans 0-175).
    local line_y = self:px(150)
    local gap = self:px(15)
    local controller = self.controller

    local nav = OverlapGroup:new{
        dimen = Geom:new{ w = width, h = nav_h },
        allow_mirroring = false,
    }
    local function place(widget, x, y)
        widget.overlap_offset = { x, y }
        table.insert(nav, widget)
    end

    -- Top rule, interrupted around the current book's cover.
    place(LineWidget:new{
        dimen = Geom:new{ w = cover_x - gap, h = self.rule_h },
        background = Theme.RULE,
    }, 0, line_y)
    local right_x = cover_x + cover_w + gap
    place(LineWidget:new{
        dimen = Geom:new{ w = width - right_x, h = self.rule_h },
        background = Theme.RULE,
    }, right_x, line_y)

    local item_cx = self:px(214)
    local home = self:navItem("home", _("Home"), active == "home", function() controller:goHome() end)
    -- Center icon + label (34 + 6 + 30) between the divider and the bottom of the screen;
    -- the active underline hangs below so both tabs line up.
    local item_block_h = self:px(34) + self:px(6) + self:px(30)
    local line_bottom = line_y + self.rule_h
    local item_y = line_bottom + math.floor((nav_h - line_bottom - item_block_h) / 2)
    place(home, item_cx - math.floor(home:getSize().w / 2), item_y)
    local shelves = self:navItem("library", _("Shelves"), active == "shelves", function() controller:showShelves() end)
    place(shelves, width - item_cx - math.floor(shelves:getSize().w / 2), item_y)

    -- Continue reading.
    local bar_h = self:px(4)
    local label_w = self:px(320)
    local cover, bar, subtitle, callback
    if current_book then
        local meta = Books.getMeta(current_book)
        local progress = Books.getProgress(current_book)
        local done_w = math.floor(cover_w * math.max(0, math.min(1, progress.percent)))
        cover = self:cover(meta, cover_w, cover_h)
        bar = HorizontalGroup:new{
            LineWidget:new{ dimen = Geom:new{ w = done_w, h = bar_h }, background = Theme.TEXT },
            LineWidget:new{ dimen = Geom:new{ w = cover_w - done_w, h = bar_h }, background = Theme.MUTED },
        }
        subtitle = T("%1%", math.floor(progress.percent * 100))
        local seconds_left = Books.getSecondsLeft(progress)
        if seconds_left then
            subtitle = T(_("%1 · %2 left"), subtitle, formatDuration(seconds_left))
        end
        callback = function() controller:openBook(current_book) end
    else
        cover = self:cover({ title = _("Pick a book") }, cover_w, cover_h)
        bar = VerticalSpan:new{ width = bar_h }
        subtitle = _("Nothing in progress")
        callback = function() controller:showLibrary() end
    end
    local center = Tappable:new{
        callback = callback,
        hold_callback = current_book and function() controller:showBookMenu(current_book) end,
        VerticalGroup:new{
            align = "center",
            cover,
            self:vspan(8),
            bar,
            self:vspan(12),
            self:row(self:px(34), self:text(_("Continue reading"), Theme.SANS, 21, { max_width = label_w }),
                label_w, CenterContainer),
            self:vspan(2),
            self:row(self:px(24), self:text(subtitle, Theme.SANS, 16,
                { color = Theme.SECONDARY, max_width = label_w }), label_w, CenterContainer),
        },
    }
    place(center, math.floor((width - center:getSize().w) / 2), 0)

    return nav
end

-- Lifecycle ----------------------------------------------------------------------

function BaseScreen:refresh()
    self:rebuild()
    UIManager:setDirty(self, "ui")
end

function BaseScreen:scheduleClock()
    -- Fire just after the next minute boundary.
    UIManager:scheduleIn(61 - os.time() % 60, self.clock_tick)
end

function BaseScreen:onShow()
    self.clock_tick = self.clock_tick or function()
        if self.clock_widget then
            self.clock_widget:setText(self:clockText())
            UIManager:setDirty(self, "ui")
        end
        self:scheduleClock()
    end
    self:scheduleClock()
    UIManager:setDirty(self, "full")
    return true
end

function BaseScreen:onCloseWidget()
    if self.clock_tick then
        UIManager:unschedule(self.clock_tick)
    end
end

function BaseScreen:onResume()
    self:refresh()
end

-- A book is being opened from anywhere (search results, history...): get out of the way.
function BaseScreen:onShowingReader()
    UIManager:close(self)
end

return BaseScreen
