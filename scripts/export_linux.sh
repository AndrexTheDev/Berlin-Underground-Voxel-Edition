#!/usr/bin/env bash
set -euo pipefail

# Export and clean-install smoke the maintained Linux/x86_64 release preset.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRESET_NAME="${GODOT_EXPORT_PRESET:-Linux Desktop (x86_64)}"
GODOT_BIN="${GODOT_BIN:-godot}"
GODOT_RELEASE_TEMPLATE="${GODOT_RELEASE_TEMPLATE:-}"
GODOT_EXPORT_TEMPLATES_DIR="${GODOT_EXPORT_TEMPLATES_DIR:-${XDG_DATA_HOME:-${HOME:-}/.local/share}/godot/export_templates}"
EXPORT_OUTPUT_DIR="${EXPORT_OUTPUT_DIR:-${REPO_ROOT}/build/linux-x86_64}"
EXPORT_BINARY_PATH="${EXPORT_BINARY_PATH:-${EXPORT_OUTPUT_DIR}/Berlin Underground Voxel Edition.x86_64}"
GODOT_IMPORT_TIMEOUT="${GODOT_IMPORT_TIMEOUT:-300}"
GODOT_EXPORT_TIMEOUT="${GODOT_EXPORT_TIMEOUT:-600}"
GODOT_STARTUP_TIMEOUT="${GODOT_STARTUP_TIMEOUT:-60}"
GODOT_SMOKE_TIMEOUT="${GODOT_SMOKE_TIMEOUT:-180}"

fail() {
	printf 'Linux export failed: %s\n' "$1" >&2
	exit 2
}

record_stage() {
	local stage_name="$1"
	local result="$2"
	printf '%s: %s\n' "${stage_name}" "${result}"
	if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
		printf -- '- **%s** — %s\n' "${stage_name}" "${result}" >> "${GITHUB_STEP_SUMMARY}"
	fi
}

fail_stage() {
	local stage_name="$1"
	local exit_status="$2"
	printf 'Linux release pipeline failed at %s (exit status %s).\n' \
		"${stage_name}" "${exit_status}" >&2
	if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
		printf -- '- **%s** — FAILED (exit status %s)\n' \
			"${stage_name}" "${exit_status}" >> "${GITHUB_STEP_SUMMARY}"
	fi
	printf '::error title=Linux release pipeline::%s failed or timed out (exit status %s).\n' \
		"${stage_name}" "${exit_status}"
	exit 1
}

run_stage() {
	local stage_name="$1"
	local timeout_seconds="$2"
	shift 2
	printf '\nStarting %s (timeout: %ss).\n' "${stage_name}" "${timeout_seconds}"
	local exit_status=0
	if timeout --kill-after=10s "${timeout_seconds}s" "$@"; then
		record_stage "${stage_name}" "passed"
	else
		exit_status=$?
		fail_stage "${stage_name}" "${exit_status}"
	fi
}

report_smoke_diagnostics() {
	local log_path="$1"
	local details
	details="$(tail -n 40 "${log_path}" | tr '\r\n' ' ' | cut -c 1-2500)"
	details="${details//%/%25}"
	if [[ -z "${details}" ]]; then
		details="(no smoke output was captured)"
	fi
	printf '::error title=Exported demo smoke diagnostics::%s\n' "${details}"
}

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
	printf '### Linux x86_64 release export and clean-install smoke\n\n' \
		>> "${GITHUB_STEP_SUMMARY}"
fi

if [[ "$(uname -s)" != "Linux" || "$(uname -m)" != "x86_64" ]]; then
	fail "the maintained preset currently targets Linux x86_64 only."
fi
if ! command -v timeout >/dev/null 2>&1; then
	fail "the coreutils timeout command is required for bounded export/smoke stages."
fi

