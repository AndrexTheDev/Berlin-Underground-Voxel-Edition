#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_ID="$(date -u +'%Y%m%dT%H%M%SZ')-$$"
GODOT_BIN="${GODOT_BIN:-}"
RESOLUTION="1280x720"
CAPTURE_DIR="${ROOT}/artifacts/visual_qa/${RUN_ID}"
MOVIE_DIR=""
IMPORT_TIMEOUT="${VISUAL_QA_IMPORT_TIMEOUT:-180s}"
CAPTURE_TIMEOUT="${VISUAL_QA_TIMEOUT:-300s}"
WRITE_MOVIE=0
DEBUG_OVERLAYS=0

usage() {
	cat <<'EOF'
Usage: scripts/run_visual_qa.sh [options]

Runs a headless project import, then renders the demo-world visual checkpoints with
Mesa software OpenGL under Xvfb. Captures and manifests are kept outside Git by default.

Options:
  --godot PATH          Godot editor/runtime binary (or set GODOT_BIN)
  --resolution WxH      Output viewport size (default: 1280x720)
  --output-dir DIR      Capture directory (default: artifacts/visual_qa/<run-id>)
  --debug-overlays      Add a small checkpoint/coordinate overlay to every PNG
  --write-movie         Also write a 90-frame, 30 FPS AVI (three seconds)
  --movie-dir DIR       Movie destination (default: <output-dir>/movies)
  --timeout DURATION    Capture timeout accepted by GNU timeout (default: 300s)
  --help                Show this help
EOF
}

fail() {
	printf 'Visual QA runner: %s\n' "$*" >&2
	exit 2
}

while (($#)); do
	case "$1" in
		--godot)
			[[ $# -ge 2 ]] || fail "--godot requires a path."
			GODOT_BIN="$2"
			shift 2
			;;
		--resolution)
			[[ $# -ge 2 ]] || fail "--resolution requires WIDTHxHEIGHT."
			RESOLUTION="$2"
			shift 2
			;;
		--output-dir)
			[[ $# -ge 2 ]] || fail "--output-dir requires a directory."
			CAPTURE_DIR="$2"
			shift 2
			;;
		--debug-overlays)
			DEBUG_OVERLAYS=1
			shift
			;;
		--write-movie)
			WRITE_MOVIE=1
			shift
			;;
		--movie-dir)
			[[ $# -ge 2 ]] || fail "--movie-dir requires a directory."
			MOVIE_DIR="$2"
			shift 2
			;;
		--timeout)
			[[ $# -ge 2 ]] || fail "--timeout requires a duration."
			CAPTURE_TIMEOUT="$2"
			shift 2
			;;
		--help|-h)
			usage
			exit 0
			;;
		*)
			fail "unknown option: $1"
			;;
	esac
done

if [[ ! "${RESOLUTION}" =~ ^([0-9]+)x([0-9]+)$ ]]; then
	fail "resolution must use WIDTHxHEIGHT, for example 1280x720."
fi
WIDTH="${BASH_REMATCH[1]}"
HEIGHT="${BASH_REMATCH[2]}"
if ((WIDTH < 320 || HEIGHT < 240 || WIDTH > 4096 || HEIGHT > 4096)); then
	fail "resolution must be between 320x240 and 4096x4096."
fi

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
	fail "Godot was not found; set GODOT_BIN or pass --godot PATH."
fi
if ! command -v "${GODOT_BIN}" >/dev/null 2>&1 && [[ ! -x "${GODOT_BIN}" ]]; then
	fail "Godot binary is not executable or resolvable: ${GODOT_BIN}"
fi
if ! command -v xvfb-run >/dev/null 2>&1; then
	fail "xvfb-run is required for GPU-free software rendering."
fi
if ! command -v timeout >/dev/null 2>&1; then
	fail "GNU timeout is required to bound both import and capture."
fi

if [[ "${CAPTURE_DIR}" != /* ]]; then
	CAPTURE_DIR="${ROOT}/${CAPTURE_DIR}"
fi
mkdir -p "${CAPTURE_DIR}"
CAPTURE_DIR="$(cd "${CAPTURE_DIR}" && pwd)"
if [[ -z "${MOVIE_DIR}" ]]; then
	MOVIE_DIR="${CAPTURE_DIR}/movies"
elif [[ "${MOVIE_DIR}" != /* ]]; then
	MOVIE_DIR="${ROOT}/${MOVIE_DIR}"
fi

printf 'Godot: %s\nResolution: %s\nCaptures: %s\n' "${GODOT_BIN}" "${RESOLUTION}" "${CAPTURE_DIR}"
printf '\nImporting project in headless mode...\n'
timeout --foreground --signal=TERM --kill-after=10s "${IMPORT_TIMEOUT}" \
	"${GODOT_BIN}" --headless --editor --path "${ROOT}" --import --quit

movie_path=""
if ((WRITE_MOVIE)); then
	mkdir -p "${MOVIE_DIR}"
	movie_path="${MOVIE_DIR}/visual-qa-${RESOLUTION}-${RUN_ID}.avi"
	printf 'Movie: %s (30 FPS, 90 frames)\n' "${movie_path}"
fi

capture_command=(
	"${GODOT_BIN}"
	--path "${ROOT}"
	--resolution "${RESOLUTION}"
	--rendering-driver opengl3
	--disable-vsync
)
if ((WRITE_MOVIE)); then
	capture_command+=(--fixed-fps 30 --write-movie "${movie_path}")
fi
capture_command+=(--script res://tools/visual_qa.gd --)
capture_command+=("--output-dir=${CAPTURE_DIR}" "--expected-size=${RESOLUTION}")
if ((DEBUG_OVERLAYS)); then
	capture_command+=(--debug-overlays)
fi
if ((WRITE_MOVIE)); then
	capture_command+=("--movie-path=${movie_path}" --movie-frames=90)
fi

printf '\nRendering with Xvfb and Mesa software OpenGL...\n'
xvfb_args="-screen 0 ${WIDTH}x${HEIGHT}x24 -nolisten tcp"
set +e
timeout --foreground --signal=TERM --kill-after=10s "${CAPTURE_TIMEOUT}" \
	xvfb-run -a -s "${xvfb_args}" env \
		LIBGL_ALWAYS_SOFTWARE=1 \
		GODOT_SILENCE_ROOT_WARNING=1 \
		"${capture_command[@]}"
status=$?
set -e
if ((status != 0)); then
	printf 'Visual QA capture process exited with status %d.\n' "${status}" >&2
	exit "${status}"
fi

manifest_count="$(find "${CAPTURE_DIR}" -maxdepth 1 -type f -name 'visual_qa_*.json' -size +0c | wc -l)"
png_count="$(find "${CAPTURE_DIR}" -maxdepth 1 -type f -name '*.png' -size +0c | wc -l)"
if ((manifest_count < 1)); then
	fail "Godot exited successfully but wrote no non-empty QA manifest."
fi
if ((png_count < 9)); then
	fail "Expected nine non-empty checkpoint PNGs; found ${png_count}."
fi
if ((WRITE_MOVIE)) && [[ ! -s "${movie_path}" ]]; then
	fail "Godot did not write the requested movie file: ${movie_path}"
fi
printf '\nVisual QA complete: %s non-empty PNGs, %s manifest(s).\n' \
	"${png_count}" "${manifest_count}"
