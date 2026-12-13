#!/usr/bin/env bash
set -euo pipefail
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST_DIR="${HOME}/.config/omarchy/plugins/olo.tasks"

mkdir -p "${DEST_DIR}"
cp -f "${SRC_DIR}/manifest.json" "${SRC_DIR}/Panel.qml" "${SRC_DIR}/DatePickerCard.qml" \
      "${SRC_DIR}/NlpTitleField.qml" "${SRC_DIR}/NlpParser.js" "${SRC_DIR}/tasks_bridge.py" \
      "${SRC_DIR}/summon.sh" "${DEST_DIR}/"
chmod +x "${DEST_DIR}/tasks_bridge.py" "${DEST_DIR}/summon.sh"

echo "Installed olo.tasks -> ${DEST_DIR}"
echo "Next: omarchy plugin enable olo.tasks && omarchy restart shell"
