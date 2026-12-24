#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Lusko
#
# Organizer: a fake AI server for tests and the live check. Python standard library only, loopback only,
# never contacts anything. It speaks the three HTTP dialects Organizer's providers use (OpenAI-compatible,
# Anthropic Messages, Gemini generateContent), so no real tokens and no network are spent.
#
#   python3 Tools/fake-ai-server.py [--port 0] [--reply '{"answer":"ok"}'] [--script answers.json]
#
# Prints "PORT <n>" on stdout (flushed) once it is listening. `GET /__requests` returns every request seen
# (method, path, headers, body, matched) as JSON, so a test can assert exactly what was sent.
#
# SCRIPTED ANSWERS (Filer proof kit, docs/lusko/WPN-FILER-REBUILD.md Slice 1). `--script` names a JSON list; each entry is
#   {"token": "ACME-INVOICE-7731", "reply": <string or JSON value>, "status": 200}
# A request whose body CONTAINS the token (anywhere: it is searched in the raw request text, so a token placed in a fixture
# file's content is found when that file's text is sent) is answered with that entry's reply instead of --reply. Entries are
# tried in order and the first match wins; a request that matches nothing gets --reply. "status" (default 200) lets a script make
# one file fail. The token that matched is recorded on the request as "matched" (null when none), and
# `GET /__matches` returns {token: count}, so a test can assert that a file's content really reached the provider.
#
# FILER DESCRIBE MODE (Slice 3). `--describe answers.json` makes the server read Filer's Describe request itself: every
# `<<<FILE nonce id="N">>>` block in the user message is a file, and the reply is {"files": [{id, description, fields, unreadable}]}
# with ONE answer per file. An entry is
#   {"token": "K&D-COUNTERTOPS", "description": "Invoice from K&D Countertops ...", "fields": {"kind": "invoice"},
#    "unreadable": false, "extra": {"action": "move", "destination": "/"}}
# and applies to the files whose block contains the token (first entry wins; `extra` keys are added to that file's answer as an
# OBEDIENT model would, so a test can show the app ignores them). A file that matches nothing is described as "A file called NAME.".
# Each recorded request gains "files" (id, name, matched token) and "images" (how many pictures it carried).
# FILER DECIDE MODE (Slice 4). A request whose user message holds "FILES to decide" is Filer's Decide request: every FILE block is answered
# `{id, outcome: "no_rule", rule: "", place: "", newFolder: "", name: "", sure: "unsure", why: "No rule covers it."}` (the file lands in Archive's
# proposal, never anywhere else), and the recorded request says "kind": "decide" (a Describe request says "describe"), so a test can count them apart.
# `--decide plan.json` (the screens' proof, Slice 4) answers Decide from a plan instead: a JSON object keyed by file name, each value
#   {"outcome": "rule", "rule": "f1", "place": "Finance › Invoices", "newFolder": "", "name": "2026-03 ACME.pdf", "sure": "sure", "why": "..."}
# `place` is a folder's LABEL as the request lists it, turned here into that request's key (`d7`), because keys change with the catalog.
# `"place": "!bad"` answers with a key that is not in the list, which is how a real row with a problem is made. A file the plan does not name gets the
# no_rule answer above. Describe answers can also be keyed by name: an entry with "name" instead of "token" is found at once, for thousands of files.
# `POST /__mode {"down": true}` makes completions answer 503 until `{"down": false}`; `{"delay_ms": 300}` slows each answer; `{"decide_down": true}`
# fails Decide alone, so a run can have every description in hand before the first row is decided.
# THUNK (Slice 5A). `POST /mcp` stands in for the Thunk connector: JSON-RPC, every call answered "ok" and recorded as "kind": "thunk". `{"thunk_down": true}` makes it answer 503.
# FILER DEEP READ AND ORGANIZE (Slices M2 to M4). `--bench plan.json` answers the new engine too: a request whose system text asks for "records" is a read, one
# whose user message holds "FILES to organize" is the organize pass, recorded as "kind": "read" and "organize". plan.json is
#   {"records": {name: {"record": "...", "date": "2026-07-22", "dateFrom": "...", "attention": ["..."], "unreadable": false}},
#    "files": {name: {"do": "place", "folder": "Home/Roof", "name": "New name.pdf", "why": "..."}}, "notes": {"summary": "...", "attention": ["..."]}}
# A file the plan does not name is read as "A file called NAME." and held. Tokens are counted from the text, so a run shows believable numbers. `POST /__plan` with
# {"files": {...}, "notes": {...}} changes the plan while the server runs, which is how a second run differs from the first.
#
# The MODEL NAME picks the behaviour, so one server covers every case:
#   bad-then-good   first answer is not JSON, later ones are the reply (the repair retry)
#   always-bad      every answer is prose, never JSON
#   status-429      HTTP 429 with Retry-After: 7
#   status-500      HTTP 500
#   echo-key        HTTP 401 whose body echoes the Authorization / x-api-key header (key redaction)
#   slow            waits 4 seconds before answering
#   redirect-307    HTTP 307 (also redirect-301, -302, -308) to --redirect URL; the target is never contacted by this server
#   leak-body       HTTP 400 whose body holds a distinctive sentence, to prove error bodies never reach the activity log
#   anything else   answers with --reply

