--[[--
Home screen plugin: a home screen, a simpler settings page and reading controls.

Shows a full-screen home screen on top of the file manager every time the
file manager is created (at startup and after closing a book). The file
manager stays alive underneath. The home screen is a bookcase of shelves
(homescreen_library); the Shelves tab opens homescreen_shelves on top of it.
"Browse files" reveals the file manager itself.

Shelves are KOReader collections, so they can also be managed from the file
browser's "Collections" menu.

It also brings two changes to reading, each with its own switch: the reading controls
(homescreen_reader) and the status bar centered under the text (homescreen_statusbar).

Touchscreens only, except the centered status bar: on devices with buttons alone the
home screen and the settings page couldn't be used, so they stay off.

This module is the controller the screens call back into (`controller`).

@module koplugin.HomeScreen
--]]

-- KOReader v2025.04 is the oldest release this plugin works with: the shelves rely on
-- named collections (ReadCollection.coll_settings), which arrived in that release.
-- On anything older the plugin stays off and says so once, instead of failing halfway.
local MIN_VERSION, MIN_VERSION_NAME = 202504000000, "2025.04"
do
    local ok, version = pcall(function()
        return require("version"):getNormalizedCurrentVersion()
    end)
    -- An unknown version (a build without git-rev) is let through.
    if ok and version and version > 0 and version < MIN_VERSION then
        local InfoMessage = require("ui/widget/infomessage")
        local UIManager = require("ui/uimanager")
        local WidgetContainer = require("ui/widget/container/widgetcontainer")
        local T = require("ffi/util").template
        local _ = require("gettext")
        local warned = false
        return WidgetContainer:extend{
            name = "homescreen",
            is_doc_only = false,
            init = function()
                if warned then return end
                warned = true
                UIManager:nextTick(function()
                    UIManager:show(InfoMessage:new{
                        text = T(_("Home screen needs KOReader %1 or newer, so it is turned off. Update KOReader to use it."), MIN_VERSION_NAME),
                    })
                end)
            end,
        }
    end
end

local Books = require("homescreen_books")
local Dictionary = require("homescreen_dictionary")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LibraryScreen = require("homescreen_library")
local SettingsScreen = require("homescreen_settings")
local Quick = require("homescreen_quick")
local Reader = require("homescreen_reader")
local ShelvesScreen = require("homescreen_shelves")
local StatusBar = require("homescreen_statusbar")
local Style = require("homescreen_style")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local T = require("ffi/util").template
local util = require("util")
local _ = require("gettext")

-- Both check their switch every time, so they're installed once, when the plugin loads.
Reader.install()
Dictionary.install(Reader.enabled) -- the word-lookup popup follows the reading controls' switch
StatusBar.install()
Style.install(function()
    return Device:isTouchDevice() and G_reader_settings:nilOrTrue("homescreen_enabled")
end)

local HomeScreen = WidgetContainer:extend{
    name = "homescreen",
    is_doc_only = false,
}

--- Replaces ReaderUI's "Opening file '<full path>'." popup with "Opening <title>".
-- Wraps ReaderUI:showReaderCoroutine and swaps the text of the InfoMessage it shows.
local function patchOpeningMessage()
    local ReaderUI = require("apps/reader/readerui")
    if ReaderUI._homescreen_patched then return end
    ReaderUI._homescreen_patched = true
    local orig = ReaderUI.showReaderCoroutine
    ReaderUI.showReaderCoroutine = function(reader, file, ...)
        local ok, title = pcall(Books.getTitle, file)
        if not ok or not title or title == "" then
            return orig(reader, file, ...)
        end
        local orig_new = InfoMessage.new
        InfoMessage.new = function(class, o)
            InfoMessage.new = orig_new -- only the first popup, the "Opening" one
            if o and type(o.text) == "string" and o.text:find(file:match("([^/]+)$"), 1, true) then
                o.text = T(_("Opening %1"), title)
            end
            return orig_new(class, o)
        end
        local call_ok, err = pcall(orig, reader, file, ...)
        InfoMessage.new = orig_new
        if not call_ok then error(err, 0) end
    end
