# KOReader UI

A cleaner, simpler look for [KOReader](https://github.com/koreader/koreader) on e-ink readers:
a home screen with your books, settings regrouped into plain topics, and minimal
reading controls that are hard to mis-tap.

> **Work in progress.** Built and tested on a Kindle Basic (2024) with KOReader v2026.07.1.
> Other devices and KOReader versions haven't been tested yet; reports welcome.

![Reading controls](screenshots/overview-reading.png)

## What's in it

**Home screen**
- Recently read, your shelves and the rest of your library as a bookcase of covers,
  3, 4 or 5 books per row
- Shelves (KOReader collections) as tags along the top; long-press a book to shelve it
- Search finds books by title or author and shows them in the same layout
- A settings page with the handful of settings people change often, and every other
  KOReader setting regrouped into topics (Screen & light, Text & layout, Connections…)
- In a book: text size, font, bold, line spacing, margins (and "same margins in every book"),
  pages or scroll, brightness and dark mode on one short page

**Reading controls**
- Tap the top of the page: the book's title, "page X of Y", a Home button and a menu button
- The menu: Contents, Bookmarks & highlights, Search book and Themes, over a row of buttons for
  brightness, settings, go to page and bookmark this page
- Big rounded buttons with a thin gray outline, each taking taps across an area larger than it
  looks, so they're easy to hit on a slow e-ink touchscreen, drawn in the same style as the
  home screen and settings
- The popup for a selected word in the same style: one close button, the word in serif,
  regular-weight buttons and light gray rules

**KOReader's own screens, restyled to match**
- Contents, bookmarks, search, go to page, the book menu, the bottom options panel, the file
  browser and every other KOReader dialog: gray rounded outlines, light gray rules, serif
  titles, regular-weight buttons and the same icons as the rest of the plugin
- Only the look changes: every list, dialog and button still works the way KOReader made it

![KOReader's own screens, restyled](screenshots/overview-koreader-screens.png)

**Centered status bar**
- The status bar text sits midway between the last line of text and the bottom of the screen

| Home | Settings | Reading |
|---|---|---|
| ![](screenshots/home-4-per-row.png) | ![](screenshots/settings.png) | ![](screenshots/reading-menu.png) |

More in [`screenshots/`](screenshots/).

## Install

1. Download `homescreen.koplugin.zip` from the
   [latest release](https://github.com/vrazo-2006/koreader-ui/releases/latest).
2. Unzip it into KOReader's `plugins` folder, so you end up with a `homescreen.koplugin`
   folder there (Kindle: `koreader/plugins/`, Kobo: `.adds/koreader/plugins/`).
3. Restart KOReader.

To update, replace the `homescreen.koplugin` folder with the one from the new zip and
restart KOReader. Your settings are kept.

The reading controls and the centered status bar can each be switched off: in a book,
Settings → All settings → Text & layout; or from the home screen, Settings → All settings →
Library & files → Home screen. To use KOReader's own menus without uninstalling, turn on
"Use KOReader's classic menu" there. To remove everything, delete the `homescreen.koplugin`
folder and restart KOReader.

**Start KOReader when the Kindle turns on (optional, Kindle only):** on the home screen's
Settings page, turn on "Open KOReader when the Kindle starts". It writes a small script to
`/mnt/us/emergency.sh` that KMC's boot hook runs once the Kindle has started, and KOReader then
opens about 20 seconds later. Exiting KOReader still returns to the Kindle's own home screen.
The option is only available on jailbroken Kindles with KMC installed, and it won't replace an
`emergency.sh` that something else put there. Turning it off deletes the script; you can also
delete `emergency.sh` from the Kindle's USB drive yourself.

**Upgrading from the earlier two-patch version:** delete `2-applebooks-ui.lua` and
`2-statusbar-centered.lua` from KOReader's `patches` folder. Your settings carry over.

## Requirements

- A touchscreen e-reader running **KOReader v2025.04 or newer** (tested on v2026.07.1).
  On older versions the plugin stays off and shows a message asking you to update.
  Kindles must be jailbroken to run KOReader.
- On KOReader v2025.04 to v2026.03 everything works, except that the word-lookup popup
  keeps KOReader's own "Close" button.
- On devices with buttons only, the home screen, settings page and reading controls stay
  off; only the centered status bar works there.
- Black-and-white and color screens (e.g. Kindle Colorsoft) get the same look: the interface
  is black, white and gray, and book covers show in color where the screen has it.

## Making a release

1. Set `version` in `homescreen.koplugin/_meta.lua` (e.g. `0.2.0`) and commit.
2. Tag that commit with the same version and push the tag: `git tag v0.2.0 && git push origin v0.2.0`.
3. GitHub Actions builds `homescreen.koplugin.zip` and publishes it as a release.

To build the zip locally instead, run `scripts/build-release.sh`; it writes
`dist/homescreen.koplugin.zip`.

## License

AGPL-3.0, the same license as KOReader. See [LICENSE](LICENSE).