import json
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from socketserver import TCPServer

REPLY = '{"answer":"ok"}'
SCRIPT = []
DESCRIBE = None
DESCRIBE_BY_NAME = {}
DECIDE_PLAN = {}
BENCH = None
MODE = {"down": False, "delay_ms": 0, "decide_down": False}
REDIRECT = ""
LEAK = "CONFIDENTIAL SENTENCE: the invoice for Alice Jones totals 1234 dollars."
SEEN = []
LOCK = threading.Lock()
COUNTS = {}


def scripted(raw):
    """The first script entry whose token appears in the raw request text, or None."""
    for entry in SCRIPT:
        if entry["token"] in raw:
            return entry
    return None


FILE_BLOCK = re.compile(r'<<<FILE ([0-9a-f]+) id="([^"]+)">>>(.*?)<<<END-FILE \1>>>', re.S)
FOLDER_LINE = re.compile(r'^(d\d+) \| (.+?)(?: \(does not exist yet\))?$', re.M)


def decide_answer(file_id, name, keys):
    """The plan's answer for one file, in the reply's shape, with its folder label turned into this request's key."""
    plan = DECIDE_PLAN.get(name)
    if plan is None:
        return {"id": file_id, "outcome": "no_rule", "rule": "", "place": "", "newFolder": "", "name": "", "sure": "unsure", "why": "No rule covers it."}
    place = plan.get("place", "")
    key = "d9999" if place == "!bad" else keys.get(place, "")
    return {"id": file_id, "outcome": plan.get("outcome", "rule"), "rule": plan.get("rule", ""), "place": key, "newFolder": plan.get("newFolder", ""),
            "name": plan.get("name", ""), "sure": plan.get("sure", "sure"), "why": plan.get("why", "")}


def bench_answer(kind, file_id, name):
    """What the scripted model says about one file, in the reply's shape for that pass."""
    if kind == "read":
        record = (BENCH["records"].get(name) or {})
        return {"id": file_id, "record": record.get("record", "A file called %s." % name), "date": record.get("date", ""), "dateFrom": record.get("dateFrom", ""),
                "attention": record.get("attention", []), "fields": {}, "unreadable": bool(record.get("unreadable", False))}
    plan = BENCH["files"].get(name)
    if plan is None:
        return {"id": file_id, "do": "hold", "why": "Nothing in the prompt says where this goes."}
    answer = {"id": file_id, "do": plan.get("do", "place"), "place": plan.get("place", "o1"), "folder": plan.get("folder", ""), "name": plan.get("name", ""), "why": plan.get("why", "")}
    answer.update(plan.get("extra", {}))
    return answer


def user_text_and_images(body):
    """The last message's text, and how many pictures it carried (OpenAI-style content parts)."""
    content = (body.get("messages") or [{}])[-1].get("content", "")
    if isinstance(content, str):
        return content, 0
    text = "".join(part.get("text", "") for part in content if isinstance(part, dict) and part.get("type") == "text")
    return text, sum(1 for part in content if isinstance(part, dict) and part.get("type") == "image_url")


