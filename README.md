# KOReader UI

A cleaner, simpler look for [KOReader](https://github.com/koreader/koreader) on e-ink readers:
a home screen with your books, settings regrouped into plain topics, and minimal
reading controls that are hard to mis-tap.

> **Work in progress.** Built and tested on a Kindle Basic (2024) with KOReader v2026.07.1.
> Other devices and KOReader versions haven't been tested yet.

![Reading controls](screenshots/overview-reading.png)

## What's in it

**Home screen** (`homescreen.koplugin`)
- Recently read, your shelves and the rest of your library as a bookcase of covers,
  3, 4 or 5 books per row
- Shelves (KOReader collections) as tags along the top; long-press a book to shelve it
- A settings page with the handful of settings people change often, and every other
  KOReader setting regrouped into topics (Screen & light, Text & layout, Connections…)
- In a book: text size, font, bold, line spacing, margins (and "same margins in every book"),
  pages or scroll, brightness and dark mode on one short page

**Reading controls** (`patches/2-applebooks-ui.lua`)
- Tap the top of the page: the book's title, "page X of Y", a Home button and a menu button
- The menu: Contents, Bookmarks & Highlights, Search and Themes, over a row of buttons for
  brightness, settings, go to page and bookmark this page

**Centered status bar** (`patches/2-statusbar-centered.lua`)
- The status bar text sits midway between the last line of text and the bottom of the screen

| Home | Settings | Reading |
|---|---|---|
| ![](screenshots/home-4-per-row.png) | ![](screenshots/settings.png) | ![](screenshots/reading-menu.png) |

More in [`screenshots/`](screenshots/).

## Install

1. Copy `homescreen.koplugin` into KOReader's `plugins` folder
   (Kindle: `koreader/plugins/`, Kobo: `.adds/koreader/plugins/`).
2. Copy the files in `patches/` into KOReader's `patches` folder
   (create it if it doesn't exist).
3. Restart KOReader.

To remove it, delete the plugin folder and the two patch files, then restart KOReader.
To go back to KOReader's own menus without uninstalling, use "Use KOReader's classic menu".

## Requirements

- A touchscreen device. Kindles must be jailbroken to run KOReader.
- A recent KOReader (tested on v2026.07.1).

## License

AGPL-3.0, the same license as KOReader. See [LICENSE](LICENSE).
