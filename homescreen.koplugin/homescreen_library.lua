--[[--
Library screen. "All" shows a bookcase: outlined groups for Recently read,
each shelf, and the books on no shelf, packed left to right. Each group is at
laid out in full: a group with more books than fit across wraps onto more
rows (Recently read keeps to one row, its most recent books). A selected
shelf shows its books as a grid. Either one pages with vertical swipes, and
the next row peeks out at the bottom of the screen to show there's more.

@module homescreen_library
--]]

local BaseScreen = require("homescreen_base")
local Books = require("homescreen_books")
local CenterContainer = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local RightContainer = require("ui/widget/container/rightcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local TextBoxWidget = require("ui/widget/textboxwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local UIManager = require("ui/uimanager")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local LineWidget = require("ui/widget/linewidget")
local T = require("ffi/util").template
local _ = require("gettext")

local Theme = BaseScreen.Theme
local TILE = BaseScreen.TILE
local Tappable = BaseScreen.Tappable

-- Design-unit heights of everything except a shelf's grid:
-- gap 9, top bar TOP_H, gap 6, "Edit shelf" 30, gap 18, tags 52, gap 22, rule 1, gap 24,
-- and PEEK_H left at the bottom for the next row to show in.
local TOP_H = 96
local PEEK_H = 130
local FIXED_H = 9 + TOP_H + 6 + 30 + 18 + 52 + 22 + 1 + 24 + PEEK_H
local ROW_GAP = 28

-- Bookcase metrics, in design units.
local CASE = {
    cover_h = 222,      -- uses the space of the author line, which bookcase tiles leave out
    pad_x = 10, pad_top = 9, pad_bottom = 8,  -- the label sits above the box, not on its top edge
    tile_gap = 18,      -- between books in a group that doesn't fill the row
    group_gap = 12,     -- between groups sharing a row
    row_gap = 7,
    line_gap = 14,      -- between rows of books inside one group
    legend = 16, legend_gap = 4, radius = 12, -- section label above each box, as on the settings page
    recent_limit = 10,
}

-- Bookcase tiles: compact tiles without the author line (title and status only).
local CASE_TILE = setmetatable({ hide_author = true, gap_cover = 8, status_h = 20 }, { __index = TILE.compact })

-- The bookcase shows exactly this many rows of books per page; covers are sized to fit.
local CASE_ROWS = 4
-- Space (design units) left below the bookcase at the bottom of the screen.
local BOTTOM_PAD = 4
-- Cover width / height of bookcase tiles.
local CASE_ASPECT = 192 / 286

--- Books per row on the home screen (setting "homescreen_books_per_row"): nil means as many as
-- fit with CASE_ROWS rows per page (5 across); 3 or 4 give bigger covers that fill the width.
local function booksPerRow()
    local n = tonumber(G_reader_settings:readSetting("homescreen_books_per_row"))
    if n == 3 or n == 4 then return n end
    return nil
end

--- Paints its children bottom to top (each at its overlap_offset), but offers gestures
-- top to bottom, so a layer drawn over another also takes the taps there.
local Layered = WidgetContainer:extend{}

function Layered:getSize()
    return self.dimen
end

function Layered:paintTo(bb, x, y)
    for __, widget in ipairs(self) do
        local offset = widget.overlap_offset
        widget:paintTo(bb, x + offset[1], y + offset[2])
    end
end

function Layered:propagateEvent(event)
    for i = #self, 1, -1 do
        if self[i]:handleEvent(event) then
            return true
        end
    end
    return false
end

--- A white rectangle that swallows taps, hiding whatever is under it.
local Cover = InputContainer:extend{}

function Cover:init()
    self.ges_events = {
        TapCover = { GestureRange:new{ ges = "tap", range = self.dimen } },
        HoldCover = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    self[1] = LineWidget:new{ dimen = Geom:new{ w = self.dimen.w, h = self.dimen.h }, background = Theme.WHITE }
end

function Cover:onTapCover() return true end
function Cover:onHoldCover() return true end

--- The top bar: a swipe down on it pulls down the settings menu.
local PullDown = InputContainer:extend{
    on_pull = nil,
}

function PullDown:init()
    local size = self[1]:getSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = size.w, h = size.h }
    self.ges_events = { PullDown = { GestureRange:new{ ges = "swipe", range = self.dimen } } }
end

function PullDown:onPullDown(arg, ges)
    if ges.direction == "south" then
        self.on_pull()
        return true
    end
end

--- The shelf tags row: scrolls sideways when swiped.
local ChipStrip = InputContainer:extend{
    on_swipe = nil, -- function(delta)
}

function ChipStrip:init()
    local size = self[1]:getSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = size.w, h = size.h }
    self.ges_events = { SwipeChips = { GestureRange:new{ ges = "swipe", range = self.dimen } } }
