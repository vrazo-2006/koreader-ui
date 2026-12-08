--[[--
Status bar centered under the text.

With the status bar showing text only (no progress bar), its text is drawn midway between
the last line of text on the page and the bottom of the screen, on every page of every
book. Only its drawing position moves: the book's layout and the space KOReader keeps
for the status bar are unchanged, so nothing re-renders.

Applies to reflowable books (EPUB, FB2...) in page mode. Turned on and off with
"Center the status bar" in the plugin's settings (setting SETTING).

@module homescreen_statusbar
--]]

local ReaderFooter = require("apps/reader/modules/readerfooter")
local Screen = require("device").screen
local logger = require("logger")

local SETTING = "homescreen_centered_statusbar"
local GAP = 2 -- keep at least this many pixels between the text and the status bar box

local StatusBar = { SETTING = SETTING }

function StatusBar.enabled()
    return G_reader_settings:nilOrTrue(SETTING)
end

-- Bottom (screen y) of the last line of text on the screen, or nil.
local function lastLineBottom(ui)
    local doc = ui.document
    -- In two-page mode (landscape) the screen shows two pages: measure the right-hand one.
    local shown = doc.getVisiblePageCount and doc:getVisiblePageCount() or 1
    local next_page = doc:getCurrentPage() + shown
    if next_page > doc:getPageCount() then return nil end
    local next_xp = doc:getPageXPointer(next_page)
    local last = next_xp and doc:getPrevVisibleChar(next_xp)
    local before = last and doc:getPrevVisibleChar(last)
    local boxes = before and doc:getScreenBoxesFromPositions(before, last, true)
    local bottom
    for __, b in ipairs(boxes or {}) do
        bottom = math.max(bottom or 0, b.y + b.h)
    end
    return bottom
end

-- How far up to draw the status bar on this page (0 when it doesn't apply).
local function lift(footer)
    if not StatusBar.enabled() then return 0 end
    local ui = footer.ui
    if not (ui and ui.rolling and ui.document and ui.view) then return 0 end
    if ui.view.view_mode ~= "page" or not footer.settings.disable_progress_bar then return 0 end
    local screen_h = Screen:getHeight()
    local content_h = footer.footer_content and footer.footer_content:getSize().h or 0
    local text_h = footer.height or 0
    local pad = footer.bottom_padding or 0

    local ok, last = pcall(lastLineBottom, ui)
    if not ok then
        logger.warn("HomeScreen: status bar:", last)
        return 0
    end
    if not last then
        -- Last page, or nothing measurable: use the bottom of the text area.
        local m = ui.document:getPageMargins()
        last = screen_h - (m and m.bottom or 0)
    end
    local target = (last + screen_h) / 2              -- centre of the gap below the text
    local now = screen_h - pad - text_h / 2           -- centre of the status bar text now
    local up = math.floor(now - target + 0.5)
    -- Never over the text, and never pushed off the bottom of the screen.
    up = math.min(up, screen_h - content_h - last - GAP)
    up = math.max(up, -pad)
    return up
end

--- Moves where the status bar is drawn. Runs once; the setting is checked on every paint.
function StatusBar.install()
    if ReaderFooter._homescreen_statusbar_installed then return end
    ReaderFooter._homescreen_statusbar_installed = true
    local orig_paintTo = ReaderFooter.paintTo
    ReaderFooter.paintTo = function(self, bb, x, y)
        local up = lift(self)
        if orig_paintTo then
            return orig_paintTo(self, bb, x, y - up)
        end
        return self[1]:paintTo(bb, x, y - up)
    end
end

return StatusBar