end

local isEnabled
local browse_after_book -- file whose folder to browse once the book has closed

--- In a book's menu: the file browser tab (two stacked boxes) goes to the file browser
-- at the book's folder, and a home tab right after it goes to the home screen.
local function patchReaderTabs(menu)
    local tabs = menu.tab_item_table or {}
    for i, tab in ipairs(tabs) do
        if tab.icon == "appbar.filebrowser" then
            tab.callback = function()
                menu:onTapCloseMenu()
                local file = menu.ui.document.file
                browse_after_book = file
                menu.ui:onClose()
                menu.ui:showFileManager(file)
            end
            table.insert(tabs, i + 1, {
                icon = "home",
                remember = false,
                callback = function()
                    menu:onTapCloseMenu()
                    menu.ui:onHome() -- the file manager it opens shows the home screen
                end,
            })
            return
        end
    end
end

--- Puts "Home screen" and "Browse files" at the top of every tab of KOReader's menu, in the
-- file browser and in a book, so both are always one swipe down away.
local function patchMenus()
    local function shortcuts(menu)
        local function close(touchmenu_instance)
            if touchmenu_instance and touchmenu_instance.closeMenu then
                touchmenu_instance:closeMenu()
            end
        end
        local function leaveBook(file)
            -- ReaderUI:onHome() closes the book and shows the file manager.
            browse_after_book = file
            menu.ui:onHome()
        end
        return {
            {
                text = _("Home screen"),
                homescreen_shortcut = "home",
                callback = function(touchmenu_instance)
                    close(touchmenu_instance)
                    if menu.ui.document then
                        menu.ui:onHome() -- the file manager it opens shows the home screen
                    elseif menu.ui.homescreen then
                        menu.ui.homescreen:goHome()
                    end
                end,
            },
            {
                text = _("Browse files"),
                homescreen_shortcut = "browse",
                separator = true,
                callback = function(touchmenu_instance)
                    close(touchmenu_instance)
                    if menu.ui.document then
                        leaveBook(menu.ui.document.file)
                    elseif menu.ui.homescreen then
                        menu.ui.homescreen:browseFiles()
                    end
                end,
            },
        }
    end
    for __, path in ipairs({ "apps/filemanager/filemanagermenu", "apps/reader/modules/readermenu" }) do
        local Menu = require(path)
        if not Menu._homescreen_patched then
            Menu._homescreen_patched = true
            local orig = Menu.setUpdateItemTable
            Menu.setUpdateItemTable = function(menu, ...)
                orig(menu, ...)
                for __, tab in ipairs(menu.tab_item_table or {}) do
                    local items = shortcuts(menu)
                    table.insert(tab, 1, items[2])
                    table.insert(tab, 1, items[1])
                end
                if menu.ui.document then
                    patchReaderTabs(menu)
                end
            end
        end
    end
end

--- Shows the home screen the moment the file manager is created (e.g. leaving a book),
-- before anything paints. Otherwise the button that closed the book forces a repaint
-- and the file browser flashes on screen before init()'s nextTick shows the home screen.
local function patchFileManagerShow()
    local FileManager = require("apps/filemanager/filemanager")
    if FileManager._homescreen_patched then return end
    FileManager._homescreen_patched = true
    local orig = FileManager.showFiles
    FileManager.showFiles = function(...)
        orig(...)
        local fm = FileManager.instance
        if fm and fm.homescreen and browse_after_book then
            -- "Browse files" from a book: stay in the file browser, at the book's folder.
            local file = browse_after_book
            browse_after_book = nil
            fm.homescreen.skip_start_home = true
            fm.homescreen:browseFiles(file)
        elseif fm and fm.homescreen and isEnabled() then
            fm.homescreen:goHome()
        end
    end
