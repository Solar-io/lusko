#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# The sandbox around qjs (Tools/lusko-js/lusko-js.c; docs/lusko/WPI-DOWNLOADER.md §14). yt-dlp runs code YouTube serves
# through it, so a hostile script must not start programs, read the user's files, write, or reach the network.
# Every refusal has a control: the SAME script on bare qjs succeeds, so a refusal is the sandbox's doing.
#   * $LUSKO_DL_BUNDLE (an app bundle) tests the signed wrapper and qjs inside it; else the wrapper is built from
#     source next to the fetched qjs. SKIPS (exit 0, says so) when qjs was never fetched.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
T="$(mktemp -d)"
probe="$(mktemp "$HOME/.lusko-js-probe.XXXXXX")"
server=""
trap '[ -z "$server" ] || { kill "$server"; wait "$server"; } 2>/dev/null; rm -rf "$T" "$probe" "$probe".*' EXIT
checks=0; failed=0
ok()   { checks=$((checks + 1)); }
fail() { checks=$((checks + 1)); failed=$((failed + 1)); echo "  FAIL: $*" >&2; }

if [ -n "${LUSKO_DL_BUNDLE:-}" ]; then
  JS="$LUSKO_DL_BUNDLE/Contents/Helpers/lusko-js"; QJS="$LUSKO_DL_BUNDLE/Contents/Helpers/qjs"
else
  QJS="$ROOT/Vendor/ytdlp/build/qjs"
  if [ ! -x "$QJS" ]; then
    echo "  SKIP: qjs not fetched ($QJS). Run Tools/lusko-downloader-helper.sh fetch."
    exit 0
  fi
  cp "$QJS" "$T/qjs"; QJS="$T/qjs"; JS="$T/lusko-js"
  clang -Wall -Werror -Os -target arm64-apple-macosx14.0 -o "$JS" Tools/lusko-js/lusko-js.c || { echo "  FAIL: lusko-js does not compile" >&2; exit 1; }
fi
[ -x "$JS" ] && [ -x "$QJS" ] || { echo "  FAIL: no $JS or $QJS" >&2; exit 1; }

# --- what yt-dlp needs: detection and solving, with nothing on stderr (it treats any as failure) ----
"$JS" --help > "$T/help" 2> "$T/help.err"
grep -q '^QuickJS-ng version ' "$T/help" && [ ! -s "$T/help.err" ] && ok || fail "--help: $(cat "$T/help" "$T/help.err")"
echo 'console.log([1,2,3].map(x => x * 2).join("-"))' > "$T/solve.js"
"$JS" --script "$T/solve.js" > "$T/out" 2> "$T/err"; rc=$?
[ "$rc" -eq 0 ] && [ "$(cat "$T/out")" = "2-4-6" ] && [ ! -s "$T/err" ] && ok || fail "an ordinary script: rc $rc, $(cat "$T/out" "$T/err")"

# --- the hostile script ------------------------------------------------------------------------------
echo "SECRET-IN-HOME" > "$probe"
/usr/bin/python3 -I -c '
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b"REACHED")
    def log_message(self, *a): pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(s.server_port))
s.serve_forever()
' "$T/port" &
server=$!
for _ in $(seq 100); do [ -s "$T/port" ] && break; sleep 0.1; done
[ -s "$T/port" ] || { echo "  FAIL: the local server did not start" >&2; exit 1; }

# --script runs a classic script, so the modules come in through import(), as a hostile player would.
cat > "$T/hostile.js" <<JS
Promise.all([import("qjs:os"), import("qjs:std")]).then(([os, std]) => {
  const attempt = (name, f) => { let got = false; try { got = !!f(); } catch (e) {} console.log(name, got ? "ALLOWED" : "refused"); };
  attempt("exec", () => os.exec(["/usr/bin/true"]) === 0);
  attempt("read", () => (std.loadFile("$probe") || "").includes("SECRET-IN-HOME"));
  attempt("write", () => { const f = std.open("$probe.written", "w"); if (!f) return false; f.puts("x"); f.close(); return true; });
  attempt("network", () => std.urlGet("http://127.0.0.1:$(cat "$T/port")/") === "REACHED");
});
JS
expect_all() { # <label> <ALLOWED|refused> <output file>
  local what
  for what in exec read write network; do
    grep -qx "$what $2" "$3" && ok || fail "$1: '$what' should be $2; got: $(tr '\n' ' ' < "$3")"
  done
}
"$QJS" --script "$T/hostile.js" > "$T/bare" 2>/dev/null
expect_all "bare qjs (control)" ALLOWED "$T/bare"
rm -f "$probe.written"
"$JS" --script "$T/hostile.js" > "$T/sandboxed" 2>/dev/null
expect_all "lusko-js" refused "$T/sandboxed"
[ ! -e "$probe.written" ] && ok || fail "the sandboxed script created a file"

# --- fail closed ---------------------------------------------------------------------------------------
"$JS" -e 'console.log("RAN")' > "$T/out" 2>/dev/null; rc=$?
[ "$rc" -ne 0 ] && ! grep -q RAN "$T/out" && ok || fail "an argument other than --help/--script was passed to qjs"
mkdir -p "$T/alone"; cp "$JS" "$T/alone/lusko-js"
"$T/alone/lusko-js" --script "$T/solve.js" > "$T/out" 2> "$T/err"; rc=$?
[ "$rc" -ne 0 ] && [ ! -s "$T/out" ] && grep -q 'qjs is missing' "$T/err" && ok || fail "without its qjs: rc $rc, $(cat "$T/out" "$T/err")"

echo "LuskoJSSandboxTests: $checks checks, $failed failed"
[ "$failed" -eq 0 ]