end

function ChipStrip:onSwipeChips(arg, ges)
    if ges.direction == "west" or ges.direction == "east" then
        if self.on_swipe then
            self.on_swipe(ges.direction == "west" and 1 or -1)
        end
        return true
    end
end

local LibraryScreen = BaseScreen:extend{
    name = "homescreen_library",
    shelf = nil, -- collection name, or nil for the whole library
    query = nil, -- search text: shows the matching books instead
}

--- Switches between the whole library (nil) and a shelf, back to page 1.
function LibraryScreen:setShelf(shelf)
    if shelf == self.shelf and self.page == 1 then
        return -- nothing to change; rebuilding is slow on e-readers
    end
    self.shelf = shelf
    self.query = nil
    self.page = 1
    self:refresh()
end

--- Shows the books whose title or author contains `query` (nil: back to the bookcase).
function LibraryScreen:setQuery(query)
    self.query = query
    self.shelf = nil
    self.page = 1
    self:refresh()
end

local function matches(file, needle)
    local meta = Books.getMeta(file)
    for __, field in ipairs({ meta.title, meta.authors, file:match("([^/]+)$") }) do
        if type(field) == "string" and field:lower():find(needle, 1, true) then return true end
    end
    return false
end

function LibraryScreen:chip(label, selected, callback, hold_callback)
    local height = self:px(52)
    local border = self.rule_h
    local text = self:text(label, selected and Theme.SANS_BOLD or Theme.SANS, 18, {
        color = selected and Theme.WHITE or Theme.TEXT,
        max_width = self:px(260),
    })
    local pad_v = math.floor((height - 2 * border - text:getSize().h) / 2)
    return Tappable:new{
        callback = callback,
        hold_callback = hold_callback,
        FrameContainer:new{
            bordersize = border,
            color = selected and Theme.TEXT or Theme.BORDER,
            background = selected and Theme.TEXT or Theme.WHITE,
            radius = math.floor(height / 2),
            padding = 0,
            padding_left = self:px(22),
            padding_right = self:px(22),
            padding_top = pad_v,
            padding_bottom = height - 2 * border - text:getSize().h - pad_v,
            text,
        },
    }
end

