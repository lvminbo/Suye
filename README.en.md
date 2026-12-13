# Suye

[简体中文](README.md) · English

**Drag a tab. Browse side by side.**

Suye is a native macOS browser powered by Chromium. Browse one page at a time, then drag a tab into the page area when you want to compare pages.

[**Download Suye**](https://github.com/lvminbo/Suye/releases/latest) · [Website](https://lvminbo.github.io/Suye/en/) · [Report an issue](https://github.com/lvminbo/Suye/issues/new)

Apple silicon Mac · macOS 14 or later. Open the DMG and drag Suye into Applications.

You can also install Suye with Homebrew.

```sh
brew tap lvminbo/suye https://github.com/lvminbo/Suye
brew install --cask lvminbo/suye/suye
```

Official builds check for updates at launch and once a day while running. You can also choose Suye → Check for Updates… at any time. To install automatically when you quit, enable “Download Automatically and Install on Quit” in Settings → General. For an older build without an updater, install the official release from the link above.

## Switching from Arc

Choose Arc during setup, or click Import… under Settings → General → Browser data. Preview available bookmarks, browsing history, and sidebar items before importing. You can also restore sidebar items from an Arc export file.

Arc Favorites are imported only as sidebar tiles in Suye. Pinned tabs keep their folder structure, and you can choose whether to bring over regular tabs. You can also import bookmarks and history from other supported browsers.

## Familiar ways to browse

![Suye in action: dragging a sidebar tab into split view and hiding the sidebar](.github/media/suye-demo.gif)

- **Drag to split** · View up to four pages in one window. Name, save, and reopen layouts you use often.
- **Multiple windows** · Each browser window has its own sidebar tint and a matching icon in the window switcher. Click the window number at the bottom of the sidebar to see open windows and their tab counts. Use the list or the macOS Window menu to rename windows or choose Merge All Windows. Merging brings regular windows in the current browsing session into the current window and keeps their tabs, splits, and tab groups. The Spaces menu marks open spaces and selects the window you used most recently.
- **Sidebar tabs** · Pinned tiles are shared across regular windows and can reopen their saved addresses after you close the page or window. Drag the divider below the pinned list to resize it. Links from pinned pages open in the regular tab list by default. Use the trash icon to clear regular tabs by how long they’ve been unused. A speaker icon appears on tabs playing audio or video.
- **Command bar and Peek** · Press ⌘T to open a URL or search open tabs, bookmarks, and history. Prefix matches complete inline with the added text selected. Results also show tab-switching actions and available command shortcuts. Press Return for a clear match. Press ⌘F and type to find text on the current page. Preview links with Peek and hide the sidebar when you want more room to read.
- **Site permissions** · Allow camera, microphone, and local connections once, or remember your choice for the site.
- **Feishu group links** · Click a group chat or invitation link on a Feishu web page to open it in the Feishu desktop client after confirmation.
- **Download history** · When a link starts a download, an arrow follows a curved path from the click to the Downloads button. A progress ring shows transfer activity across windows in the same profile. Files save directly to the downloads folder by default. The list shows when each download started and marks unopened files with a blue dot. Use the icons to open a file or reveal it in Finder.

## Improvements in 1.0.10

- Command-clicking a link to open it in the background keeps the current page visible and preserves its scroll position and unsaved input.
- Favorites follow page titles and can still be renamed manually. Older favorites may adopt the page title when next loaded.
- Pause, resume, and cancel downloads from a panel that resizes as tasks arrive to keep progress and controls visible.
- Install Suye with Homebrew.

## Improvements in 1.0.9

- Merge regular windows from the Window menu or sidebar switcher. Tabs, splits, and tab groups stay together.
- Tabs playing audio or video show a speaker icon. The download animation takes a slower, curved path to the sidebar.
- Left and right arrow keys work when editing URLs. Group chat and invitation links on Feishu pages can open in the desktop client after confirmation.

## Improvements in 1.0.8

- Switching to an offscreen tab scrolls it into view. After scrolling away, use the arrow at the edge of the list or run “Reveal Tab in Sidebar” from the command bar.
- The compact window switcher shows each window’s color, name, and open tab count. The Spaces icon is smaller.
- When a download starts, its icon animates from the click to the sidebar. The command bar merges suggestions that point to the same page.

## Improvements in 1.0.7

- The Spaces control is a centered icon at the bottom of the sidebar. Hover to see the current space name, or click to switch, create, or edit a space. The menu marks the current space.

## Improvements in 1.0.6

- Find in Page is easier to read in light and dark themes and scrolls to the current match. Pressing ⌘F again keeps the current match. Searching from Reader Mode returns to the original page.
- Refined scrolling and selection in the command bar. Settings search opens the matching tab height or spacing control.

## New in 1.0.5

- Click the Spaces icon at the bottom of the sidebar to create or switch spaces. Each space has its own name and sidebar gradient. Move the current page from a temporary browsing window into a space and keep its page state.
- GitHub live folders can show PRs you authored, PRs awaiting your review, or PRs awaiting a team’s review, with an optional repository filter. These searches need a GitHub token with read access. Suye stores the token in the local Keychain.
- Open Media Controls and Browser Task Manager from the View menu. Reader mode can read pages aloud, and tab settings offer optional automatic Picture in Picture.
- Adjust colors, font, and text size, pick page elements to hide, or edit site CSS from the website menu in the address bar. Right-click selected text to copy a link to it. Settings → Privacy & Security → Manage Passwords can export a password CSV after you authenticate.
- Group, collapse, and save regular tabs. Enable the horizontal tab strip in tab settings, and press ⇧⌘A to search open and recently closed tabs in the current profile. Set startup pages and a home page in General settings.
- Separate profiles keep their own website sessions, history, and browser settings. Guest browsing uses a session isolated from the default and named profiles and from private browsing.
- Privacy & Security shows remembered website grants and enabled extensions. It also checks for weak or reused local passwords and manages contact addresses for explicit fill on HTTPS forms. Checking for exposed passwords with Have I Been Pwned requires separate confirmation. Website Settings offers HTTPS-First and Secure DNS options. Tab settings can put eligible background pages to sleep sooner in macOS Low Power Mode.
- File → Open PDF Tools can highlight, annotate, draw a signature, and save a copy. The sidebar can extract or recognize text from the current page. The View menu can generate a page QR code or install a website as a standalone window in Suye. On macOS 15 or later, right-click selected text to translate it.
- Screenshot capture can recognize text in the selected area locally and lets you edit the text before searching. Reader mode can summarize pages on macOS 26 when the on-device Apple Intelligence model is available.
- iCloud tab sync is unavailable in 1.0.5. Signed builds can enable it with `--enable-icloud-tab-sync` once the container has a deployed `SuyeOpenTabs` record type with a `snapshot` asset field.

If a website breaks, include steps to reproduce and a URL you can share publicly. Open Suye → About Suye to see your version and export diagnostic logs.

[Mozilla Public License 2.0](LICENSE)
