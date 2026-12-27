#!/bin/bash
#
# Builds the MEGA SDK (Vendor/mega-sdk) for macOS arm64 as static libraries that a
# plain `swiftc` link can consume, plus the Objective-C++ bindings and a Clang
# module map so Swift can `import MEGASdk`.
#
# Adapted from Dash (projects/dash/scripts/build-mega-sdk.sh @ 17e5ec30, same owner),
# which in turn copies meganz/iOS `scripts/build-sdk-libs.sh`. Differences from Dash:
#   - ONE macOS arm64 slice (triplet arm64-osx-mega, selected by the SDK's own
#     cmake/modules/vcpkg_management.cmake) instead of two iOS slices;
#   - the SDK's `mega` configure preset is HIDDEN (cmake refuses `--preset mega`),
#     so its single cache variable (ENABLE_MEDIA_FILE_METADATA=ON) is passed explicitly;
#   - the iOS option set is forced (the macOS defaults enable sync, FreeImage, FFmpeg,
#     PDFium, readline) because ENABLE_CHAT / USE_LIBUV change the vtables in megaapi.h;
#   - bindings/ios/*.mm are compiled here with clang++ into libmegabindings.a (Dash lets
#     SwiftPM do it); a module map is written for swiftc;
#   - output is cached under ~/Library/Caches/lusko-mega-sdk, never Dash's directory.
#     The vcpkg checkout is the only thing cloned from Dash's (objects copied, no write
#     to Dash's tree); vcpkg's content-addressed binary archive is shared.
#
# Output (cached by SDK commit):
#   ${LUSKO_MEGA_SDK_CACHE:-~/Library/Caches/lusko-mega-sdk}/<sdk-sha>-m<patches>-r<recipe>/macos-arm64/
#     lib/{libSDKlib.a,libmegathirdparty.a,libmegabindings.a}
#     include/  (vcpkg headers)          modules/MEGASdk/{module.modulemap,*.h}
#     licenses/ (vcpkg share/*/copyright) BUILD-INFO.txt  .complete
# and Vendor/build-macos is symlinked to it (gitignored).
#
# Usage: Tools/build-mega-sdk-macos.sh [--force] [--jobs N] [--bindings-only] [--cached-only]
#   --cached-only    link an existing cached build into Vendor/build-macos, or exit 1; never clones
#                    or builds (build.sh uses this, so a plain ./build.sh never starts a 4-minute SDK build)
#   --force          rebuild even if the cache for this SDK commit is complete
#   --bindings-only  recompile only the bindings + module map from an existing SDK build

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SDK_SRC="${REPO_ROOT}/Vendor/mega-sdk"
# The SDK commit Lusko links. The public source export has no submodule, so it is named here too.
SDK_URL="${LUSKO_MEGA_SDK_URL:-https://github.com/meganz/sdk.git}"
SDK_COMMIT="${LUSKO_MEGA_SDK_COMMIT:-1e3d0604209e0de53236a4312d485f672c4a8082}"

FORCE=false
BINDINGS_ONLY=false
CACHED_ONLY=false
CORES="$(sysctl -n hw.ncpu)"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --force) FORCE=true; shift ;;
    --cached-only) CACHED_ONLY=true; shift ;;   # link an existing cached build, or exit 1; never fetches or builds
    --bindings-only) BINDINGS_ONLY=true; shift ;;
    --jobs) CORES="$2"; shift 2 ;;
    -h|--help) sed -n '2,33p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