end

--- The file manager's menu opens as the home-screen-style settings page
-- (homescreen_settings) instead of KOReader's drop-down with icon tabs.
local function patchFileManagerMenu()
    local FileManagerMenu = require("apps/filemanager/filemanagermenu")
    if FileManagerMenu._homescreen_settings_patched then return end
    FileManagerMenu._homescreen_settings_patched = true
    local orig = FileManagerMenu.onShowMenu
    FileManagerMenu.onShowMenu = function(menu, tab_index, do_not_show)
        local homescreen = menu.ui and menu.ui.homescreen
        if not homescreen or not Device:isTouchDevice()
                or G_reader_settings:isTrue("homescreen_classic_menu") then
            return orig(menu, tab_index, do_not_show)
        end
        if menu.tab_item_table == nil then
            menu:setUpdateItemTable()
        end
        local menu_container = CenterContainer:new{
            ignore = "height",
            dimen = Device.screen:getSize(),
        }
        local main_menu = SettingsScreen:new{
            last_index = tab_index or G_reader_settings:readSetting("filemanagermenu_tab_index") or 1,
            tab_item_table = menu.tab_item_table,
            show_parent = menu_container,
            not_shown = do_not_show,
            controller = homescreen,
            icons_dir = homescreen.path .. "/icons",
            simple_tab = Quick.fileManager(homescreen),
        }
        main_menu.close_callback = function()
            menu:onCloseFileManagerMenu()
        end
        menu_container[1] = main_menu
        menu.menu_container = menu_container
        if not do_not_show then
            UIManager:show(menu_container)
        end
        return true
    end
end

--- In a book, the menu opens as a settings sheet in the same style. It drops down over
-- the top of the page only, so the book stays in view; tapping the book closes it.
local function patchReaderMenu(icons_dir)
    local ReaderMenu = require("apps/reader/modules/readermenu")
    if ReaderMenu._homescreen_settings_patched then return end
    ReaderMenu._homescreen_settings_patched = true
    local orig = ReaderMenu.onShowMenu
    ReaderMenu.onShowMenu = function(menu, tab_index, do_not_show)
        if not Device:isTouchDevice() or G_reader_settings:isTrue("homescreen_classic_menu") then
            return orig(menu, tab_index, do_not_show)
        end
        if menu.ui.keyselection then
            menu.ui.keyselection:stopHighlightIndicator(true)
        end
        if menu.tab_item_table == nil then
            menu:setUpdateItemTable()
        end
        -- One panel at a time: the bottom settings panel would hide the rest of the page.
        menu.ui:handleEvent(Event:new("CloseConfigMenu"))
        local menu_container = CenterContainer:new{
            covers_header = true,
            ignore = "height",
            dimen = Device.screen:getSize(),
        }
        local main_menu = SettingsScreen:new{
            sheet = true,
            last_index = tab_index or menu.last_tab_index,
            tab_item_table = menu.tab_item_table,
            show_parent = menu_container,
            not_shown = do_not_show,
            icons_dir = icons_dir,
            simple_tab = Quick.reader(menu),
        }
        main_menu.close_callback = function()
            menu:onCloseReaderMenu()
        end
        main_menu.touch_menu_callback = function()
            menu.ui:handleEvent(Event:new("CloseConfigMenu"))
        end
        menu_container[1] = main_menu
        menu.menu_container = menu_container
        if not do_not_show then
            UIManager:show(menu_container)
        end
        return true
    end
end

isEnabled = function()
    return Device:isTouchDevice() and G_reader_settings:nilOrTrue("homescreen_enabled")
end

function HomeScreen:onDispatcherRegisterActions()
    Dispatcher:registerAction("homescreen_show", {
        category = "none", event = "ShowHomeScreen", title = _("Home screen"), filemanager = true,
    })
end