def behaviour(model):
    with LOCK:
        COUNTS[model] = COUNTS.get(model, 0) + 1
        return COUNTS[model]


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def _send(self, status, body, extra=None):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        for key, value in (extra or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(data)

    def _record(self, body, matched=None, files=None, images=0, kind=None):
        with LOCK:
            SEEN.append({"method": self.command, "path": self.path, "headers": {k.lower(): v for k, v in self.headers.items()},
                         "body": body, "matched": matched, "files": files, "images": images, "kind": kind, "at": time.time()})

    def _describe(self, body):
        text, images = user_text_and_images(body)
        if BENCH is not None:
            system = json.dumps((body.get("messages") or [{}])[0].get("content", ""))
            kind = "organize" if "FILES to organize" in text else ("read" if "records" in system else None)
            if kind:
                return self._bench(body, kind, text, images)
        decide = "FILES to decide" in text
        keys = {label: key for key, label in FOLDER_LINE.findall(text)} if decide else {}
        files = []
        answers = []
        for match in FILE_BLOCK.finditer(text):
            file_id, block = match.group(2), match.group(3)
            name_match = re.search(r'name: "([^"]*)"', block)
            name = name_match.group(1) if name_match else file_id
            entry = DESCRIBE_BY_NAME.get(name) or next((e for e in DESCRIBE if "token" in e and e["token"] in block), None)
            files.append({"id": file_id, "name": name, "matched": entry.get("token", name) if entry else None})
            if decide:
                answers.append(decide_answer(file_id, name, keys))
                continue
            answer = {"id": file_id, "description": (entry or {}).get("description", "A file called %s." % name),
                      "fields": (entry or {}).get("fields", {"kind": "", "who": "", "date": "", "amount": ""}),
                      "unreadable": bool((entry or {}).get("unreadable", False))}
            answer.update((entry or {}).get("extra", {}))
            answers.append(answer)
        self._record(body, files[0]["matched"] if files else None, files, images, kind="decide" if decide else "describe")
        with LOCK:
            down, delay = MODE["down"] or (decide and MODE["decide_down"]), MODE["delay_ms"]
        if delay:
            time.sleep(delay / 1000.0)
        if down:
            return self._send(503, {"error": "the fake provider is down"})
        model = body.get("model", "fake-model")
        self._send(200, {"model": model, "choices": [{"message": {"role": "assistant", "content": json.dumps({"files": answers})}}],
                         "usage": {"prompt_tokens": 100 * max(1, len(answers)), "completion_tokens": 40 * max(1, len(answers))}})

    def _bench(self, body, kind, text, images):
        files, answers = [], []
        for match in FILE_BLOCK.finditer(text):
            file_id, block = match.group(2), match.group(3)
            found = re.search(r'name: "([^"]*)"', block)
            name = found.group(1) if found else file_id
            files.append({"id": file_id, "name": name, "matched": name})
            answers.append(bench_answer(kind, file_id, name))
        self._record(body, files[0]["matched"] if files else None, files, images, kind=kind)
        with LOCK:
            down, delay = MODE["down"], MODE["delay_ms"]
        if delay:
            time.sleep(delay / 1000.0)
        if down:
            return self._send(503, {"error": "the fake provider is down"})
        reply = {"records": answers} if kind == "read" else {"files": answers, "notes": BENCH.get("notes", {})}
        content = json.dumps(reply)
        self._send(200, {"model": body.get("model", "fake-model"), "choices": [{"message": {"role": "assistant", "content": content}}],
                         "usage": {"prompt_tokens": len(text) // 4 + 900 * images, "completion_tokens": len(content) // 4}})

    def do_GET(self):
        if self.path == "/__requests":   # the test harness reading the log is not itself a request under test
            with LOCK:
                return self._send(200, SEEN)
        if self.path == "/__matches":
            with LOCK:
                counts = {}
                for seen in SEEN:
                    if seen.get("matched"):
                        counts[seen["matched"]] = counts.get(seen["matched"], 0) + 1
                return self._send(200, counts)
        self._record(None)
        if self.path.startswith("/v1/models") and "anthropic-version" in {k.lower() for k in self.headers}:
            return self._send(200, {"data": [{"id": "claude-a"}, {"id": "claude-b"}]})
        if self.path.startswith("/v1/models"):
            return self._send(200, {"data": [{"id": "m-b"}, {"id": "m-a"}]})
        if self.path.startswith("/v1beta/models"):
            return self._send(200, {"models": [{"name": "models/gem-b"}, {"name": "models/gem-a"}]})
        self._send(404, {"error": "not found"})

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length else b""
        if self.path == "/__mode":
            with LOCK:
                MODE.update(json.loads(raw or b"{}"))
                return self._send(200, MODE)
        if self.path == "/__plan":     # more of the same, while a run is going: {"describe": [...], "decide": {...}}
            with LOCK:
                more = json.loads(raw or b"{}")
                DECIDE_PLAN.update(more.get("decide", {}))
                DESCRIBE_BY_NAME.update({e["name"]: e for e in more.get("describe", [])})
                if BENCH is not None:
                    BENCH["files"].update(more.get("files", {}))
                    BENCH["notes"] = more.get("notes", BENCH.get("notes", {}))
                return self._send(200, {"plan": len(DECIDE_PLAN)})
        try:
            body = json.loads(raw or b"{}")
        except ValueError:
            body = {"_unparsed": raw.decode("utf-8", "replace")}
        if self.path == "/mcp":
            self._record(body, kind="thunk")
            with LOCK:
                down = MODE.get("thunk_down", False)
            if down:
                return self._send(503, {"error": "the fake Thunk is down"})
            return self._send(200, {"jsonrpc": "2.0", "id": body.get("id"), "result": {"content": [{"type": "text", "text": "ok"}]}})
        if DESCRIBE is not None and self.path.endswith("/chat/completions"):
            return self._describe(body)
        entry = scripted(raw.decode("utf-8", "replace"))
        self._record(body, entry["token"] if entry else None)

        path = self.path
        if path.endswith("/chat/completions"):
            dialect, model = "openai", body.get("model", "")
        elif path.endswith("/v1/messages"):
            dialect, model = "anthropic", body.get("model", "")
        elif ":generateContent" in path:
            dialect, model = "gemini", path.split("/models/")[1].split(":")[0]
        else:
            return self._send(404, {"error": "not found"})

        n = behaviour(model)
        if model.startswith("redirect-"):
            return self._send(int(model.split("-")[1]), {"moved": True}, {"Location": REDIRECT})
        if model == "leak-body":
            return self._send(400, {"error": LEAK})
        if model == "status-429":
            return self._send(429, {"error": "slow down"}, {"Retry-After": "7"})
        if model == "status-500":
            return self._send(500, {"error": "boom"})
        if model == "echo-key":
            seen = self.headers.get("Authorization") or self.headers.get("x-api-key") or self.headers.get("x-goog-api-key") or ""
            return self._send(401, {"error": "bad credentials: " + seen})
        if model == "slow":
            time.sleep(4)
        text = REPLY
        if entry is not None:
            if entry.get("status", 200) != 200:
                return self._send(int(entry["status"]), {"error": "scripted failure for " + entry["token"]})
            reply = entry.get("reply", "")
            text = reply if isinstance(reply, str) else json.dumps(reply)
        if model == "always-bad" or (model == "bad-then-good" and n == 1):
            text = "Sure! " + LEAK

        if dialect == "openai":
            self._send(200, {"model": model, "choices": [{"message": {"role": "assistant", "content": text}}],
                             "usage": {"prompt_tokens": 11, "completion_tokens": 5}})
        elif dialect == "anthropic":
            self._send(200, {"model": model, "content": [{"type": "text", "text": text}], "usage": {"input_tokens": 11, "output_tokens": 5}})
        else:
            self._send(200, {"modelVersion": model, "candidates": [{"content": {"parts": [{"text": text}]}}],
                             "usageMetadata": {"promptTokenCount": 11, "candidatesTokenCount": 5}})


class Server(ThreadingHTTPServer):
    def server_bind(self):
        # HTTPServer reverse-resolves the bound address here, which takes 35 s on a
        # machine whose DNS does not answer for loopback.
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


def main():
    global REPLY, REDIRECT, SCRIPT, DESCRIBE, DESCRIBE_BY_NAME, DECIDE_PLAN, BENCH
    port = 0
    args = sys.argv[1:]
    while args:
        flag = args.pop(0)
        if flag == "--port":
            port = int(args.pop(0))
        elif flag == "--reply":
            REPLY = args.pop(0)
        elif flag == "--redirect":
            REDIRECT = args.pop(0)
        elif flag == "--describe":
            with open(args.pop(0)) as handle:
                DESCRIBE = json.load(handle)
            DESCRIBE_BY_NAME = {e["name"]: e for e in DESCRIBE if "name" in e}
        elif flag == "--bench":
            with open(args.pop(0)) as handle:
                BENCH = json.load(handle)
            DESCRIBE = DESCRIBE if DESCRIBE is not None else []
        elif flag == "--decide":
            with open(args.pop(0)) as handle:
                DECIDE_PLAN = json.load(handle)
        elif flag == "--script":
            with open(args.pop(0)) as handle:
                SCRIPT = json.load(handle)
            for entry in SCRIPT:
                if not isinstance(entry, dict) or not entry.get("token"):
                    sys.exit("--script: every entry needs a non-empty \"token\"")
    bind = "127.0.0.1"
    server = Server((bind, port), Handler)
    print("PORT %d" % server.server_address[1], flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
