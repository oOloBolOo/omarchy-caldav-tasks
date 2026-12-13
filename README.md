# Omarchy CalDAV Tasks (`olo.tasks`)

Native Quickshell / QML bar widget for **Omarchy** that syncs directly with any **CalDAV** server (Radicale, Nextcloud, Baïkal, Tasks.org) using a self-contained, stdlib-only Python bridge — zero external packages required.

## Features

- **Live Omarchy theme & font** — adapts automatically to your active Omarchy theme.
- **Priority-grouped list (`P1` – `P4`)** with collapsible groups, indented subtasks, and cross-group `↳ parent` hints.
- **One-click `⊙ Agent` delegation & live status** — hover any task and click **`⊙`** to dispatch it to your AI agent queue (`#agent` label + optional `~/truth/queue/inbox.yml` job). The checkbox morphs into a pulsing concentric `⊙` radar icon with a 1-line live status underneath (`W kolejce…` → `✓ Gotowy szkic` / `? Potrzebuje info`), plus a dedicated `⊙ Agent (N)` filter pill.
- **Instant Search & Filter bar** — opening the task list (`Super + Alt + T` or left-click) automatically focuses the search input; filter by text (Polish diacritic-insensitive), `#label`, and `p1`–`p4` live as you type (`Esc` clears search, second `Esc` closes).
- **Todoist-style Polish & English NLP with live inline highlights + Backspace dismiss** — type `Oddać sprawozdanie jut o 14:30 p1 #studia` and see date, time, priority, and `#label` tokens boxed right inside the input field. Pressing **Backspace** inside or at the end of a highlighted date/time token cancels the highlight & date while keeping the literal text intact (just like Todoist).
  - Supported dates: `dziś` / `dzis` / `today`, `jutro` / `jut` / `tomorrow`, `pojutrze`, `za N dni`, `za tydzień`, `weekend`, weekdays (`pon`–`nd` / `w piątek` / `mon`–`sun`), `15 gru` / `15 grudnia`, `14.12`, `2026-12-20`.
  - Supported times: `o 14:30`, `14:30`, `o 18`, `na 9:15`, `godz. 16:00`, `at 5pm`, `6:30pm` (saved in CalDAV as timezone-aware UTC `DUE:YYYYMMDDTHHMMSSZ` for full Tasks.org compatibility).
- **Interactive Calendar & Time Picker** — Monday-first monthly calendar grid, quick date presets (`Dziś`, `Jutro`, `Pojutrze`, `+7 dni`, `Brak`), and an `HH:MM` time picker (hour/5-min steppers, direct typing, and quick time chips `09:00`–`20:00`) in both Quick Add and Edit mode.
- **Right-click (PPM) task editing** — edit title (with live NLP), multiline description, priority, due date, and multiple labels right from the bar popup.
- **Ctrl+Click multi-label filtering** — normal click selects a single label; `Ctrl+Click` combines multiple labels with an instant `LUB` (OR) / `I` (AND) toggle.
- **Instant Undo + Persistent Completed list** — undo toast right after completing a task plus `Cofnij (N)` synced from CalDAV.
- **Right-click on bar icon → Instant Quick Add** — opens a compact, distraction-free Quick Add card (hides the full backlog and shows only tasks scheduled for the date you are picking, so you can check conflicts at a glance).
- **Mute red urgent indicator** — click the `🔔 / 🔕` button (or press `M`) inside the popup to switch the red P1 badge on the bar to calm neutral/dimmed foreground (persisted across restarts).
- **Focused-monitor global shortcuts (Hyprland / multi-monitor safe):**
  - `~/.config/omarchy/plugins/olo.tasks/summon.sh quickAdd` — opens Quick Add on whichever monitor currently has focus.
  - `~/.config/omarchy/plugins/olo.tasks/summon.sh toggle` — toggles the full tasks panel on the focused monitor.
- **In-panel keyboard shortcuts:** `N` / `+` new task, `M` mute bar red alert, `R` refresh, `U` undo, `Esc` close.

## Install

```bash
git clone https://github.com/oOloBolOo/omarchy-caldav-tasks.git
cd omarchy-caldav-tasks
./install.sh
```

## Configuration

Create `~/.config/olo-tasks/config.env` (`chmod 600`):

```bash
CALDAV_URL="https://your-caldav-host/user"
CALDAV_USER="your-username"
CALDAV_PASSWORD="your-password"
# Optional comma-separated VTODO collections (default: inbox,opportunities)
CALDAV_COLLECTIONS="inbox"
```

*(If `~/.hermes/.env` exists, the bridge also reads `CALDAV_*` variables from there as a fallback.)*

Then enable the widget on your Omarchy bar and restart the shell:

```bash
omarchy plugin enable olo.tasks
omarchy restart shell
```

## License

MIT