if [[ "${GODOT_BIN}" == */* ]]; then
	if [[ ! -x "${GODOT_BIN}" ]]; then
		fail "GODOT_BIN is not executable: ${GODOT_BIN}"
	fi
	if [[ "${GODOT_BIN}" != /* ]]; then
		GODOT_BIN="${REPO_ROOT}/${GODOT_BIN}"
	fi
else
	GODOT_BIN="$(command -v "${GODOT_BIN}" || true)"
	if [[ -z "${GODOT_BIN}" || ! -x "${GODOT_BIN}" ]]; then
		fail "Godot editor was not found; set GODOT_BIN to a Godot 4.6+ editor binary."
	fi
fi

if [[ ! -f "${REPO_ROOT}/export_presets.cfg" ]]; then
	fail "maintained export preset is missing: export_presets.cfg"
fi

if [[ "${EXPORT_BINARY_PATH}" != /* ]]; then
	EXPORT_BINARY_PATH="${REPO_ROOT}/${EXPORT_BINARY_PATH}"
fi
if [[ -n "${GODOT_RELEASE_TEMPLATE}" ]]; then
	if [[ "${GODOT_RELEASE_TEMPLATE}" != /* ]]; then
		GODOT_RELEASE_TEMPLATE="${REPO_ROOT}/${GODOT_RELEASE_TEMPLATE}"
	fi
	if [[ ! -f "${GODOT_RELEASE_TEMPLATE}" ]]; then
		fail "custom Linux release template was not found: ${GODOT_RELEASE_TEMPLATE}"
	fi
	if [[ -z "${GODOT_EXPORT_TEMPLATE_VERSION:-}" ]]; then
		godot_version="$("${GODOT_BIN}" --version 2>&1)"
		if [[ "${godot_version}" =~ ^([0-9]+\.[0-9]+(\.[0-9]+)?\.(stable|beta[0-9]*|rc[0-9]*|dev[0-9]*))([.]|$) ]]; then
			GODOT_EXPORT_TEMPLATE_VERSION="${BASH_REMATCH[1]}"
		else
			fail "could not derive the export-template directory from Godot version: ${godot_version}"
		fi
	fi
	install_directory="${GODOT_EXPORT_TEMPLATES_DIR}/${GODOT_EXPORT_TEMPLATE_VERSION}"
	mkdir -p "${install_directory}"
	install -m 0755 "${GODOT_RELEASE_TEMPLATE}" "${install_directory}/linux_release.x86_64"
	printf 'Installed custom release template for Godot %s.\n' "${GODOT_EXPORT_TEMPLATE_VERSION}"
fi

mkdir -p "$(dirname "${EXPORT_BINARY_PATH}")"
rm -f -- "${EXPORT_BINARY_PATH}" "${EXPORT_BINARY_PATH}.pck"
export GODOT_SILENCE_ROOT_WARNING="${GODOT_SILENCE_ROOT_WARNING:-1}"

run_stage \
	"Clean project import" \
	"${GODOT_IMPORT_TIMEOUT}" \
	"${GODOT_BIN}" --headless --editor --path "${REPO_ROOT}" --import

run_stage \
	"Linux x86_64 release export" \
	"${GODOT_EXPORT_TIMEOUT}" \
	"${GODOT_BIN}" \
	--headless \
	--path "${REPO_ROOT}" \
	--export-release "${PRESET_NAME}" "${EXPORT_BINARY_PATH}"

if [[ ! -s "${EXPORT_BINARY_PATH}" || ! -x "${EXPORT_BINARY_PATH}" ]]; then
	fail "export did not produce an executable release binary at ${EXPORT_BINARY_PATH}"
fi
if [[ -e "${EXPORT_BINARY_PATH}.pck" ]]; then
	fail "the preset is expected to embed project resources, but a sidecar PCK was produced."
fi

smoke_root="$(mktemp -d "${TMPDIR:-/tmp}/buvx-linux-export-smoke.XXXXXX")"
cleanup() {
	rm -rf -- "${smoke_root}"
}
trap cleanup EXIT
install_directory="${smoke_root}/install"
working_directory="${smoke_root}/working-directory"
smoke_home="${smoke_root}/home"
mkdir -p "${install_directory}" "${working_directory}" "${smoke_home}"
install -m 0755 "${EXPORT_BINARY_PATH}" "${install_directory}/Berlin Underground Voxel Edition.x86_64"

run_stage \
	"Clean-install main-scene startup" \
	"${GODOT_STARTUP_TIMEOUT}" \
	env \
	HOME="${smoke_home}" \
	XDG_CONFIG_HOME="${smoke_home}/.config" \
	XDG_DATA_HOME="${smoke_home}/.local/share" \
	XDG_CACHE_HOME="${smoke_home}/.cache" \
	"${install_directory}/Berlin Underground Voxel Edition.x86_64" \
	--headless \
	--quit-after 2

smoke_log="${smoke_root}/exported-demo-smoke.log"
printf '\nRunning exported demo smoke from the clean install with --buvx-export-smoke (timeout: %ss).\n' \
	"${GODOT_SMOKE_TIMEOUT}"
set +e
(
	cd "${working_directory}"
	timeout --kill-after=10s "${GODOT_SMOKE_TIMEOUT}s" \
		env \
		HOME="${smoke_home}" \
		XDG_CONFIG_HOME="${smoke_home}/.config" \
		XDG_DATA_HOME="${smoke_home}/.local/share" \
		XDG_CACHE_HOME="${smoke_home}/.cache" \
		"${install_directory}/Berlin Underground Voxel Edition.x86_64" \
		--headless \
		-- --buvx-export-smoke
) > "${smoke_log}" 2>&1
smoke_status=$?
set -e
cat "${smoke_log}"
if ((smoke_status != 0)); then
	report_smoke_diagnostics "${smoke_log}"
	fail_stage "Exported demo smoke" "${smoke_status}"
fi
if ! grep -Fq "Playable-world smoke passed:" "${smoke_log}"; then
	report_smoke_diagnostics "${smoke_log}"
	fail_stage "Exported demo smoke completion marker" "1"
fi
record_stage "Exported demo smoke" "passed"

printf 'Linux/x86_64 release export and clean-install demo smoke passed.\n'
printf 'Binary: %s\n' "${EXPORT_BINARY_PATH}"