--- The tags ("All", one per shelf, "+ New shelf") with dark mode, search and shelves at the
-- right. Tags that don't fit run on under the icons; swipe the row sideways to see them.
function LibraryScreen:toolRow(shelves)
    local controller = self.controller
    local height = self:px(52)
    local gap = self:px(12)
    local icon_size = self:px(34)
    -- Moon turns dark mode on; sun turns it back off.
    local dark = G_reader_settings:isTrue("night_mode")
    local icons = HorizontalGroup:new{
        align = "center",
        HorizontalSpan:new{ width = self:px(24) },
        -- Search first, as in every page's title row.
        Tappable:new{ callback = function() controller:search() end, self:icon("search", icon_size) },
        HorizontalSpan:new{ width = self:px(30) },
        Tappable:new{ callback = function() controller:toggleDarkMode() end,
            self:icon(dark and "sun" or "moon", icon_size) },
        HorizontalSpan:new{ width = self:px(30) },
        Tappable:new{ callback = function() controller:showShelves() end, self:icon("library", icon_size) },
    }
    local view_w = self.content_w - icons:getSize().w

    local chips = { self:chip(_("All"), self.shelf == nil and self.query == nil, function() self:setShelf(nil) end) }
    for __, shelf in ipairs(shelves) do
        table.insert(chips, self:chip(shelf.title, self.shelf == shelf.name,
            function() self:setShelf(shelf.name) end,
            function() controller:showShelfOptions(shelf.name) end))
    end
    table.insert(chips, self:chip(_("+ New shelf"), false, function() controller:promptNewShelf() end))

    local strip = HorizontalGroup:new{ align = "center" }
    local xs, ws, x = {}, {}, 0
    for i, chip in ipairs(chips) do
        if i > 1 then
            table.insert(strip, HorizontalSpan:new{ width = gap })
            x = x + gap
        end
        xs[i], ws[i] = x, chip:getSize().w
        table.insert(strip, chip)
        x = x + ws[i]
    end
    local max_offset = math.max(0, x - view_w)
    local offset = math.max(0, math.min(self.chip_offset or 0, max_offset))
    self.chip_offset = offset

    local layers = Layered:new{ dimen = Geom:new{ w = self.content_w, h = height } }
    local function add(widget, wx, wy)
        widget.overlap_offset = { wx, wy }
        table.insert(layers, widget)
    end
    add(strip, -offset, 0)
    add(Cover:new{ dimen = Geom:new{ w = self.margin, h = height } }, -self.margin, 0)
    add(Cover:new{ dimen = Geom:new{ w = self.content_w - view_w + self.margin, h = height } }, view_w, 0)
    add(icons, view_w, math.floor((height - icons:getSize().h) / 2))

    local function scroll(delta)
        local new_offset = offset
        if delta > 0 then
            -- the first tag that isn't fully shown becomes the first one
            for i = 1, #xs do
                if xs[i] + ws[i] > offset + view_w then
                    new_offset = math.min(xs[i], max_offset)
                    break
                end
            end
        else
            new_offset = 0
            for i = #xs, 1, -1 do
                if xs[i] < offset and xs[i] >= offset - view_w then
                    new_offset = xs[i]
                end
            end
        end
        if new_offset ~= offset then
            self.chip_offset = new_offset
            self:rebuild()
            UIManager:setDirty(self, "ui")
        end
    end
    return ChipStrip:new{ on_swipe = max_offset > 0 and scroll or nil, layers }
end

--- Top bar: "koreader" and Wi-Fi and battery. Tap "koreader", or swipe down on the bar,
-- for the settings menu.
function LibraryScreen:titleRow()
    local controller = self.controller
    local dimen = Geom:new{ w = self.content_w, h = self:px(TOP_H) }
    local title = Tappable:new{
        callback = function() controller:showMenu() end,
        self:text("koreader", Theme.SERIF, 52),
    }
    return PullDown:new{
        on_pull = function() controller:showMenu() end,
        OverlapGroup:new{
            dimen = dimen:copy(),
            allow_mirroring = false,
            LeftContainer:new{ dimen = dimen:copy(), title },
            RightContainer:new{ dimen = dimen:copy(), self:statusIcons() },
        },
    }
end

--- Tile geometry for one shelf's grid: 5 across, or bigger tiles for 3 or 4 across.
function LibraryScreen:gridGeometry()
    local across = booksPerRow()
    local g = TILE.compact
    if not across then return g end
    local gap = 24 -- design units between tiles
    local w = (self.content_w / self.unit - (across - 1) * gap) / across
    return setmetatable({ cols = across, tile_w = w, cover_h = w * g.cover_h / g.tile_w }, { __index = g })
end