function HomeScreen:init()
    if not Device:isTouchDevice() then
        -- Buttons only: just the switch for the centered status bar, in the file browser's menu.
        if not self.ui.document then
            self.ui.menu:registerToMainMenu(self)
        end
        return
    end
    -- "Home screen" and "Browse files" in KOReader's menu, in books too.
    patchMenus()
    patchReaderMenu(self.path .. "/icons")
    -- Only the file manager hosts the home screen; in the reader this plugin does nothing else.
    if self.ui.document then
        -- "Same margins in every book": the book opens with the shared margins. (Plugins start
        -- before the book's settings are read, so this is what it gets.)
        if Quick.marginsEverywhere() and self.ui.rolling and self.ui.doc_settings then
            self.ui.doc_settings:saveSetting("copt_h_page_margins", Quick.sharedMargins())
        end
        return
    end

    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)

    -- Make the file manager's Home button (and Home key/gesture) open the home screen.
    local plugin = self
    local orig_onHome = self.ui.onHome
    self.ui.onHome = function(fm)
        if isEnabled() then
            plugin:goHome()
            return true
        end
        return orig_onHome(fm)
    end

    -- Show "Sun and Steel" instead of "Opening file '/mnt/us/books/Sun and Steel -- ….epub'."
    patchOpeningMessage()
    patchFileManagerShow()
    patchFileManagerMenu()

    -- A new file manager means startup or a closed book: pick up any new files.
    Books.invalidateLibrary()

    if isEnabled() then
        -- The file manager is shown right after plugins are initialized; go on top of it.
        UIManager:nextTick(function()
            if not self.skip_start_home then self:goHome() end
        end)
    end
end

-- Screen management ----------------------------------------------------------

function HomeScreen:isActive()
    return require("apps/filemanager/filemanager").instance == self.ui
end

--- Creates and shows a screen, tracking it in self[field] until it closes.
function HomeScreen:openScreen(field, class, attrs)
    attrs.controller = self
    attrs.icons_dir = self.path .. "/icons"
    local screen = class:new(attrs)
    local orig_onCloseWidget = screen.onCloseWidget
    screen.onCloseWidget = function(widget)
        if orig_onCloseWidget then orig_onCloseWidget(widget) end
        if self[field] == widget then
            self[field] = nil
        end
    end
    self[field] = screen
    UIManager:show(screen, "full")
    return screen
end

function HomeScreen:closeScreen(field)
    local screen = self[field]
    if screen then
        self[field] = nil
        UIManager:close(screen, "full")
    end
end

function HomeScreen:closeAll()
    self:closeScreen("shelves")
    self:closeScreen("library")
end

--- Shows the home screen: the bookcase of all shelves, from its first page.
function HomeScreen:goHome()
    self:showLibrary(nil)
end

--- Shows the home screen with the whole bookcase (nil) or one shelf.
function HomeScreen:showLibrary(shelf)
    if not self:isActive() then return end
    self:closeScreen("shelves")
    if self.library then
        -- setShelf() skips the rebuild when nothing changes (slow on e-readers).
        self.library:setShelf(shelf)
    else
        self:openScreen("library", LibraryScreen, { shelf = shelf })
    end
end

--- Shows the Shelves tab on top of the home screen.
function HomeScreen:showShelves()
    if not self:isActive() or self.shelves then return end
    self:openScreen("shelves", ShelvesScreen, {})
end

--- Rebuilds whichever screens are open (after shelf changes).
function HomeScreen:refreshScreens()
    if self.library then self.library:refresh() end
    if self.shelves then self.shelves:refresh() end
end

-- Actions -------------------------------------------------------------------

function HomeScreen:openBook(file)
    logger.dbg("HomeScreen: opening", file)
    self:closeAll()
    require("apps/reader/readerui"):showReader(file)
end

--- Reveals the file browser, at the library folder or at `file`'s folder.
function HomeScreen:browseFiles(file)
    self:closeAll()
    local dir = file and util.splitFilePathName(file) or Books.getLibraryDir()
    if dir then
        self.ui.file_chooser:changeToPath(dir, file)
    end
