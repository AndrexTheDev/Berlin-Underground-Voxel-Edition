#!/usr/bin/env bash
set -euo pipefail

# Reproducible Linux editor + release-template build with Zylann's Voxel Tools as a Godot module.
# Sources and build products stay under the ignored .godot-custom-build/ directory.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_ROOT="${GODOT_BUILD_DIR:-${REPO_ROOT}/.godot-custom-build}"
ENGINE_REF="${GODOT_ENGINE_REF:-4.7.2-stable}"
VOXEL_REF="${GODOT_VOXEL_REF:-44ef4bf1e9914fed7c02b5577c494ff11342d2d2}"
JOBS="${JOBS:-2}"
# GCC full LTO exceeds the memory budget of small headless runners; keep the
# release template optimized but disable LTO unless a larger machine opts in.
TEMPLATE_LTO="${GODOT_TEMPLATE_LTO:-none}"
ENGINE_DIR="${BUILD_ROOT}/godot"
VOXEL_DIR="${ENGINE_DIR}/modules/voxel"
SCONS_BIN="${SCONS_BIN:-scons}"
BUILD_STAGE="checking build prerequisites"
# Godot's built-in Embree compiles the SSE2 target. Keep the compiler from
# enabling AVX namespaces whose implementation sources are not included there.
EMBREE_ISA_GUARD="-mno-avx -mno-avx2 -mno-avx512f"

report_build_failure() {
	local exit_code=$?
	trap - ERR
	printf '\nCustom Godot build failed during: %s (exit code %s).\n' \
		"${BUILD_STAGE}" "${exit_code}" >&2
	if command -v free >/dev/null 2>&1; then
		free -h >&2 || true
	fi
	if command -v df >/dev/null 2>&1 && [[ -d "${BUILD_ROOT}" ]]; then
		df -h "${BUILD_ROOT}" >&2 || true
	fi
	for cgroup_file in /sys/fs/cgroup/memory.events /sys/fs/cgroup/memory.current /sys/fs/cgroup/memory.max; do
		if [[ -r "${cgroup_file}" ]]; then
			printf '\n%s:\n' "${cgroup_file}" >&2
			cat "${cgroup_file}" >&2 || true
		fi
	done
	exit "${exit_code}"
}
trap report_build_failure ERR

if [[ "$(uname -s)" != "Linux" ]]; then
	echo "This script currently builds the Linux/X11 target only." >&2
	exit 2
fi

for tool in git python3 c++; do
	if ! command -v "${tool}" >/dev/null 2>&1; then
		echo "Missing build prerequisite: ${tool}" >&2
		exit 2
	fi
done
if ! command -v "${SCONS_BIN}" >/dev/null 2>&1; then
	echo "Missing SCons ('${SCONS_BIN}'). Install SCons in your Python environment, then retry." >&2
	exit 2
fi
if ! [[ "${JOBS}" =~ ^[1-9][0-9]*$ ]]; then
	echo "JOBS must be a positive integer (recommended default: 2 for memory-limited runners)." >&2
	exit 2
fi

printf 'Build stage: %s\n' "${BUILD_STAGE}"
mkdir -p "${BUILD_ROOT}"

BUILD_STAGE="fetching pinned Godot and Voxel Tools sources"
printf '\nBuild stage: %s\n' "${BUILD_STAGE}"
if [[ -d "${ENGINE_DIR}/.git" ]]; then
	git -C "${ENGINE_DIR}" fetch --depth 1 origin "${ENGINE_REF}"
	git -C "${ENGINE_DIR}" checkout --detach FETCH_HEAD
elif [[ -e "${ENGINE_DIR}" ]]; then
	echo "Build path exists but is not a Git checkout: ${ENGINE_DIR}" >&2
	exit 2
else
	git clone --depth 1 --branch "${ENGINE_REF}" https://github.com/godotengine/godot.git "${ENGINE_DIR}"
fi

mkdir -p "${ENGINE_DIR}/modules"
if [[ -d "${VOXEL_DIR}/.git" ]]; then
	:
elif [[ -e "${VOXEL_DIR}" ]]; then
	echo "Module path exists but is not a Git checkout: ${VOXEL_DIR}" >&2
	exit 2
else
	git clone --depth 1 --filter=blob:none --no-checkout https://github.com/Zylann/godot_voxel.git "${VOXEL_DIR}"
fi
git -C "${VOXEL_DIR}" fetch --depth 1 origin "${VOXEL_REF}"
git -C "${VOXEL_DIR}" checkout --detach FETCH_HEAD

printf 'Building Godot %s + godot_voxel %s with %s job(s).\n' "${ENGINE_REF}" "${VOXEL_REF}" "${JOBS}"
printf 'Build directory: %s\n' "${BUILD_ROOT}"
printf 'Embree ISA guard: %s\n' "${EMBREE_ISA_GUARD}"
printf 'Release-template LTO: %s\n' "${TEMPLATE_LTO}"

BUILD_STAGE="compiling the custom Godot editor and release template"
printf '\nBuild stage: %s\n' "${BUILD_STAGE}"
(
	cd "${ENGINE_DIR}"
	"${SCONS_BIN}" platform=linuxbsd target=editor precision=single dev_build=no production=no voxel_gpu=no "ccflags=${EMBREE_ISA_GUARD}" -j"${JOBS}"
	"${SCONS_BIN}" platform=linuxbsd target=template_release precision=single dev_build=no production=yes voxel_gpu=no "lto=${TEMPLATE_LTO}" "ccflags=${EMBREE_ISA_GUARD}" -j"${JOBS}"
)

EDITOR_BIN="${ENGINE_DIR}/bin/godot.linuxbsd.editor.x86_64"
TEMPLATE_BIN="${ENGINE_DIR}/bin/godot.linuxbsd.template_release.x86_64"
BUILD_STAGE="checking custom Godot build outputs"
printf '\nBuild stage: %s\n' "${BUILD_STAGE}"
for binary in "${EDITOR_BIN}" "${TEMPLATE_BIN}"; do
	if [[ ! -x "${binary}" ]]; then
		echo "Expected build output not found or not executable: ${binary}" >&2
		exit 1
	fi
done

# Verify the custom module, import assets without a display, then exercise the bundled world/save path.
BUILD_STAGE="verifying Voxel Tools module registration"
printf '\nBuild stage: %s\n' "${BUILD_STAGE}"
"${EDITOR_BIN}" --headless --path "${REPO_ROOT}" --script res://scripts/verify_voxel_module.gd
BUILD_STAGE="importing project resources and registering script classes"
printf '\nBuild stage: %s\n' "${BUILD_STAGE}"
"${EDITOR_BIN}" --headless --editor --path "${REPO_ROOT}" --import --verbose
BUILD_STAGE="running demo-world smoke test"
printf '\nBuild stage: %s\n' "${BUILD_STAGE}"
"${EDITOR_BIN}" --headless --path "${REPO_ROOT}" --script res://scripts/smoke_test_demo_entry.gd
BUILD_STAGE="running imported-navigation seam smoke test"
printf '\nBuild stage: %s\n' "${BUILD_STAGE}"
"${EDITOR_BIN}" --headless --path "${REPO_ROOT}" --script res://scripts/smoke_test_imported_navigation.gd

BUILD_STAGE="completed successfully"
printf '\nBuild stage: %s\n' "${BUILD_STAGE}"
printf '\nCustom editor: %s\nRelease template: %s\n' "${EDITOR_BIN}" "${TEMPLATE_BIN}"
