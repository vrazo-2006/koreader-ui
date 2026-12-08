--[[--
Home screen: status bar, search, a preview of the whole library followed
by one row per shelf, and the bottom navigation bar.

@module homescreen_widget
--]]

local BaseScreen = require("homescreen_base")
local Books = require("homescreen_books")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local T = require("ffi/util").template
local _ = require("gettext")

local Theme = BaseScreen.Theme
local TILE = BaseScreen.TILE
local Tappable = BaseScreen.Tappable

-- Design-unit heights of the fixed parts.
local HEADER_H = 70 + 7 + 63 + 19 -- status bar, gap, search row, gap (rule excluded)
local NAV_H = 280
local PAGER_H = 44

local HomeScreen = BaseScreen:extend{
    name = "homescreen",
}

function HomeScreen:searchRow()
    local dots_size = self:px(34)
    local box_w = self.content_w - self:px(70)
    local box_h = self:px(63)
    local border = self.rule_h
    local pad_left = self:px(20)
    local inner_w = box_w - 2 * border - pad_left
    local inner_h = box_h - 2 * border
    local icon_size = self:px(28)

    local field = FrameContainer:new{
        bordersize = border,
        color = Theme.BORDER,
        background = Theme.FIELD,
        radius = self:px(4),
        padding = 0,
        padding_left = pad_left,
        LeftContainer:new{
            dimen = Geom:new{ w = inner_w, h = inner_h },
            HorizontalGroup:new{
                align = "center",
                self:icon("search", icon_size),
                HorizontalSpan:new{ width = self:px(16) },
                self:text(_("Search your library"), Theme.SANS, 21, {
                    color = Theme.SECONDARY,
                    max_width = inner_w - icon_size - self:px(32),
                }),
            },
        },
    }

    return HorizontalGroup:new{
        align = "center",
        Tappable:new{ callback = function() self.controller:search() end, field },
        HorizontalSpan:new{ width = self.content_w - box_w - dots_size },
        Tappable:new{ callback = function() self.controller:showMenu() end, self:icon("dots", dots_size) },
    }
end

function HomeScreen:hero()
    return VerticalGroup:new{
        align = "left",
        self:vspan(20),
        self:row(self:px(64), self:text(_("Make room for a good book."), Theme.SERIF, 46,
            { max_width = self.content_w })),
        self:vspan(6),
        self:row(self:px(30), self:text(_("Your next chapter is right here."), Theme.SANS, 21,
            { color = Theme.SECONDARY, max_width = self.content_w })),
    }
end

--- Section header with a "View all" link.
function HomeScreen:sectionHeader(title, view_all, size)
    return self:splitRow(44,
        self:text(title, Theme.SANS_BOLD, size or 27, { max_width = self.content_w - self:px(160) }),
        self:link(_("View all"), 21, view_all))
end

function HomeScreen:emptyShelfRow(geometry, cover_h, message)
    local height = self:px(BaseScreen.tileHeight(geometry, cover_h))
    return self:row(height, self:text(message, Theme.SANS, 19,
        { color = Theme.SECONDARY, max_width = self.content_w }))
end

--- A section: header + one row of up to `geometry.cols` books.
function HomeScreen:section(title, files, geometry, cover_h, view_all, empty_message, header_size)
    local preview = Books.pickPreview(files, geometry.cols, self.current_book)
    local row
    if #preview == 0 then
        row = self:emptyShelfRow(geometry, cover_h, empty_message)
    else
        row = self:tileRow(preview, geometry, cover_h)
    end
    return VerticalGroup:new{
        align = "left",
        self:sectionHeader(title, view_all, header_size),
        self:vspan(geometry == TILE.large and 21 or 16),
        row,
    }
end

function HomeScreen:build()
    self.current_book = Books.getCurrentBook()
    local controller = self.controller
    local shelves = Books.getShelves()

    local body = VerticalGroup:new{
        align = "left",
        self:statusBar(),
        self:vspan(7),
        self:searchRow(),
        self:vspan(19),
        self:rule(),
    }

    -- The whole library always comes first; each shelf adds a section after it.
    local library_dir = Books.getLibraryDir()
    local sections = {{
        title = _("From your library"),
        files = Books.getAllBooks(library_dir),
        view_all = function() controller:showLibrary() end,
        empty_message = library_dir and T(_("No books found in %1"), library_dir)
            or _("No library folder found"),
    }}
    for __, shelf in ipairs(shelves) do
        table.insert(sections, {
            title = shelf.title,
            files = Books.getShelfBooks(shelf.name),
            view_all = function() controller:showLibrary(shelf.name) end,
            empty_message = _("This shelf is empty. Long-press any book to add it."),
        })
    end

    if #sections == 1 then
        -- The mock-up layout: hero text and one large row.
        self.page_count = 1
        self.page = 1
        local s = sections[1]
        table.insert(body, self:hero())
        table.insert(body, self:vspan(25))
        table.insert(body, self:section(s.title, s.files, TILE.large, nil, s.view_all, s.empty_message))
        table.insert(body, self:vspan(23))
        table.insert(body, self:rule())
        self[1] = self:pageLayout(body, self:bottomNav("home", self.current_book))
        return
    end

    -- Library plus shelves: compact rows, as many per page as fit.
    local geometry = TILE.compact
    local cover_h = geometry.cover_h
    local block_h = 22 + 44 + 16 + BaseScreen.tileHeight(geometry, cover_h) + 20 + 1
    local available = self.design_h - HEADER_H - 1 - NAV_H
    local per_page = math.max(1, math.floor(available / block_h))
    if per_page < #sections then
        per_page = math.max(1, math.floor((available - PAGER_H) / block_h))
    end
    self.page_count = math.ceil(#sections / per_page)
    self.page = math.max(1, math.min(self.page, self.page_count))

    local first = (self.page - 1) * per_page + 1
    for i = first, math.min(#sections, first + per_page - 1) do
        local s = sections[i]
        table.insert(body, self:vspan(22))
        table.insert(body, self:section(s.title, s.files, geometry, cover_h, s.view_all, s.empty_message, 24))
        table.insert(body, self:vspan(20))
        table.insert(body, self:rule())
    end

    local footer = VerticalGroup:new{
        align = "left",
        self:pager(),
        self:bottomNav("home", self.current_book),
    }
    self[1] = self:pageLayout(body, footer)
end

return HomeScreen