end

--- Asks for a word, then shows the matching books on the home screen (title or author).
function HomeScreen:search()
    self:promptName(_("Search books"), "", _("Search"), function(query)
        self:closeScreen("shelves")
        self:showLibrary(nil)
        if self.library then self.library:setQuery(query) end
    end)
end

function HomeScreen:showMenu()
    self.ui.menu:onShowMenu()
end

--- Dark mode is KOReader's night mode: the screen is inverted, while book covers keep
-- their original colors. Rebuild so the moon/sun button matches.
function HomeScreen:toggleDarkMode()
    self.ui:handleEvent(Event:new("ToggleNightMode"))
    self:refreshScreens()
end

function HomeScreen:onShowHomeScreen()
    self:goHome()
    return true
end

-- The file manager is going away (e.g. a book is being opened).
function HomeScreen:onCloseWidget()
    self:closeAll()
end

-- Dialogs ---------------------------------------------------------------------

--- Long-press menu for a book.
function HomeScreen:showBookMenu(file)
    local meta = Books.getMeta(file)
    local dialog
    local function close_then(fn)
        return function()
            UIManager:close(dialog)
            fn()
        end
    end
    dialog = ButtonDialog:new{
        title = meta.title,
        title_align = "center",
        buttons = {
            {{ text = _("Open"), callback = close_then(function() self:openBook(file) end) }},
            {{ text = _("Shelves…"), callback = close_then(function() self:showShelfPicker(file) end) }},
            {{ text = _("Book information"), callback = close_then(function() self.ui.bookinfo:show(file) end) }},
            {{ text = _("Show in file browser"), callback = close_then(function() self:browseFiles(file) end) }},
        },
    }
    UIManager:show(dialog)
end

