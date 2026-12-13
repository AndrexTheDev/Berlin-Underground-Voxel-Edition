#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-}"
if [[ -z "${GODOT_BIN}" ]]; then
	for candidate in \
		"${ROOT}/.godot-custom-build/godot/bin/godot.linuxbsd.editor.x86_64" \
		"${ROOT}/.godot-custom-build/godot/bin/godot"; do
		if [[ -x "${candidate}" ]]; then
			GODOT_BIN="${candidate}"
			break
		fi
	done
fi
if [[ -z "${GODOT_BIN}" ]]; then
	for candidate in godot godot4; do
		if command -v "${candidate}" >/dev/null 2>&1; then
			GODOT_BIN="$(command -v "${candidate}")"
			break
		fi
	done
fi
if [[ -z "${GODOT_BIN}" ]]; then
	printf 'Rig audit: Godot was not found; set GODOT_BIN.\n' >&2
	exit 2
fi
if ! command -v "${GODOT_BIN}" >/dev/null 2>&1 && [[ ! -x "${GODOT_BIN}" ]]; then
	printf 'Rig audit: Godot binary is not executable: %s\n' "${GODOT_BIN}" >&2
	exit 2
fi

"${GODOT_BIN}" --headless --editor --path "${ROOT}" --import --quit
"${GODOT_BIN}" --headless --path "${ROOT}" --script res://tools/rig_audit.gd -- "$@"
