# Omarchy CalDAV Tasks (`olo.tasks`)

Native Quickshell / QML bar widget for **Omarchy** that syncs directly with any **CalDAV** server (Radicale, Nextcloud, Baïkal, Tasks.org) using a self-contained, stdlib-only Python bridge — zero external packages required.

## Features

- **Live Omarchy theme & font** — adapts automatically to your active Omarchy theme.
- **Priority-grouped list (`P1` – `P4`)** with collapsible groups, indented subtasks, and cross-group `↳ parent` hints.
- **Todoist-style Polish & English NLP with live inline highlights** — type `Oddać sprawozdanie dziś p1 #studia` or `Dentysta w piątek !2 #zdrowie` and see date, priority, and `#label` tokens highlighted right inside the input field (click `×` on the preview pill to dismiss a parsed date).
  - Supported dates: `dziś` / `dzis` / `today`, `jutro` / `tomorrow`, `pojutrze`, `za N dni`, `za tydzień`, `weekend`, weekdays (`pon`–`nd` / `w piątek` / `mon`–`sun`), `15 gru` / `15 grudnia`, `14.12`, `2026-12-20`.
- **Interactive Calendar Date Picker** — Monday-first monthly calendar grid + quick presets (`Dziś`, `Jutro`, `Pojutrze`, `+7 dni`, `Brak`) in both Quick Add and Edit mode.
- **Right-click (PPM) task editing** — edit title (with live NLP), multiline description, priority, due date, and multiple labels right from the bar popup.
- **Ctrl+Click multi-label filtering** — normal click selects a single label; `Ctrl+Click` combines multiple labels with an instant `LUB` (OR) / `I` (AND) toggle.
- **Instant Undo + Persistent Completed list** — undo toast right after completing a task plus `Cofnij (N)` synced from CalDAV.
- **Keyboard shortcuts:** `N` / `+` new task, `R` refresh, `U` undo, `Esc` close.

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
