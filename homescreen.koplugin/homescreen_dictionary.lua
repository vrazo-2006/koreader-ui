--[[--
The popup that appears when you select a word (KOReader's dictionary and Wikipedia lookup),
in the same style as the rest of this plugin:

  * one way to close it: the × at the top right (KOReader also adds a "Close" button)
  * the dictionary's name small and gray, like the secondary text on the settings page
  * the word itself in the serif used for the home screen and settings titles
  * a light gray rule under the title instead of a black one

Everything else, including the buttons and what they do, stays KOReader's own. Applies while
the reading controls are on (homescreen_reader).

@module homescreen_dictionary
--]]

local Blitbuffer = require("ffi/blitbuffer")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local Font = require("ui/font")
local TitleBar = require("ui/widget/titlebar")

local SECONDARY = Blitbuffer.gray(0.6)
local RULE = Blitbuffer.gray(0.3)
local TITLE_SIZE = 18
local WORD_FONT = "NotoSerif-Regular.ttf" -- drawn bold, like KOReader's own word heading

local Dictionary = {}

--- `enabled` is checked each time a popup opens.
function Dictionary.install(enabled)
    if DictQuickLookup._homescreen_installed then return end
    DictQuickLookup._homescreen_installed = true

    -- No "Close" button: the × at the top right already closes it (long-press either one
    -- closes every open lookup, so nothing is lost).
    local orig_layout = DictQuickLookup.buildButtonLayout
    DictQuickLookup.buildButtonLayout = function(self, ...)
        local rows = orig_layout(self, ...)
        if not enabled() then return rows end
        local kept = {}
        for __, row in ipairs(rows) do
            local buttons = {}
            for ___, button in ipairs(row) do
                if button.id ~= "close" then
                    table.insert(buttons, button)
                end
            end
            if #buttons > 0 then
                table.insert(kept, buttons)
            end
        end
        return #kept > 0 and kept or rows
    end

    -- The title bar and the word are built inside init(): swap in our fonts and colors just
    -- for the time it runs.
    local orig_init = DictQuickLookup.init
    DictQuickLookup.init = function(self, ...)
        if not enabled() then return orig_init(self, ...) end
        local own_new = rawget(TitleBar, "new")
        local inherited_new = TitleBar.new
        local orig_getFace = Font.getFace
        TitleBar.new = function(class, o)
            o = o or {}
            o.title_face = o.title_face or orig_getFace(Font, "cfont", TITLE_SIZE)
            o.bottom_line_color = o.bottom_line_color or RULE
            return inherited_new(class, o)
        end
        Font.getFace = function(font, name, size)
            if name == "tfont" then
                return orig_getFace(font, WORD_FONT, size)
            end
            return orig_getFace(font, name, size)
        end
        local ok, err = pcall(orig_init, self, ...)
        rawset(TitleBar, "new", own_new)
        Font.getFace = orig_getFace
        if not ok then error(err, 0) end
        if self.dict_title and self.dict_title.title_widget then
            self.dict_title.title_widget.fgcolor = SECONDARY
        end
    end
end

return Dictionary
