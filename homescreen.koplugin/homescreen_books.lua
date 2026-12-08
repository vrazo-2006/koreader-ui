--[[--
Book data for the home screen: library scanning, shelves (backed by
KOReader collections), metadata and cover extraction (cached in memory),
reading progress and estimated time left.

Ordering rule used everywhere: most recently read first; books tied on
usage (typically never opened) are ordered by when they were added,
earliest first.

@module homescreen_books
--]]

local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local FileManagerBookInfo = require("apps/filemanager/filemanagerbookinfo")
local ReadCollection = require("readcollection")
local ReadHistory = require("readhistory")
local RenderImage = require("ui/renderimage")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

local Books = {}

-- Covers are cached scaled down to at most this many pixels on their longest side.
-- The widgets scale them again to the exact tile size.
local MAX_CACHED_COVER_SIDE = 600
local MAX_SCANNED_FILES = 2000

-- [filepath] = { mtime = number, title = string, authors = string, cover_bb = BlitBuffer|nil }
local meta_cache = {}

local function isFile(path)
    return path and lfs.attributes(path, "mode") == "file"
end

-- Only ebook and comic formats count as books. KOReader can also open plain text,
-- HTML, images, scripts and so on, but those are notes, logs and system files
-- (like the jailbreak's privesc_marker.txt), not books.
local BOOK_EXTENSIONS = {
    epub = true, pdf = true, djvu = true, djv = true,
    mobi = true, azw = true, azw3 = true, prc = true,
    fb2 = true, fb3 = true, fbz = true,
    cbz = true, cbr = true, cb7 = true, cbt = true,
    xps = true, oxps = true,
}

-- KOReader's own folder (its quickstart guide lives there). Resolved to a full path,
-- because getDataDir() is just "." on a Kindle while history stores full paths.
local data_dir_prefix
local function inDataDir(path)
    if not data_dir_prefix then
        local dir = DataStorage:getFullDataDir()
        data_dir_prefix = (ffiUtil.realpath(dir) or dir):gsub("/$", "") .. "/"
    end
    return util.stringStartsWith(ffiUtil.realpath(path) or path, data_dir_prefix)
end

local function isBookFile(path, name)
    name = name or path:match("([^/]+)$")
    if util.stringStartsWith(name, ".") then return false end
    local ext = name:match("%.([^.]+)$")
    if not ext or not BOOK_EXTENSIONS[ext:lower()] then return false end
    if inDataDir(path) then return false end
    return DocumentRegistry:hasProvider(path)
end

-- Folders never worth scanning: KOReader's own data, metadata sidecars, Kindle system
-- files, and Kindle dictionaries (huge .azw files that take minutes to open on device).
local SKIPPED_DIR_NAMES = {
    system = true, koreader = true, extensions = true, dictionaries = true,
}

local function isSkippedDir(path, name)
    if util.stringStartsWith(name, ".") or name:match("%.sdr$") then return true end
    if SKIPPED_DIR_NAMES[name:lower()] then return true end
    return path == DataStorage:getDataDir() or path == DataStorage:getFullDataDir()
end

--- Folder the library screen lists (recursively).
function Books.getLibraryDir()
    local candidates = {
        G_reader_settings:readSetting("homescreen_library_dir"),
        G_reader_settings:readSetting("home_dir"),
    }
    local home = os.getenv("HOME")
    if home then
        table.insert(candidates, home .. "/Books")
    end
    local device_home = require("device").home_dir
    if device_home then
        -- e.g. /mnt/us/documents on a Kindle, rather than all of /mnt/us.
        table.insert(candidates, device_home .. "/documents")
        table.insert(candidates, device_home)
    end
    for _, dir in ipairs(candidates) do
        if dir and lfs.attributes(dir, "mode") == "directory" then
            return ffiUtil.realpath(dir) or dir
        end
    end
end

-- Metadata and covers --------------------------------------------------------

local function formatAuthors(authors)
    if not authors or authors == "" then return nil end
    -- Multiple authors are newline separated; show them comma separated.
    return table.concat(util.splitToArray(authors, "\n"), ", ")
end

local function scaleCover(bb)
    if not bb then return nil end
    local w, h = bb:getWidth(), bb:getHeight()
    local longest = math.max(w, h)
    if longest > MAX_CACHED_COVER_SIDE then
        local factor = MAX_CACHED_COVER_SIDE / longest
        -- The `true` frees the original full-size buffer.
        bb = RenderImage:scaleBlitBuffer(bb, math.floor(w * factor), math.floor(h * factor), true)
    end
    return bb
end

-- Covers come from the cover browser plugin's database (bookinfo_cache.sqlite3).
-- Books it doesn't know yet are extracted there in a background process, the
-- same way the cover browser does it, so a big book never freezes the UI and
-- each book is only ever opened once.
local function getBookInfoManager()
    local ok, BookInfoManager = pcall(require, "bookinfomanager")
    if ok and type(BookInfoManager) == "table" and BookInfoManager.getBookInfo then
        return BookInfoManager
    end
end

local pending = {}       -- [file] = true: waiting for background extraction
local extracting = false -- a background batch is running
local on_extracted = nil -- called when a batch finishes

local function withCustomCover(file, cover_bb)
    local custom_cover = DocSettings:findCustomCoverFile(file)
    if custom_cover then
        local cover_doc = DocumentRegistry:openDocument(custom_cover)
        if cover_doc then
            if cover_bb then cover_bb:free() end
            cover_bb = cover_doc:getCoverPageImage()
            cover_doc:close()
        end
    end
    return cover_bb
end

local function metaFromBookInfo(file, info)
    local props = FileManagerBookInfo.extendProps({ title = info.title, authors = info.authors }, file)
    return {
        title = props.display_title,
        authors = formatAuthors(props.authors),
        cover_bb = scaleCover(withCustomCover(file, info.cover_bb)),
    }
end

-- Title from custom metadata or the file name, no cover: shown until extraction finishes.
local function placeholderMeta(file)
    local props = FileManagerBookInfo.extendProps(nil, file)
    return {
        title = props.display_title,
        authors = formatAuthors(props.authors),
        pending = true,
    }
end

-- Synchronous fallback, only used when the cover browser plugin is disabled.
local function extractMeta(file)
    local props
    if DocSettings:hasSidecarFile(file) then
        props = DocSettings:open(file):readSetting("doc_props")
    end
    local cover_bb = withCustomCover(file, nil)
    if not cover_bb or not props then
        local ok, err = pcall(function()
            local doc = DocumentRegistry:openDocument(file)
            if not doc then return end
            local loaded = true
            if doc.loadDocument then -- CreDocument: load metadata only
                loaded = doc:loadDocument(false)
            end
            if loaded then
                props = props or doc:getProps()
                cover_bb = cover_bb or doc:getCoverPageImage()
            end
            doc:close()
        end)
        if not ok then
            logger.warn("HomeScreen: failed to read", file, err)
        end
    end
    props = FileManagerBookInfo.extendProps(props, file)
    return {
        title = props.display_title,
        authors = formatAuthors(props.authors),
        cover_bb = scaleCover(cover_bb),
    }
end

--- Returns { title, authors, cover_bb, pending } for a book. Never opens the book
-- on the UI thread when the cover browser is available: unknown books get a
-- placeholder (pending = true) and are queued; see Books.extractPending().
--- The book's display title, cheaply: from the cover cache, the book info database
-- or its sidecar, falling back to the file name. Never opens the document.
function Books.getTitle(file)
    local cached = meta_cache[file]
    if cached and cached.title then
        return cached.title
    end
    local props
    local BookInfoManager = getBookInfoManager()
    if BookInfoManager then
        local ok, info = pcall(BookInfoManager.getBookInfo, BookInfoManager, file, false)
        if ok and info and info.title then
            props = { title = info.title, authors = info.authors }
        end
    end
    if not props and DocSettings:hasSidecarFile(file) then
        props = DocSettings:open(file):readSetting("doc_props")
    end
    return FileManagerBookInfo.extendProps(props, file).display_title
end

function Books.getMeta(file)
    local mtime = lfs.attributes(file, "modification")
    local cached = meta_cache[file]
    if cached and cached.mtime == mtime and not cached.pending then
        return cached
    end

    local meta
    local BookInfoManager = getBookInfoManager()
    if BookInfoManager then
        local ok, info = pcall(BookInfoManager.getBookInfo, BookInfoManager, file, true)
        if ok and info and info.in_progress == 0 and (info.cover_fetched == "Y" or info.unsupported) then
            meta = metaFromBookInfo(file, info)
        else
            if ok and info and info.cover_bb then info.cover_bb:free() end
            pending[file] = true
            if cached and cached.pending then
                return cached
            end
            meta = placeholderMeta(file)
        end
    else
        meta = extractMeta(file)
    end

    if cached and cached.cover_bb then
        cached.cover_bb:free()
    end
    meta.mtime = mtime
    meta_cache[file] = meta
    return meta
end

--- Starts background extraction of queued books, if any. `callback` runs (on the
-- UI thread) each time a batch finishes, so screens can rebuild with the covers.
function Books.extractPending(callback)
    on_extracted = callback or on_extracted
    if extracting or next(pending) == nil then return end
    local BookInfoManager = getBookInfoManager()
    if not BookInfoManager then return end

    local Screen = require("device").screen
    local cover_specs = {
        max_cover_w = math.ceil(Screen:getWidth() * 0.22),
        max_cover_h = math.ceil(Screen:getWidth() * 0.31),
    }
    local files = {}
    for file in pairs(pending) do
        table.insert(files, { filepath = file, cover_specs = cover_specs })
    end
    pending = {}
    if not BookInfoManager:extractInBackground(files) then
        return
    end
    extracting = true
    logger.info("HomeScreen: extracting covers in background for", #files, "books")

    local UIManager = require("ui/uimanager")
    local function poll()
        if BookInfoManager:isExtractingInBackground() then
            UIManager:scheduleIn(1, poll)
            return
        end
        extracting = false
        if on_extracted then on_extracted() end
        Books.extractPending() -- anything queued meanwhile
    end
    UIManager:scheduleIn(1, poll)
end

-- Progress -------------------------------------------------------------------

--- Returns { status = "new"|"reading"|"complete"|"abandoned", percent = 0..1, pages, md5 }.
function Books.getProgress(file)
    if not DocSettings:hasSidecarFile(file) then
        return { status = "new", percent = 0 }
    end
    local doc_settings = DocSettings:open(file)
    local summary = doc_settings:readSetting("summary")
    local status = summary and summary.status
    if status ~= "complete" and status ~= "abandoned" then
        status = "reading"
    end
    return {
        status = status,
        percent = doc_settings:readSetting("percent_finished") or 0,
        pages = doc_settings:readSetting("doc_pages"),
        md5 = doc_settings:readSetting("partial_md5_checksum"),
    }
end

--- Estimated seconds left, from the statistics plugin's average time per page.
-- Returns nil when there isn't enough reading data yet.
function Books.getSecondsLeft(progress)
    if not progress.md5 then return nil end
    local db_path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    if not isFile(db_path) then return nil end

    local SQ3 = require("lua-ljsqlite3/init")
    local ok, row = pcall(function()
        local conn = SQ3.open(db_path)
        local stmt = conn:prepare([[
            SELECT total_read_time, total_read_pages, pages
            FROM   book
            WHERE  md5 = ?
            ORDER  BY last_open DESC
            LIMIT  1;
        ]])
        local result = stmt:reset():bind(progress.md5):step()
        local values = result and { tonumber(result[1]), tonumber(result[2]), tonumber(result[3]) }
        stmt:close()
        conn:close()
        return values
    end)
    if not ok or not row then return nil end

    local read_time, read_pages, stat_pages = row[1], row[2], row[3]
    if not read_time or not read_pages or read_pages == 0 or read_time == 0 then
        return nil
    end
    local total_pages = progress.pages or stat_pages
    if not total_pages or total_pages == 0 then return nil end
    local pages_left = total_pages * (1 - progress.percent)
    return math.max(0, pages_left * read_time / read_pages)
end

-- Ordering -------------------------------------------------------------------

local function lastReadTimes()
    local times = {}
    for _, item in ipairs(ReadHistory.hist or {}) do
        if item.file and not times[item.file] then
            times[item.file] = item.time
        end
    end
    return times
end

--- Sorts { file = path, added = number } entries in place and returns their paths:
-- finished books last; otherwise most recently read first, then earliest added first.
local function sortByUsage(entries)
    local read_times = lastReadTimes()
    for _, entry in ipairs(entries) do
        entry.read_time = read_times[entry.file] or 0
        entry.finished = Books.getProgress(entry.file).status == "complete"
    end
    table.sort(entries, function(a, b)
        if a.finished ~= b.finished then return b.finished end
        if a.read_time ~= b.read_time then return a.read_time > b.read_time end
        if a.added ~= b.added then return a.added < b.added end
        return a.file < b.file
    end)
    local files = {}
    for i, entry in ipairs(entries) do
        files[i] = entry.file
    end
    return files
end

--- Up to `limit` books from the reading history that still exist and that the
-- reader is likely to return to (not finished, not put on hold), most recent first.
function Books.getRecentBooks(limit)
    local recent, seen = {}, {}
    for _, item in ipairs(ReadHistory.hist or {}) do
        if #recent >= limit then break end
        local file = item.file
        if file and not seen[file] and isFile(file) and isBookFile(file) then
            seen[file] = true
            local status = Books.getProgress(file).status
            if status ~= "complete" and status ~= "abandoned" then
                table.insert(recent, file)
            end
        end
    end
    return recent
end

--- The most recently read book that still exists and isn't finished.
function Books.getCurrentBook()
    for _, item in ipairs(ReadHistory.hist or {}) do
        local file = item.file
        if file and isFile(file) and isBookFile(file) then
            if Books.getProgress(file).status ~= "complete" then
                return file
            end
        end
    end
end

-- [dir] = { { file, added }, ... } from the last scan; see Books.invalidateLibrary().
local scan_cache = {}

--- Forgets the cached folder scan so the next getAllBooks() rescans.
function Books.invalidateLibrary()
    scan_cache = {}
end

local function scanLibrary(dir)
    local entries = {}
    local dirs = { dir }
    while #dirs > 0 and #entries < MAX_SCANNED_FILES do
        local current = table.remove(dirs, 1)
        local ok, iter, dir_obj = pcall(lfs.dir, current)
        if ok then
            for name in iter, dir_obj do
                if name ~= "." and name ~= ".." and not util.stringStartsWith(name, ".") then
                    local path = current .. "/" .. name
                    local attr = lfs.attributes(path)
                    if attr and attr.mode == "directory" then
                        if not isSkippedDir(path, name) then
                            table.insert(dirs, path)
                        end
                    elseif attr and attr.mode == "file" and isBookFile(path, name) then
                        table.insert(entries, { file = path, added = attr.modification })
                    end
                end
            end
        end
    end
    return entries
end

--- Every book in the library folder (recursive). "Added" is the file's modification time.
-- The folder scan is cached; the usage order is recomputed on each call.
function Books.getAllBooks(dir)
    if not dir then return {} end
    if not scan_cache[dir] then
        local start = os.clock()
        scan_cache[dir] = scanLibrary(dir)
        logger.info("HomeScreen: scanned", dir, "found", #scan_cache[dir], "books in",
            string.format("%.2fs", os.clock() - start))
    end
    local entries = {}
    for i, entry in ipairs(scan_cache[dir]) do
        entries[i] = { file = entry.file, added = entry.added }
    end
    return sortByUsage(entries)
end

--- Picks up to `limit` books for a home screen row: skips `exclude_file`
-- (shown in the bottom bar) and books sharing a title with one already picked.
function Books.pickPreview(files, limit, exclude_file)
    local picked, seen_titles = {}, {}
    if exclude_file then
        seen_titles[Books.getMeta(exclude_file).title:lower()] = true
    end
    for _, file in ipairs(files) do
        if #picked >= limit then break end
        if file ~= exclude_file then
            local key = Books.getMeta(file).title:lower()
            if not seen_titles[key] then
                seen_titles[key] = true
                table.insert(picked, file)
            end
        end
    end
    return picked
end

-- Shelves (KOReader collections) ---------------------------------------------

local function refreshCollections()
    -- Re-reads collection.lua only if it changed on disk (e.g. edited from the file browser).
    ReadCollection:_read()
end

local function isDefaultCollection(name)
    return name == ReadCollection.default_collection_name
end

function Books.getShelfTitle(name)
    return isDefaultCollection(name) and _("Favorites") or name
end

function Books.shelfExists(name)
    refreshCollections()
    return name ~= nil and ReadCollection.coll[name] ~= nil
end

--- Shelves in their collection order: { { name, title, count }, ... }.
-- The built-in Favorites collection only counts as a shelf once it has books.
function Books.getShelves()
    refreshCollections()
    local shelves = {}
    for name, coll in pairs(ReadCollection.coll) do
        local count = 0
        for _ in pairs(coll) do
            count = count + 1
        end
        if not isDefaultCollection(name) or count > 0 then
            local settings = ReadCollection.coll_settings[name] or {}
            table.insert(shelves, {
                name = name,
                title = Books.getShelfTitle(name),
                count = count,
                order = settings.order or 0,
            })
        end
    end
    table.sort(shelves, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.title < b.title
    end)
    return shelves
end

--- Books on a shelf. "Added" is the position the book was added at.
function Books.getShelfBooks(name)
    refreshCollections()
    local coll = ReadCollection.coll[name]
    if not coll then return {} end
    local entries = {}
    for file, item in pairs(coll) do
        if isFile(file) and isBookFile(file) then
            local added = item.order or (item.attr and item.attr.modification) or 0
            table.insert(entries, { file = file, added = added })
        end
    end
    return sortByUsage(entries)
end

function Books.isOnShelf(file, name)
    refreshCollections()
    file = ffiUtil.realpath(file) or file
    return ReadCollection.coll[name] ~= nil and ReadCollection.coll[name][file] ~= nil
end

--- Returns true if created, false if a shelf with that name already exists.
function Books.createShelf(name)
    refreshCollections()
    if ReadCollection.coll[name] then return false end
    ReadCollection:addCollection(name)
    ReadCollection:write({ [name] = true })
    return true
end

function Books.renameShelf(old_name, new_name)
    refreshCollections()
    if ReadCollection.coll[new_name] or not ReadCollection.coll[old_name] then return false end
    ReadCollection:renameCollection(old_name, new_name)
    ReadCollection:write({ [new_name] = true })
    return true
end

--- Deletes the shelf only; the books stay in the library.
function Books.deleteShelf(name)
    refreshCollections()
    if not ReadCollection.coll[name] then return end
    ReadCollection:removeCollection(name)
    ReadCollection:write({}) -- only drops collections that no longer exist
end

--- Adds the book to the shelf, or removes it if it's already there. Returns the new state.
function Books.toggleShelf(file, name)
    if not Books.shelfExists(name) then return nil end
    if Books.isOnShelf(file, name) then
        ReadCollection:removeItem(file, name) -- writes
        return false
    end
    if not isFile(file) then
        return nil -- ReadCollection:addItem() can't handle a missing file
    end
    ReadCollection:addItem(file, name)
    ReadCollection:write({ [name] = true })
    return true
end

return Books
