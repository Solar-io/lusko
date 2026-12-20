#!/bin/bash
#
# WP-G G1b: writes the MEGA SDK and its third-party notices into the staged app
# (Contents/Resources/Licenses/MEGA-SDK-THIRD-PARTY.txt). The notices ship with the
# binary because the SDK (BSD-2-Clause) and its vcpkg dependencies require it.
#
#   Tools/lusko-mega-licenses.sh <Vendor/build-macos> <staged .app>
set -euo pipefail
SDK_DIR="${1:?usage: $0 <sdk build dir> <staged app>}"
STAGE="${2:?usage: $0 <sdk build dir> <staged app>}"
SRC="${SDK_DIR}/licenses"
[[ -d "${SRC}" ]] || { echo "✗ no licences in ${SRC}" >&2; exit 1; }
DEST="${STAGE}/Contents/Resources/Licenses"
mkdir -p "${DEST}"
{
  echo "Lusko links the MEGA SDK and the libraries below. Their notices follow."
  echo "The MEGA SDK source is the meganz/sdk repository on GitHub (BSD-2-Clause)."
  for f in "${SRC}"/*; do
    echo
    echo "================================================================================"
    echo "$(basename "${f}")"
    echo "================================================================================"
    cat "${f}"
  done
} > "${DEST}/MEGA-SDK-THIRD-PARTY.txt"
echo "✓ MEGA SDK notices: ${DEST}/MEGA-SDK-THIRD-PARTY.txt"