function LibraryScreen:grid(files, rows, empty_message, peek)
    local geometry = self:gridGeometry()
    local tile_h = BaseScreen.tileHeight(geometry)
    if #files == 0 then
        return self:row(self:px(tile_h), self:text(empty_message, Theme.SANS, 19,
            { color = Theme.SECONDARY, max_width = self.content_w }))
    end
    local per_page = rows * geometry.cols
    local first = (self.page - 1) * per_page + 1
    local grid = VerticalGroup:new{ align = "left" }
    for r = 0, rows - 1 + (peek and 1 or 0) do -- the extra row runs on under the bottom nav
        local row_files = {}
        for i = first + r * geometry.cols, math.min(#files, first + (r + 1) * geometry.cols - 1) do
            table.insert(row_files, files[i])
        end
        if #row_files == 0 then break end
        if r > 0 then
            table.insert(grid, VerticalSpan:new{ width = self:px(ROW_GAP) })
        end
        table.insert(grid, self:tileRow(row_files, geometry))
    end
    return grid
end

-- Bookcase -------------------------------------------------------------------

local RECENT_KEY, OTHER_KEY = "\0recent", "\0other"

--- Recently read first (always shown), then each shelf, then books on no shelf.
-- A book shown in Recently read is left out of its shelf (and "Other books"), so
-- each book appears once in the bookcase. Recently read keeps to one row: its most
-- recent books.
function LibraryScreen:caseGroups(shelves, all_files)
    local cap = self:caseMetrics().cap
    local recent = Books.getRecentBooks(math.min(CASE.recent_limit, cap))
    local in_recent = {}
    for __, file in ipairs(recent) do
        in_recent[file] = true
    end

    local shelved = {}
    local groups = { {
        key = RECENT_KEY,
        title = _("Recently read"),
        files = recent,
        empty_message = _("Books you start reading will show up here."),
    } }
    for __, shelf in ipairs(shelves) do
        local files = {}
        local shelf_books = Books.getShelfBooks(shelf.name)
        for ___, file in ipairs(shelf_books) do
            shelved[file] = true
            if not in_recent[file] then
                table.insert(files, file)
            end
        end
        table.insert(groups, {
            key = shelf.name,
            title = shelf.title,
            files = files,
            empty_message = #shelf_books > 0
                and _("Every book on this shelf is in Recently read.")
                or _("Empty shelf. Long-press a book to add it."),
        })
    end
    local others = {}
    for __, file in ipairs(all_files) do
        if not shelved[file] and not in_recent[file] then
            table.insert(others, file)
        end
    end
    if #others > 0 then
        table.insert(groups, {
            key = OTHER_KEY,
            title = #shelves > 0 and _("Other books") or _("All books"),
            files = others,
        })
    end
    return groups
end

--- Pixel metrics for the bookcase.
function LibraryScreen:caseMetrics()
    local g = CASE_TILE
    local m = {
        border = self.rule_h,
        pad_x = self:px(CASE.pad_x),
        pad_top = self:px(CASE.pad_top),
        pad_bottom = self:px(CASE.pad_bottom),
        tile_w = self:px(g.tile_w),
        tile_gap = self:px(CASE.tile_gap),
        group_gap = self:px(CASE.group_gap),
        row_gap = self:px(CASE.row_gap),
        legend_gap = self:px(CASE.legend_gap),
    }
    m.legend_h = self:text("Ag", Theme.SANS, CASE.legend):getSize().h
    m.legend_off = m.legend_h + m.legend_gap
    -- Covers sized so CASE_ROWS single-line groups exactly fill the view.
    local chrome = m.legend_off + 2 * m.border + m.pad_top + m.pad_bottom
    local cover_px = self:px(CASE.cover_h)
    if self.case_view_h then
        local per_row = math.floor((self.case_view_h - (CASE_ROWS - 1) * m.row_gap) / CASE_ROWS)
        cover_px = per_row - chrome - self:px(g.gap_cover) - self:px(g.status_h)
    end
    local across = booksPerRow()
    if across then
        -- Covers as wide as `across` books in a full-width shelf allow.
        local inner = self.content_w - 2 * (m.border + m.pad_x)
        cover_px = math.floor((inner - (across - 1) * m.tile_gap) / across / CASE_ASPECT)
    end
    m.cover_d = cover_px / self.unit
    m.geometry = setmetatable({ tile_w = m.cover_d * CASE_ASPECT }, { __index = CASE_TILE })
    m.tile_w = self:px(m.geometry.tile_w)
    m.tile_h = cover_px + self:px(g.gap_cover) + self:px(g.status_h)
    m.inner_full = self.content_w - 2 * (m.border + m.pad_x)
    m.cap = across or math.max(1, math.floor((m.inner_full + m.tile_gap) / (m.tile_w + m.tile_gap)))
    m.line_gap = self:px(CASE.line_gap)
    return m
end

--- Outline width for a group of `count` books: full width once it fills a row.
function LibraryScreen:groupWidth(m, count)
    if count >= m.cap then
        return self.content_w
    end
    local n = count == 0 and 2 or count -- an empty group holds a short message
    return n * m.tile_w + (n - 1) * m.tile_gap + 2 * (m.pad_x + m.border)
end

--- Height of a group holding `count` books, wrapped into rows of m.cap.
function LibraryScreen:groupHeight(m, count)
    local lines = math.max(1, math.ceil(count / m.cap))
    return m.legend_off + 2 * m.border + m.pad_top + lines * m.tile_h + (lines - 1) * m.line_gap + m.pad_bottom
end

--- A box's section label, in gray above its top left corner (like "All settings").
function LibraryScreen:caseLabel(m, str, color, max_width)
    return self:text(str, Theme.SANS, CASE.legend, { color = color, max_width = max_width })
end

function LibraryScreen:caseGroup(m, group, width)
    local files = group.files
    local inner_w = width - 2 * (m.border + m.pad_x)
    local height = self:groupHeight(m, #files)
    local inner_h = height - m.legend_off - 2 * m.border - m.pad_top - m.pad_bottom

    local content
    if #files == 0 then
        content = CenterContainer:new{
            dimen = Geom:new{ w = inner_w, h = inner_h },
            TextBoxWidget:new{
                text = group.empty_message,
                face = Font:getFace(Theme.SANS, self:fontSize(17)),
                fgcolor = Theme.SECONDARY,
                width = inner_w - 2 * m.pad_x,
                alignment = "center",
            },
        }
    else
        local gap = m.tile_gap
        if #files >= m.cap and m.cap > 1 then
            gap = math.floor((inner_w - m.cap * m.tile_w) / (m.cap - 1))
        end
        local lines = VerticalGroup:new{ align = "left" }
        for first = 1, #files, m.cap do
            if first > 1 then
                table.insert(lines, VerticalSpan:new{ width = m.line_gap })
            end
            local row = HorizontalGroup:new{ align = "top" }
            for i = first, math.min(#files, first + m.cap - 1) do
                if i > first then
                    table.insert(row, HorizontalSpan:new{ width = gap })
                end
                table.insert(row, self:bookTile(files[i], m.geometry, m.cover_d))
            end
            table.insert(lines, row)
        end
        content = LeftContainer:new{ dimen = Geom:new{ w = inner_w, h = inner_h }, lines }
    end

    local frame = FrameContainer:new{
        bordersize = m.border,
        color = Theme.BORDER,
        background = Theme.WHITE,
        radius = self:px(CASE.radius),
        padding = 0,
        padding_left = m.pad_x,
        padding_right = m.pad_x,
        padding_top = m.pad_top,
        padding_bottom = m.pad_bottom,
        content,
    }
    frame.overlap_offset = { 0, m.legend_off }
    -- The label starts above the first book.
    local legend = self:caseLabel(m, group.title, Theme.SECONDARY, width)
    legend.overlap_offset = { 0, 0 }
    return OverlapGroup:new{
        dimen = Geom:new{ w = width, h = height },
        allow_mirroring = false,
        frame,
        legend,
    }
end

--- Packs the groups into rows (left to right, in order) and splits them into pages that are
-- each at most `view_h` tall. A page is filled row by row; a shelf that runs past the bottom
-- is split there, and the rest of it continues in a box of its own on the next page.
-- Returns this page's part of the bookcase, and 0 (it starts at the top of the view).
function LibraryScreen:bookcase(groups, view_h)
    local m = self:caseMetrics()
    local rows, row, used = {}, nil, 0
    for __, group in ipairs(groups) do
        local w = self:groupWidth(m, #group.files)
        local h = self:groupHeight(m, #group.files)
        if not row or used + m.group_gap + w > self.content_w then
            row = { h = 0 }
            table.insert(rows, row)
            used = w
        else
            used = used + m.group_gap + w
        end
        table.insert(row, { group = group, width = w })
        row.h = math.max(row.h, h)
    end

    local pages, page, page_h = {}, nil, 0
    local function newPage()
        page, page_h = {}, 0
        table.insert(pages, page)
    end
    local function fits(h)
        return (#page == 0 and h or page_h + m.row_gap + h) <= view_h
    end
    local function place(r, h)
        page_h = #page == 0 and h or page_h + m.row_gap + h
        table.insert(page, r)
    end
    newPage()
    for __, r in ipairs(rows) do
        local group = #r == 1 and r[1].group
        if group and #group.files > m.cap then
            -- A shelf of several rows of books: as many of its rows as fit, the rest on the next page.
            local files, first = group.files, 1
            while first <= #files do
                local rest = #files - first + 1
                local lines = math.ceil(rest / m.cap)
                while lines > 0 and not fits(self:groupHeight(m, math.min(rest, lines * m.cap))) do
                    lines = lines - 1
                end
                if lines == 0 and #page > 0 then
                    newPage()
                else
                    local n = math.min(rest, math.max(1, lines) * m.cap)
                    local chunk = setmetatable({ files = { unpack(files, first, first + n - 1) } },
                        { __index = group })
                    place({ { group = chunk, width = self:groupWidth(m, n) } }, self:groupHeight(m, n))
                    first = first + n
                    if first <= #files then newPage() end
                end
            end
        else
            if not fits(r.h) and #page > 0 then newPage() end
            place(r, r.h)
        end
    end
    self.page_count = #pages
    self.page = math.max(1, math.min(self.page, self.page_count))

    local case = VerticalGroup:new{ align = "left" }
    for i, r in ipairs(pages[self.page]) do
        if i > 1 then
            table.insert(case, VerticalSpan:new{ width = m.row_gap })
        end
        local line = HorizontalGroup:new{ align = "top" }
        for k, item in ipairs(r) do
            if k > 1 then
                table.insert(line, HorizontalSpan:new{ width = m.group_gap })
            end
            table.insert(line, self:caseGroup(m, item.group, item.width))
        end
        table.insert(case, line)
    end
    return case, 0
end

--- Up and down arrows for the bookcase pages, stacked, greyed out at either end.
function LibraryScreen:pageArrows()
    -- As big as the title-row icons, each in a taller tap area.
    local size = self:px(38)
    local function arrow(name, delta, enabled)
        local icon = FrameContainer:new{ bordersize = 0, padding = 0, padding_top = self:px(10),
            padding_bottom = self:px(10), self:icon(enabled and name or (name .. "_off"), size) }
        if not enabled then return icon end
        return Tappable:new{ callback = function() self:changePage(delta) end, icon }
    end
    return VerticalGroup:new{
        align = "center",
        arrow("arrow_up", -1, self.page > 1),
        arrow("arrow_down", 1, self.page < self.page_count),
    }
end

function LibraryScreen:build()
    local controller = self.controller
    if self.shelf and not Books.shelfExists(self.shelf) then
        self.shelf = nil -- deleted or renamed elsewhere
    end
    local shelves = Books.getShelves()

    local files, link, empty_message
    if self.query then
        local needle = self.query:lower()
        files = {}
        for __, file in ipairs(Books.getAllBooks(Books.getLibraryDir())) do
            if matches(file, needle) then table.insert(files, file) end
        end
        link = self:link(T(_("Results for \u{201C}%1\u{201D} \u{00B7} Clear"), self.query), 17,
            function() self:setQuery(nil) end)
        empty_message = T(_("No books match \u{201C}%1\u{201D}."), self.query)
    elseif self.shelf then
        local shelf = self.shelf
        files = Books.getShelfBooks(shelf)
        link = self:link(_("Edit shelf"), 17, function() controller:showShelfOptions(shelf) end)
        empty_message = _("This shelf is empty. Long-press any book to add it.")
    else
        local library_dir = Books.getLibraryDir()
        files = Books.getAllBooks(library_dir)
        empty_message = library_dir and T(_("No books found in %1"), library_dir)
            or _("No library folder found")
    end

    local body = VerticalGroup:new{
        align = "left",
        -- "koreader" ends up as far from the top of the screen as from the tags below it
        self:vspan(9),
        self:titleRow(),
    }
    if link then -- a shelf is picked ("Edit shelf"), or a search ("Clear")
        table.insert(body, self:vspan(6))
        table.insert(body, self:splitRow(30, link))
    end
    table.insert(body, self:vspan(link and 18 or 9))
    table.insert(body, self:toolRow(shelves))

    if self.shelf or self.query then
        local grid_g = self:gridGeometry()
        local tile_h = BaseScreen.tileHeight(grid_g)
        local rows = math.max(1, math.floor((self.design_h - FIXED_H + ROW_GAP) / (tile_h + ROW_GAP)))
        local per_page = rows * grid_g.cols
        self.page_count = math.max(1, math.ceil(#files / per_page))
        self.page = math.max(1, math.min(self.page, self.page_count))
        table.insert(body, self:vspan(22))
        table.insert(body, self:rule())
        table.insert(body, self:vspan(24))
        table.insert(body, self:grid(files, rows, empty_message, true))
    elseif #files == 0 and #Books.getRecentBooks(1) == 0 and #shelves == 0 then
        self.page_count, self.page = 1, 1
        table.insert(body, self:vspan(22))
        table.insert(body, self:row(self:px(100), self:text(empty_message, Theme.SANS, 19,
            { color = Theme.SECONDARY, max_width = self.content_w })))
    else
        table.insert(body, self:vspan(16))
        -- The bookcase scrolls under the header: drawn first, hidden above the header's bottom.
        local header_h = body:getSize().h
        local strip_h = self:px(BOTTOM_PAD)
        self.case_view_h = self.dimen.h - header_h - strip_h
        local case, above = self:bookcase(self:caseGroups(shelves, files), self.case_view_h)
        local layers = Layered:new{ dimen = Geom:new{ w = self.dimen.w, h = self.dimen.h } }
        case.overlap_offset = { self.margin, header_h - above }
        local cover = Cover:new{ dimen = Geom:new{ w = self.dimen.w, h = header_h } }
        cover.overlap_offset = { 0, 0 }
        body.overlap_offset = { self.margin, 0 }
        table.insert(layers, case)
        table.insert(layers, cover)
        local strip_y = header_h + self.case_view_h
        local strip = Cover:new{ dimen = Geom:new{ w = self.dimen.w, h = self.dimen.h - strip_y } }
        strip.overlap_offset = { 0, strip_y }
        table.insert(layers, strip)
        if self.page_count > 1 then
            local arrows = self:pageArrows()
            local size = arrows:getSize()
            -- In the right margin, level with the bottom of the last box on the page.
            local case_bottom = math.min(strip_y, header_h - above + case:getSize().h)
            arrows.overlap_offset = { self.margin + self.content_w + math.floor((self.margin - size.w) / 2),
                case_bottom - size.h }
            table.insert(layers, arrows)
        end
        table.insert(layers, body)
        self[1] = FrameContainer:new{ background = Theme.WHITE, bordersize = 0, padding = 0, layers }
        return
    end
    body:resetLayout() -- its size was measured before the last rows were added
    self[1] = self:pageLayout(body, VerticalSpan:new{ width = 0 })
end

--- Pages only with vertical swipes.
function LibraryScreen:onSwipe(arg, ges)
    if ges.direction == "north" then
        return self:changePage(1)
    elseif ges.direction == "south" then
        return self:changePage(-1)
    end
end

return LibraryScreen
