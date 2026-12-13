#!/usr/bin/env bash
# summon.sh — dispatch olo.tasks IPC action to the currently focused Hyprland monitor.
set -euo pipefail
ACTION="${1:-toggle}"
MON="$(hyprctl activeworkspace -j 2>/dev/null | sed -n 's/.*"monitor": *"\([^"]*\)".*/\1/p' || true)"
if [[ -n "$MON" ]]; then
  if omarchy-shell "olo.tasks.${MON}" "$ACTION" >/dev/null 2>&1; then
    exit 0
  fi
fi
exec omarchy-shell olo.tasks "$ACTION"
