--[[--
Shelves screen (the Shelves tab): "All books", every shelf, and "+ New shelf"
as outlined cards in the bookcase style, each showing a few covers.
Tap a card to open it; long-press a shelf to rename or delete it.

@module homescreen_shelves
--]]

local BaseScreen = require("homescreen_base")
local Books = require("homescreen_books")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local OverlapGroup = require("ui/widget/overlapgroup")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local T = require("ffi/util").template
local _ = require("gettext")
local N_ = _.ngettext

local Theme = BaseScreen.Theme
local Tappable = BaseScreen.Tappable

-- Card metrics, in design units. Two cards per row, three covers per card.
local CARD = {
    cols = 2, col_gap = 14, row_gap = 16,
    pad_x = 14, pad_top = 20, pad_bottom = 16,
    covers = 3, cover_w = 118, cover_h = 176, cover_gap = 12,
    legend = 15, legend_pad = 6, radius = 12,
}

local ShelvesScreen = BaseScreen:extend{
    name = "homescreen_shelves",
}

--- Small text sitting on a card's outline.
function ShelvesScreen:outlineLabel(str, color, max_width)
    local pad = self:px(CARD.legend_pad)
    return FrameContainer:new{
        bordersize = 0,
        background = Theme.WHITE,
        padding = 0,
        padding_left = pad,
        padding_right = pad,
        self:text(str, Theme.SANS, CARD.legend, { color = color, max_width = max_width }),
    }
end

function ShelvesScreen:legendOffset()
    return math.floor(self:text("Ag", Theme.SANS, CARD.legend):getSize().h / 2)
end

function ShelvesScreen:cardHeight()
    return self:legendOffset() + 2 * self.rule_h + self:px(CARD.pad_top)
        + self:px(CARD.cover_h) + self:px(CARD.pad_bottom)
end

--- An outlined card: `title` (optional) on the outline at the left, `right_text` at the right.
function ShelvesScreen:card(width, title, right_text, content, callback, hold_callback)
    local border = self.rule_h
    local pad_x = self:px(CARD.pad_x)
    local legend_pad = self:px(CARD.legend_pad)
    local inner_w = width - 2 * (border + pad_x)

    local right
    if right_text then
        right = self:outlineLabel(right_text, Theme.SECONDARY)
    end
    local legend = title and self:outlineLabel(title, Theme.TEXT,
        inner_w - (right and right:getSize().w + legend_pad or 0))
    local legend_off = self:legendOffset()

    local frame = FrameContainer:new{
        bordersize = border,
        color = Theme.BORDER,
        background = Theme.WHITE,
        radius = self:px(CARD.radius),
        padding = 0,
        padding_left = pad_x,
        padding_right = pad_x,
        padding_top = self:px(CARD.pad_top),
        padding_bottom = self:px(CARD.pad_bottom),
        CenterContainer:new{
            dimen = Geom:new{ w = inner_w, h = self:px(CARD.cover_h) },
            content,
        },
    }
    frame.overlap_offset = { 0, legend_off }
    local group = OverlapGroup:new{
        dimen = Geom:new{ w = width, h = legend_off + frame:getSize().h },
        allow_mirroring = false,
        frame,
    }
    if legend then
        legend.overlap_offset = { border + pad_x - legend_pad, 0 }
        table.insert(group, legend)
    end
    if right then
        right.overlap_offset = { width - border - pad_x + legend_pad - right:getSize().w, 0 }
        table.insert(group, right)
    end
    return Tappable:new{ callback = callback, hold_callback = hold_callback, group }
end

--- Up to CARD.covers covers side by side, or a short message when there are none.
function ShelvesScreen:coverStrip(files, empty_message)
    local picked = Books.pickPreview(files, CARD.covers)
    if #picked == 0 then
        return self:text(empty_message, Theme.SANS, 18, { color = Theme.SECONDARY })
    end
    local w, h = self:px(CARD.cover_w), self:px(CARD.cover_h)
    local row = HorizontalGroup:new{ align = "bottom" }
    for i, file in ipairs(picked) do
        if i > 1 then
            table.insert(row, HorizontalSpan:new{ width = self:px(CARD.cover_gap) })
        end
        table.insert(row, self:cover(Books.getMeta(file), w, h))
    end
    return row