log() { printf '\033[1;32m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

[[ "$(uname -s)-$(uname -m)" == "Darwin-arm64" ]] || die "macOS arm64 host required"
[[ -f "${SDK_SRC}/CMakeLists.txt" ]] || {
  [[ "${CACHED_ONLY}" == true ]] && exit 1
  if [[ -n "$(git -C "${REPO_ROOT}" ls-files -s Vendor/mega-sdk 2>/dev/null | grep '^160000' || true)" ]]; then
    log "Initialising submodule Vendor/mega-sdk"
    git -C "${REPO_ROOT}" submodule update --init Vendor/mega-sdk
  else
    log "Fetching the MEGA SDK at ${SDK_COMMIT}"
    git clone --no-checkout "${SDK_URL}" "${SDK_SRC}"
    git -C "${SDK_SRC}" -c advice.detachedHead=false checkout -q "${SDK_COMMIT}"
  fi
}
# A submodule bump that forgets the line above would publish source that builds a different SDK.
GITLINK="$(git -C "${REPO_ROOT}" ls-files -s Vendor/mega-sdk 2>/dev/null | awk '$1 == "160000" {print $2}')"
[[ -z "${GITLINK}" || "${GITLINK}" == "${SDK_COMMIT}" || -n "${LUSKO_MEGA_SDK_COMMIT:-}" ]] \
  || die "Vendor/mega-sdk is pinned at ${GITLINK} but SDK_COMMIT says ${SDK_COMMIT}"
for tool in cmake ninja libtool git pkg-config automake autoconf clang++; do
  command -v "${tool}" >/dev/null || die "missing tool: ${tool} (brew install cmake ninja automake autoconf autoconf-archive libtool pkg-config)"
done
brew list autoconf-archive >/dev/null 2>&1 || die "missing brew formula: autoconf-archive"

SDK_SHA="$(git -C "${SDK_SRC}" rev-parse HEAD)"
SDK_DESC="$(git -C "${SDK_SRC}" describe --tags --always 2>/dev/null || echo "${SDK_SHA}")"
VCPKG_BASELINE="$(sed -n 's/.*"builtin-baseline": *"\([0-9a-f]*\)".*/\1/p' "${SDK_SRC}/vcpkg.json")"
[[ -n "${VCPKG_BASELINE}" ]] || die "could not read builtin-baseline from vcpkg.json"

# SDK patches Lusko carries (WP-H M4): Tools/mega-sdk-patches/*.patch, applied in name order to the
# submodule for the length of the build and reverted on exit. The patch set is part of the cache key,
# so a patched build never shares a directory with an unpatched one (another worktree's cache stays valid).
PATCH_DIR="${REPO_ROOT}/Tools/mega-sdk-patches"
PATCHES=()
if [[ -d "${PATCH_DIR}" ]]; then
  while IFS= read -r f; do PATCHES+=("$f"); done < <(find "${PATCH_DIR}" -name '*.patch' | sort)
fi
PATCH_TAG=""
if [[ ${#PATCHES[@]} -gt 0 ]]; then
  PATCH_TAG="-m$(cat "${PATCHES[@]}" | shasum -a 256 | cut -c1-8)"
fi

CACHE_ROOT="${LUSKO_MEGA_SDK_CACHE:-${HOME}/Library/Caches/lusko-mega-sdk}"
VCPKG_DIR="${CACHE_ROOT}/vcpkg"
DASH_VCPKG="${HOME}/Library/Caches/dash-mega-sdk/vcpkg"   # read-only reference for the clone
# Bump when the build recipe (flags, packaging) changes so cached output is rebuilt.
# 2 (WP-H M2): Tools/mega-webdav/MEGASdk+LuskoWebDav.mm joins libmegabindings.a and its header joins the module.
# 3 (WP-H M4): the SDK is built with Tools/mega-sdk-patches (WebDAV DELETE goes to the Rubbish Bin); the patch set
#   is in the cache directory name.
# 5: source and cache paths are mapped out of the objects (__FILE__ put the builder's home folder in the shipped app).
#   The recipe is in the cache directory name too, so checkouts still on an older recipe keep their build.
RECIPE_VERSION=5
OUT_DIR="${CACHE_ROOT}/${SDK_SHA}${PATCH_TAG}-r${RECIPE_VERSION}/macos-arm64"
WORK_DIR="${CACHE_ROOT}/work/${SDK_SHA}${PATCH_TAG}-r${RECIPE_VERSION}"
STAMP="${OUT_DIR}/.complete"
PREFIX_MAP="-ffile-prefix-map=${SDK_SRC}=mega-sdk -ffile-prefix-map=${CACHE_ROOT}=mega-build"
LUSKO_WEBDAV_DIR="${REPO_ROOT}/Tools/mega-webdav"
DEPLOYMENT_TARGET=14.0     # Lusko targets macOS 14 (build.sh)
TRIPLET=arm64-osx-mega
BUILD_DIR="${WORK_DIR}/BUILD_ARM64_macos"

link_into_worktree() {
  mkdir -p "${REPO_ROOT}/Vendor"
  rm -rf "${REPO_ROOT}/Vendor/build-macos"
  ln -s "${OUT_DIR}" "${REPO_ROOT}/Vendor/build-macos"
  log "Vendor/build-macos -> ${OUT_DIR}"
}

if [[ -f "${STAMP}" && "$(cat "${STAMP}")" == "${RECIPE_VERSION}" && "${FORCE}" == false && "${BINDINGS_ONLY}" == false ]]; then
  log "Cached build for SDK ${SDK_DESC} (${SDK_SHA}) found"
  link_into_worktree
  exit 0
fi

[[ "${CACHED_ONLY}" == true ]] && exit 1   # no cached build for this SDK + recipe; do not build behind the caller's back

START=$(date +%s)
mkdir -p "${CACHE_ROOT}" "${WORK_DIR}"

compile_bindings() {
  # Compiles bindings/ios/*.mm like Dash's SwiftPM target MEGASdk: ARC, C++17,
  # ENABLE_CHAT + HAVE_LIBUV (must match the SDK build), private headers visible.
  local stage="$1"
  local objdir="${WORK_DIR}/bindings-obj"
  rm -rf "${objdir}"; mkdir -p "${objdir}" "${stage}/lib" "${stage}/modules/MEGASdk"
  log "Compiling bindings ($(find "${SDK_SRC}/bindings/ios" -name "*.mm" -not -path "*/3rdparty/*" | wc -l | tr -d ' ') .mm files)"
  local files=()
  while IFS= read -r f; do files+=("$f"); done < <(find "${SDK_SRC}/bindings/ios" -name "*.mm" -not -path "*/3rdparty/*" | sort)
  # Lusko's own category on MEGASdk (WP-H M2): same flags, same archive.
  files+=("${LUSKO_WEBDAV_DIR}/MEGASdk+LuskoWebDav.mm")
  printf '%s\n' "${files[@]}" | xargs -P "${CORES}" -I{} sh -c '
    f="$1"; o="$2/$(basename "$f" .mm).o"
    clang++ -std=c++17 -fobjc-arc -fmodules -arch arm64 -mmacosx-version-min='"${DEPLOYMENT_TARGET}"' -O2 -g0 '"${PREFIX_MAP}"' \
      -DENABLE_CHAT -DHAVE_LIBUV -Wno-deprecated-declarations -Wno-nullability-completeness \
      -I"'"${SDK_SRC}"'/bindings/ios/include" -I"'"${SDK_SRC}"'/bindings/ios/Private" \
      -I"'"${SDK_SRC}"'/include" -I"'"${SDK_SRC}"'/bindings/ios" \
      -I"'"${BUILD_DIR}"'/vcpkg_installed/'"${TRIPLET}"'/include" \
      -I"'"${BUILD_DIR}"'" -I"'"${BUILD_DIR}"'/include" \
      -c "$f" -o "$o"' _ {} "${objdir}"
  rm -f "${stage}/lib/libmegabindings.a"
  libtool -static -o "${stage}/lib/libmegabindings.a" "${objdir}"/*.o
  # Module map: umbrella header MEGASdk.h, public headers copied beside it.
  cp "${SDK_SRC}"/bindings/ios/include/*.h "${stage}/modules/MEGASdk/"
  cp "${LUSKO_WEBDAV_DIR}/MEGASdk+LuskoWebDav.h" "${stage}/modules/MEGASdk/"
  cat > "${stage}/modules/MEGASdk/module.modulemap" <<'EOF'
module MEGASdk {
    umbrella header "MEGASdk.h"
    header "MEGASdk+LuskoWebDav.h"
    export *
}
EOF
}

if [[ "${BINDINGS_ONLY}" == true ]]; then
  [[ -f "${STAMP}" ]] || die "no completed SDK build to reuse"
  compile_bindings "${OUT_DIR}"
  # The stamp follows the recipe, or --cached-only keeps refusing this cache and a plain build drops MEGA (WP-H M2).
  echo "${RECIPE_VERSION}" > "${STAMP}"
  sed -i '' "s/^recipe_version=.*/recipe_version=${RECIPE_VERSION}/" "${OUT_DIR}/BUILD-INFO.txt"
  link_into_worktree
  exit 0
fi

# --- vcpkg (own checkout; Dash's is used only as an object reference) ---------

log "vcpkg at baseline ${VCPKG_BASELINE}"
if [[ ! -d "${VCPKG_DIR}/.git" ]]; then
  if [[ -d "${DASH_VCPKG}/.git" ]]; then
    git clone --reference "${DASH_VCPKG}" --dissociate https://github.com/microsoft/vcpkg.git "${VCPKG_DIR}"
  else
    git clone https://github.com/microsoft/vcpkg.git "${VCPKG_DIR}"
  fi
fi
if ! git -C "${VCPKG_DIR}" cat-file -e "${VCPKG_BASELINE}^{commit}" 2>/dev/null; then
  git -C "${VCPKG_DIR}" fetch origin
fi
git -C "${VCPKG_DIR}" -c advice.detachedHead=false checkout -q "${VCPKG_BASELINE}"
if [[ ! -x "${VCPKG_DIR}/vcpkg" ]]; then
  (cd "${VCPKG_DIR}" && ./bootstrap-vcpkg.sh -disableMetrics)
fi

# --- SDKlib -------------------------------------------------------------------

APPLIED_PATCHES=()
revert_patches() {
  local i
  for ((i=${#APPLIED_PATCHES[@]}-1; i>=0; i--)); do
    git -C "${SDK_SRC}" apply -R "${APPLIED_PATCHES[$i]}" || log "WARNING: could not revert ${APPLIED_PATCHES[$i]##*/}; run: git -C Vendor/mega-sdk checkout -- ."
  done
  APPLIED_PATCHES=()
}
if [[ ${#PATCHES[@]} -gt 0 ]]; then
  [[ -z "$(git -C "${SDK_SRC}" status --porcelain --untracked-files=no)" ]] || die "Vendor/mega-sdk has local changes; refusing to patch it"
  trap revert_patches EXIT
  for patch in "${PATCHES[@]}"; do
    git -C "${SDK_SRC}" apply --check "${patch}" || die "SDK patch does not apply: ${patch##*/}"
    git -C "${SDK_SRC}" apply "${patch}"
    APPLIED_PATCHES+=("${patch}")
    log "Applied SDK patch ${patch##*/}"
  done
fi

log "Configuring ${BUILD_DIR##*/}"
(cd "${SDK_SRC}" && cmake -S "${SDK_SRC}" -B "${BUILD_DIR}" -G "Unix Makefiles" \
  -DVCPKG_ROOT="${VCPKG_DIR}" \
  -DENABLE_MEDIA_FILE_METADATA=ON \
  -DENABLE_SYNC=OFF -DUSE_FREEIMAGE=OFF -DUSE_FFMPEG=OFF -DUSE_PDFIUM=OFF -DUSE_READLINE=OFF \
  -DUSE_LIBUV=ON -DENABLE_CHAT=ON \
  -DENABLE_SDKLIB_EXAMPLES=OFF -DENABLE_SDKLIB_TESTS=OFF \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET}" \
  -DCMAKE_C_FLAGS="${PREFIX_MAP}" -DCMAKE_CXX_FLAGS="${PREFIX_MAP}" \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo)
log "Building SDKlib"
cmake --build "${BUILD_DIR}" --target SDKlib -j"${CORES}"

# --- Package ------------------------------------------------------------------

grep -q "^VCPKG_TARGET_TRIPLET:.*=${TRIPLET}$" "${BUILD_DIR}/CMakeCache.txt" || log "WARNING: triplet in CMakeCache is not ${TRIPLET}"
VCPKG_INST="${BUILD_DIR}/vcpkg_installed/${TRIPLET}"
[[ -d "${VCPKG_INST}/lib" ]] || die "vcpkg_installed/${TRIPLET} missing"

NEW_OUT="${OUT_DIR}.tmp"
rm -rf "${NEW_OUT}"; mkdir -p "${NEW_OUT}/lib" "${NEW_OUT}/licenses"

SDKLIB="$(find "${BUILD_DIR}" -name 'libSDKlib.a' -not -path '*/vcpkg_installed/*' | head -1)"
[[ -n "${SDKLIB}" ]] || die "libSDKlib.a not found"
cp "${SDKLIB}" "${NEW_OUT}/lib/libSDKlib.a"
if LC_ALL=C grep -qF "${HOME}/" "${NEW_OUT}/lib/libSDKlib.a"; then
  die "libSDKlib.a still contains ${HOME} (see PREFIX_MAP)"
fi

libs=()
# LUSKO: libsqlite3.a is NOT merged. The app links macOS's own libsqlite3 (-lsqlite3), which has FTS5; a second copy
# inside libmegathirdparty.a wins symbol resolution (the executable's definitions beat the dylib's) and the Organizer
# index then fails with "no such module: fts5". The SDK talks to SQLite through the public C API, so the system copy serves it.
while IFS= read -r f; do libs+=("$f"); done < <(find "${VCPKG_INST}/lib" -maxdepth 1 -name '*.a' ! -type l ! -name 'libsqlite3*.a' | sort)
[[ ${#libs[@]} -gt 0 ]] || die "no static libs in ${VCPKG_INST}/lib"
log "Merging ${#libs[@]} third-party libs -> libmegathirdparty.a"
printf '    %s\n' "${libs[@]##*/}"
libtool -static -no_warning_for_no_symbols -o "${NEW_OUT}/lib/libmegathirdparty.a" "${libs[@]}"

cp -R "${VCPKG_INST}/include" "${NEW_OUT}/include"
for d in "${VCPKG_INST}"/share/*/; do
  [[ -f "${d}copyright" ]] && cp "${d}copyright" "${NEW_OUT}/licenses/$(basename "${d}").copyright"
done
cp "${SDK_SRC}/LICENSE" "${NEW_OUT}/licenses/mega-sdk.LICENSE"

compile_bindings "${NEW_OUT}"

ELAPSED=$(( $(date +%s) - START ))
{
  echo "sdk_commit=${SDK_SHA}"
  echo "sdk_describe=${SDK_DESC}"
  echo "vcpkg_baseline=${VCPKG_BASELINE}"
  echo "triplet=${TRIPLET}"
  echo "options=ENABLE_CHAT=ON USE_LIBUV=ON ENABLE_SYNC=OFF USE_FREEIMAGE=OFF USE_FFMPEG=OFF USE_PDFIUM=OFF USE_READLINE=OFF ENABLE_MEDIA_FILE_METADATA=ON"
  echo "build_type=RelWithDebInfo"
  echo "deployment_target=${DEPLOYMENT_TARGET}"
  echo "recipe_version=${RECIPE_VERSION}"
  echo "sdk_patches=${PATCH_TAG:-none}"
  echo "xcode=$(xcodebuild -version 2>/dev/null | tr '\n' ' ')"
  echo "built_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "build_seconds=${ELAPSED}"
} > "${NEW_OUT}/BUILD-INFO.txt"
echo "${RECIPE_VERSION}" > "${NEW_OUT}/.complete"

rm -rf "${OUT_DIR}"
mv "${NEW_OUT}" "${OUT_DIR}"
log "Build complete in ${ELAPSED}s"
du -sh "${OUT_DIR}"/lib/*
link_into_worktree
