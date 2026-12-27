#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Solar-io
#
# Share Files end to end: the SHIPPED engine, supervisor, rc socket transport and short-link client, the bundled
# lusko-rclone, a local S3 server (`rclone serve s3`) and a stub link server. Everything is throwaway: its own
# HOME, config, passphrase and data under one temporary folder. No real account and no ~/.config/rclone.
#
#   Tests/LuskoShareIntegration.sh
#
# Needs: a built helper (Vendor/build-rclone/lusko-rclone, or LUSKO_HELPER=<path>), an rclone that has `serve s3`
# (brew install rclone, or LUSKO_SERVER_RCLONE=<path>), python3. LUSKO_BUILD=<wrapper> queues the build behind others.
# With bun and a lusko-links checkout (LUSKO_LINKS_DIR=), the real link service is checked too.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HELPER="${LUSKO_HELPER:-$ROOT/Vendor/build-rclone/lusko-rclone}"
SERVER_RCLONE="${LUSKO_SERVER_RCLONE:-$(command -v rclone || true)}"
[[ -x "$HELPER" ]] || { echo "no helper at $HELPER (Tools/lusko-build-rclone.sh, or LUSKO_HELPER=)" >&2; exit 2; }
[[ -x "$SERVER_RCLONE" ]] || { echo "no rclone to serve S3 with (LUSKO_SERVER_RCLONE=)" >&2; exit 2; }

# Short: the rc socket path must fit sockaddr_un.
WORK="$(mktemp -d /tmp/lshare.XXXXXX)"
PIDS=()
cleanup() {
    /sbin/umount -f "$WORK/mnt" 2>/dev/null || true
    pkill -f "serve webdav $WORK/" 2>/dev/null || true
    for pid in ${PIDS[@]+"${PIDS[@]}"}; do kill "$pid" 2>/dev/null || true; done
    rm -rf "$WORK"
}
trap cleanup EXIT
mkdir -p "$WORK/s3/box" "$WORK/h" "$WORK/serverhome"

free_port() { python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])'; }
S3_PORT="$(free_port)"; LINK_PORT="$(free_port)"

# The real link service too, when its checkout is there. It only runs from there; its data goes to $WORK.
LINKS_REPO="${LUSKO_LINKS_DIR:-$ROOT/../lusko-links}"
REAL_LINKS=""
if [[ -f "$LINKS_REPO/src/main.ts" ]] && command -v bun >/dev/null; then
    REAL_PORT="$(free_port)"
    REAL_LINKS="http://127.0.0.1:$REAL_PORT/s"
    (cd "$LINKS_REPO" && LINKS_PORT="$REAL_PORT" LINKS_DATA_DIR="$WORK/links-data" \
        LINKS_TEST_ALLOW_ORIGINS="http://127.0.0.1:$S3_PORT" exec bun run src/main.ts serve) >"$WORK/links.log" 2>&1 &
    PIDS+=($!)
fi

env -i HOME="$WORK/serverhome" PATH=/usr/bin:/bin "$SERVER_RCLONE" serve s3 "$WORK/s3" --config "$WORK/serverhome/none.conf" \
    --addr "127.0.0.1:$S3_PORT" --auth-key testkey,testsecret --dir-cache-time 0 >"$WORK/s3.log" 2>&1 &
PIDS+=($!)

cat > "$WORK/links.py" <<'PY'
import http.server, json, secrets, sys
links = {}
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def answer(self, status, body=b"", headers={}):
        self.send_response(status)
        for k, v in headers.items(): self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        code, key = secrets.token_hex(4), secrets.token_hex(16)
        links[code] = (data["url"], key)
        self.answer(201, json.dumps({"code": code, "deleteKey": key, "expiresAt": data["expiresAt"],
            "shortUrl": "http://127.0.0.1:%s/s/%s" % (sys.argv[1], code)}).encode())
    def do_GET(self):
        entry = links.get(self.path[3:])
        self.answer(302, headers={"Location": entry[0]}) if entry else self.answer(404)
    def do_DELETE(self):
        code = self.path[3:]
        if code in links and self.headers["Authorization"] != "Bearer " + links[code][1]: return self.answer(404)
        links.pop(code, None)
        self.answer(204)
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
PY
python3 -I "$WORK/links.py" "$LINK_PORT" >"$WORK/links-stub.log" 2>&1 &
PIDS+=($!)

# The check itself is Tests/LuskoShareIntegrationTests.swift, in the unit-test binary.
cd "$ROOT"
LUSKO_SHARE_IT="$WORK|$HELPER|$S3_PORT|$LINK_PORT|$REAL_LINKS|$SERVER_RCLONE|$(free_port)|$(free_port)" \
    "${LUSKO_BUILD:-env}" ./build.sh --test-suite=lusko-share-integration
