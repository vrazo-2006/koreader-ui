--[[--
"All settings": KOReader's whole menu, regrouped into a short list of plain topics
(Screen & light, Library & files, Connections...). Each topic is one page of settings,
so nothing is more than a couple of taps deep.

The items themselves are KOReader's own (found by the ids its menu sorter gives
them), so they behave exactly as before. Anything not placed in a topic below ends
up under "Advanced", so nothing goes missing when KOReader or a plugin adds a setting.

@module homescreen_topics
--]]

local _ = require("gettext")

local Topics = {}

-- A topic is a list of groups (one box each). In a group, "id" is that item;
-- "+id" is the items inside that submenu, listed directly.
local TOPICS = {
    { title = _("Screen & light"), groups = {
        { "frontlight", "night_mode", "auto_frontlight" },
        { "+screen" },
    } },
    { id = "text", title = _("Text & layout"), groups = {   -- in a book
        { "change_font", "typography", "set_render_style", "style_tweaks", "document_settings" },
        { "switch_zoom_mode", "page_overlap", "speed_reading_module_perception_expander",
          "highlight_options", "panel_zoom_options", "djvu_render_mode", "status_bar" },
    } },
    { title = _("Contents & navigation"), groups = {   -- in a book
        { "table_of_contents", "bookmarks", "book_map", "page_browser", "go_to", "skim_to",
          "fulltext_search", "fulltext_search_findall_results", "bookmark_search" },
        { "go_to_previous_location", "go_to_next_location", "autoturn", "bookmark_browsing_mode",
          "hide_nonlinear_flows", "book_status", "book_info" },
    } },
    { title = _("Library & files"), groups = {
        { "homescreen", "filemanager_display_mode", "sort_by", "reverse_sorting", "sort_mixed",
          "show_filter", "start_with", "file_search", "file_search_results" },
        { "+filebrowser_settings" },
    } },
    { title = _("Reading"), groups = {
        { "+document" },
        { "statistics", "read_timer", "exporter", "book_shortcuts", "profiles", "move_to_archive" },
    } },
    { title = _("Taps & buttons"), groups = {
        { "+taps_and_gestures" },
        { "+navigation" },
    } },
    { title = _("Dictionary & lookup"), groups = {
        { "dictionary_lookup", "dictionary_lookup_history", "vocabbuilder",
          "wikipedia_lookup", "wikipedia_history", "translate_current_page" },
        { "+search_settings" },
    } },
    { title = _("Connections"), groups = {
        { "+network" },
        { "usbnet", "httpremote", "synchronize_time" },
        { "calibre", "find_book_in_calibre_catalog", "opds", "cloud_storage", "cloudstorage",
          "progress_sync", "wallabag", "news_downloader" },
    } },
    { title = _("Device & language"), groups = {
        { "language", "keep_alive", "battery_statistics", "mass_storage_actions" },
        { "+device" },
        { "text_editor", "qrclipboard", "terminal" },
    } },
    { title = _("About"), groups = {
        { "ota_update", "+help" },
        { "+exit_menu" },
    } },
}

-- Not settings, and the home screen already does these: left out.
local LEFT_OUT = {
    history = true, open_last_document = true, open_previous_document = true,
    favorites = true, collections = true, bookmark_browser = true,
    more_tools = true, -- broken up: its tools are placed one by one
}

-- Menus taken apart one level: their items are placed one by one (the rest go to Advanced).
local BROKEN_UP = { more_tools = true }

-- Menus KOReader calls just "Settings", renamed so they make sense on their own.
local RENAME = {
    navi_settings = _("Table of contents settings"),
    search_settings = _("Lookup settings"),
    filebrowser_settings = _("File browser settings"),
    night_mode = _("Dark mode"), -- the name used on the settings page and the home screen
}

-- Items that open a dialog rather than switch something: shown with a chevron so they look tappable.
local OPENS_DIALOG = { frontlight = true }

local function copy(item)
    local c = {}
    for k, v in pairs(item) do c[k] = v end
    if item.id and OPENS_DIALOG[item.id] then
        c.chevron = true
    end
    if item.id and RENAME[item.id] then
        c.text, c.text_func = RENAME[item.id], nil
    elseif type(c.text) == "string" then
        c.text = c.text:gsub("^NEW: ", "")
    end
    return c
end

--- Builds the topic list from a KOReader menu's tabs. `extra` adds our own items to a topic,
-- as a last group: { [topic id] = { item, ... } }.
function Topics.build(tab_item_table, extra)
    -- Every item by id: the top level of each tab, and the inside of menus that are broken up.
    local by_id, order = {}, {}
    local inner = {} -- items one level down, so a topic can pull one up (e.g. "Home screen")
    local function index(item)
        if item.id and not by_id[item.id] then
            by_id[item.id] = item
            table.insert(order, item.id)
        end
    end
    for __, tab in ipairs(tab_item_table or {}) do
        for ___, item in ipairs(tab) do
            if not item.homescreen_shortcut then
                index(item)
                for ____, child in ipairs(item.sub_item_table or {}) do
                    if child.id then inner[child.id] = inner[child.id] or child end
                end
                if item.id and BROKEN_UP[item.id] then
                    for ____, child in ipairs(item.sub_item_table or {}) do
                        index(child)
                    end
                end
            end
        end
    end

    local placed = {}
    local function groupItems(group)
        local items = {}
        for __, ref in ipairs(group) do
            local expand = ref:sub(1, 1) == "+"
            local id = expand and ref:sub(2) or ref
            local item = by_id[id] or (not expand and not placed[id] and inner[id])
            if item then
                placed[id] = true
                if expand and item.sub_item_table then
                    for ___, child in ipairs(item.sub_item_table) do
                        if not (child.id and placed[child.id]) then
                            local c = copy(child)
                            c.separator = nil
                            table.insert(items, c)
                        end
                    end
                else
                    local c = copy(item)
                    c.separator = nil
                    table.insert(items, c)
                end
            end
        end
        return items
    end
    local function page(groups)
        local items = {}
        for __, group in ipairs(groups) do
            local g = groupItems(group)
            if #g > 0 then
                g[#g].separator = true
                for ___, it in ipairs(g) do table.insert(items, it) end
            end
        end
        return items
    end

    local list = {}
    for __, topic in ipairs(TOPICS) do
        local items = page(topic.groups)
        local more = extra and topic.id and extra[topic.id]
        if more and #more > 0 then
            for ___, it in ipairs(more) do table.insert(items, it) end
            items[#items].separator = true
        end
        if #items > 0 then
            table.insert(list, { text = topic.title, sub_item_table = items })
        end
    end

    -- Everything else: plugin and patch management, developer options, settings that are new.
    local rest = {}
    for __, id in ipairs(order) do
        if not placed[id] and not LEFT_OUT[id] then
            table.insert(rest, id)
        end
    end
    local advanced = page({ rest })
    if #advanced > 0 then
        list[#list].separator = true
        table.insert(list, { text = _("Advanced"), sub_item_table = advanced })
    end
    return list
end

return Topics