--- With `file`: toggle the book on each shelf. Without: jump to a shelf.
function HomeScreen:showShelfPicker(file)
    local shelves = Books.getShelves()
    local dialog
    local buttons = {}
    for __, shelf in ipairs(shelves) do
        local label = shelf.title
        if file then
            label = (Books.isOnShelf(file, shelf.name) and "☑ " or "☐ ") .. label
        else
            label = T("%1 (%2)", label, shelf.count)
        end
        table.insert(buttons, {{
            text = label,
            align = file and "left" or nil,
            callback = function()
                UIManager:close(dialog)
                if file then
                    Books.toggleShelf(file, shelf.name)
                    self:refreshScreens()
                    self:showShelfPicker(file) -- reopen with updated checkmarks
                else
                    self:showLibrary(shelf.name)
                end
            end,
        }})
    end
    table.insert(buttons, {{
        text = _("+ New shelf"),
        callback = function()
            UIManager:close(dialog)
            self:promptNewShelf(file)
        end,
    }})
    dialog = ButtonDialog:new{
        title = file and T(_("Shelves for %1"), Books.getMeta(file).title) or _("Shelves"),
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

--- Asks for a shelf name. Calls on_done(name) with a trimmed, non-empty name.
function HomeScreen:promptName(title, initial, ok_text, on_done)
    local dialog
    dialog = InputDialog:new{
        title = title,
        input = initial or "",
        buttons = {{
            {
                text = _("Cancel"),
                id = "close",
                callback = function() UIManager:close(dialog) end,
            },
            {
                text = ok_text,
                is_enter_default = true,
                callback = function()
                    local name = util.trim(dialog:getInputText() or "")
                    if name == "" then return end
                    UIManager:close(dialog)
                    on_done(name)
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function showExists(name)
    UIManager:show(InfoMessage:new{
        text = T(_("A shelf named \"%1\" already exists."), name),
    })
end

--- Creates a shelf. With `file`, also puts that book on it and reopens the picker.
function HomeScreen:promptNewShelf(file)
    self:promptName(_("New shelf"), nil, _("Create"), function(name)
        if not Books.createShelf(name) then
            showExists(name)
            return
        end
        if file then
            Books.toggleShelf(file, name)
            self:refreshScreens()
            self:showShelfPicker(file)
        elseif self.shelves then
            self:refreshScreens() -- stay on the Shelves tab, showing the new card
        elseif self.library then
            self.library:setShelf(name)
        else
            self:refreshScreens()
        end
    end)
end

function HomeScreen:showShelfOptions(name)
    local title = Books.getShelfTitle(name)
    local dialog
    dialog = ButtonDialog:new{
        title = title,
        title_align = "center",
        buttons = {
            {{
                text = _("Rename shelf"),
                callback = function()
                    UIManager:close(dialog)
                    self:promptName(_("Rename shelf"), title, _("Rename"), function(new_name)
                        if new_name == name then return end
                        if not Books.renameShelf(name, new_name) then
                            showExists(new_name)
                            return
                        end
                        if self.library and self.library.shelf == name then
                            self.library.shelf = new_name
                        end
                        self:refreshScreens()
                    end)
                end,
            }},
            {{
                text = _("Delete shelf"),
                callback = function()
                    UIManager:close(dialog)
                    UIManager:show(ConfirmBox:new{
                        text = T(_("Delete the shelf \"%1\"?\n\nThe books stay in your library."), title),
                        ok_text = _("Delete"),
                        ok_callback = function()
                            Books.deleteShelf(name)
                            if self.library and self.library.shelf == name then
                                self.library.shelf = nil
                                self.library.page = 1
                            end
                            self:refreshScreens()
                        end,
                    })
                end,
            }},
        },
    }
    UIManager:show(dialog)
end

-- Main menu -------------------------------------------------------------------

function HomeScreen:addToMainMenu(menu_items)
    if not Device:isTouchDevice() then
        menu_items.homescreen = {
            text = _("Home screen"),
            sorting_hint = "filebrowser_settings",
            sub_item_table = Quick.readingSwitches(),
        }
        return
    end
    local items = {
        {
            text = _("Go to home screen"),
            chevron = true,
            callback = function(touchmenu_instance)
                touchmenu_instance:closeMenu()
                self:goHome()
            end,
        },
        {
            text = _("Show home screen at start and after a book"),
            checked_func = isEnabled,
            callback = function()
                G_reader_settings:flipNilOrTrue("homescreen_enabled")
            end,
        },
        {
            text = _("Use KOReader's classic menu"),
            help_text = _("Show the original drop-down menu with icon tabs instead of the settings page."),
            checked_func = function() return G_reader_settings:isTrue("homescreen_classic_menu") end,
            callback = function()
                G_reader_settings:flipNilOrFalse("homescreen_classic_menu")
            end,
            separator = true,
        },
    }
    for __, item in ipairs(Quick.readingSwitches()) do
        table.insert(items, item)
    end
    items[#items].separator = true
    if Device:isKindle() then
        table.insert(items, Quick.autostartItem())
    end
    table.insert(items, {
        text = Device:isKindle() and _("Exit to Kindle home screen") or _("Exit KOReader"),
        chevron = true,
        callback = function(touchmenu_instance)
            touchmenu_instance:closeMenu()
            UIManager:broadcastEvent(Event:new("Exit"))
        end,
    })
    table.insert(items, {
        text = _("Use current folder as library"),
        chevron = true,
        keep_menu_open = true,
        callback = function()
            local path = self.ui.file_chooser.path
            G_reader_settings:saveSetting("homescreen_library_dir", path)
            Books.invalidateLibrary()
            self:refreshScreens()
            UIManager:show(InfoMessage:new{
                text = _("Library folder set to:") .. "\n" .. path,
                timeout = 2,
            })
        end,
    })
    menu_items.homescreen = {
        text = _("Home screen"),
        sorting_hint = "filebrowser_settings",
        sub_item_table = items,
    }
end

return HomeScreen