end

local function countText(n)
    return T(N_("1 book", "%1 books", n), n)
end

function ShelvesScreen:titleRow()
    local icon_size = self:px(34)
    return self:splitRow(64,
        self:text(_("Shelves"), Theme.SERIF, 46, { max_width = self.content_w - self:px(210) }),
        HorizontalGroup:new{
            align = "center",
            Tappable:new{ callback = function() self.controller:search() end, self:icon("search", icon_size) },
            HorizontalSpan:new{ width = self:px(30) },
            Tappable:new{ callback = function() self.controller:goHome() end, self:icon("home", icon_size) },
            HorizontalSpan:new{ width = self:px(30) },
            Tappable:new{ callback = function() self.controller:showMenu() end, self:icon("dots", icon_size) },
        })
end

function ShelvesScreen:build()
    local controller = self.controller
    local shelves = Books.getShelves()

    -- "All books" first, then each shelf, then "+ New shelf".
    local entries = { { all = true } }
    for __, shelf in ipairs(shelves) do
        table.insert(entries, { shelf = shelf })
    end
    table.insert(entries, { new = true })

    local body = VerticalGroup:new{
        align = "left",
        self:statusBar(),
        self:vspan(10),
        self:titleRow(),
        self:vspan(6),
        self:splitRow(30,
            self:text(T(N_("1 shelf", "%1 shelves", #shelves), #shelves), Theme.SANS, 21,
                { color = Theme.SECONDARY }),
            #shelves > 0 and self:text(_("Long-press a shelf to edit it"), Theme.SANS, 17,
                { color = Theme.SECONDARY }) or nil),
        self:vspan(22),
    }

    local card_h = self:cardHeight()
    local row_gap = self:px(CARD.row_gap)
    local avail_h = self.dimen.h - body:getSize().h - self:px(44)
    local rows = math.max(1, math.floor((avail_h + row_gap) / (card_h + row_gap)))
    local per_page = rows * CARD.cols
    self.page_count = math.max(1, math.ceil(#entries / per_page))
    self.page = math.max(1, math.min(self.page, self.page_count))

    local col_gap = self:px(CARD.col_gap)
    local card_w = math.floor((self.content_w - (CARD.cols - 1) * col_gap) / CARD.cols)
    local first = (self.page - 1) * per_page + 1
    local last = math.min(#entries, first + per_page - 1)
    local line
    for i = first, last do
        local entry = entries[i]
        local card
        if entry.all then
            local files = Books.getAllBooks(Books.getLibraryDir())
            card = self:card(card_w, _("All books"), countText(#files),
                self:coverStrip(files, _("No books yet")),
                function() controller:goHome() end)
        elseif entry.shelf then
            local name = entry.shelf.name
            local files = Books.getShelfBooks(name)
            card = self:card(card_w, entry.shelf.title, countText(#files),
                self:coverStrip(files, _("Empty shelf")),
                function() controller:showLibrary(name) end,
                function() controller:showShelfOptions(name) end)
        else
            card = self:card(card_w, nil, nil,
                self:text(_("+ New shelf"), Theme.SANS, 21),
                function() controller:promptNewShelf() end)
        end
        local col = (i - first) % CARD.cols
        if col == 0 then
            if line then
                table.insert(body, VerticalSpan:new{ width = row_gap })
            end
            line = HorizontalGroup:new{ align = "top" }
            table.insert(body, line)
        else
            table.insert(line, HorizontalSpan:new{ width = col_gap })
        end
        table.insert(line, card)
    end
    body:resetLayout() -- measured above before the cards were added

    local footer = VerticalGroup:new{
        align = "left",
        self:pager(),
    }
    self[1] = self:pageLayout(body, footer)
end

return ShelvesScreen
