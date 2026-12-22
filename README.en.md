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

Choose Arc during setup, or click Import… under Settings → General → Import from Another Browser. Preview available bookmarks, browsing history, and sidebar items before importing. You can also restore sidebar items from an Arc export file.

Arc Favorites are imported only as sidebar tiles in Suye. Pinned tabs keep their folder structure, and you can choose whether to bring over regular tabs. You can also import bookmarks and history from other supported browsers.

## Familiar ways to browse

![Suye in action: dragging a sidebar tab into split view and hiding the sidebar](.github/media/suye-demo.gif)

- **Split tabs** · Drag a tab to the edge of a page or Option-click a regular tab to add it on the right. You can also select two to four standalone regular tabs in the same list and split them from the context menu. Name and save layouts you use often.
- **Adjust a split** · Drag the middle of a divider to see the proportions, double-click to center it, or right-click to change orientation, equalize, or separate all tabs. Drag an arrow near the end of a divider to move the page it points to. Use ⌥⌘[ and ⌥⌘] to switch panes and ⌥⌘Z to undo a layout change.
- **Background playback** · Switch to another tab in the same window to pause, resume, mute, or return to the playing page from the sidebar. Click the speaker on a regular tab to toggle mute. Some embedded players only support muting.
- **Pinned tabs** · Click “−” to close a page and keep its pin. When the page is closed, click “×” to remove the pin. Press ⇧⌘T to restore it. To keep the page open and move it back to regular tabs, press ⌘D.
- **Preview and switch tabs** · Hold Control and press Tab to see page thumbnails and titles. Press Tab to move forward or Shift + Tab to move back. Release Control to switch or press Esc to cancel. Previews leave sleeping and unloaded tabs alone.
- **Inactive tabs** · Regular tabs fade after one day without a visit and fade further after three days. By default, ungrouped tabs move into “Inactive tabs” at the end of the list after seven days. They stay open. Select one from the list or switch to it with ⌘T to return it to its original position. Choose “Fade only” or “Off” in Settings → Tabs → Inactive tabs.
- **Multiple windows** · Each browser window has its own sidebar tint and a matching icon in the window switcher. The bottom of the sidebar shows the current window number and the total number of windows. Click it to switch windows or see their tab counts. Use the list or the macOS Window menu to rename windows or choose Merge All Windows. Merging brings regular windows in the current browsing session into the current window and keeps their tabs, splits, and tab groups. The Spaces menu marks open spaces and selects the window you used most recently.
- **Sidebar tabs** · Pinned tiles are shared across regular windows. Click a tile to return to its open page, including after a redirect. Command-click a tile that has navigated away to reopen its saved address and keep the previous page as a regular tab. Once the page is closed, clicking the tile opens its saved address. You can also right-click and choose “Open Pinned URL in New Tab”. Drag the divider below the pinned list to resize it. Links from pinned pages open in the regular tab list by default. Use the trash icon to clear regular tabs by how long they’ve been unused. A speaker icon appears on tabs playing audio or video.
- **Command bar and Peek** · Press ⌘T to open a URL or search open tabs, bookmarks, and history. For history entries with the same site and title, Suye shows the most recently visited match by default. Type a path, ID, or query parameter to find another page, or use `@history` followed by a keyword to see the URLs separately. Prefix matches complete inline with the added text selected. Results also show tab-switching actions and available command shortcuts. Press Return for a clear match. Press ⌘F and type to find text on the current page. Preview links with Peek and hide the sidebar when you want more room to read.
- **Site permissions** · When a site asks to use the camera or microphone, connect to a service on your Mac, or reach a device on your local network, you can allow just that request or always allow that site to use the same permission. To revoke access, open Site menu → Current Site Permissions in the address bar and choose “Use default settings” for that permission.
- **Feishu group links** · Click a group chat or invitation link on a Feishu web page to open it in the Feishu desktop client after confirmation.
- **Download history** · When a link starts a download, an arrow follows a curved path from the click to the Downloads button. A progress ring shows transfer activity across windows in the same profile. Files save directly to the downloads folder by default. The list shows when each download started and marks unopened files with a blue dot. Use the icons to open a file, reveal it in Finder, or remove an entry. Removing an active download cancels it first. Removing a completed entry keeps the file.

## Improvements in 1.0.11

- **Switch tabs** · Hold Control and press Tab to preview pages. Release Control to switch. Inactive regular tabs gradually fade, and ungrouped tabs fold into a list after seven days by default.
- **Sidebar controls** · Control background playback from the sidebar. Click a pinned tile to return to its open page. If you’ve navigated away, Command-click the tile to reopen the saved address and keep the current page in a regular tab.
- **Open history in split view** · Press ⇧⌘H and select two to four different URLs in the order you want them to appear. Click Open in Split View. Browse by date or filter to one site using the button at the end of a row. Suye reuses eligible single tabs in the current window. Press ⌥⌘Z to undo the layout and keep newly opened pages as separate tabs.
- **Compare pages** · Double-click an arrow at either end of a divider to enlarge its page. Click the restore button on the left edge to return to the original proportions. In a two-page split, you can reverse the direction in which links open. Search for Split with Previous Tab in the command bar to compare two recently viewed pages.
- **Find and organize** · Press ⌘T and type `@tabs`, `@history`, or `@bookmarks` followed by a space and your search terms to search one local source. Press ⇧⌘A to review duplicates and choose which tab to keep in each group. Filter Downloads by filename or source domain.
- **External links** · In the default profile, go to Settings → Tabs to assign a website to another local profile. Web links from other apps open in that profile. More specific subdomain rules take priority. Link previews stay in the original profile.
- **Saved Split Views** · Identify a layout by its thumbnail and domains. Rename it, update it from the current split, or undo the last removal.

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
