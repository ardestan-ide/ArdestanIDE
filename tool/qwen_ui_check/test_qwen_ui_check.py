#!/usr/bin/env python3
"""Offline tests: parser, prompt, CLI mock/dry-run, mock Ollama HTTP server.

Run:  python3 -m unittest test_qwen_ui_check -v   (from this directory)
No GPU / real Ollama needed; the HTTP test binds an ephemeral localhost port.
"""
import base64
import json
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import qwen_ui_check as q  # noqa: E402

# 1x1 transparent PNG
PNG_1PX = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=")


def run_cli(*args):
    p = subprocess.run([sys.executable, str(HERE / "qwen_ui_check.py"), *args],
                       capture_output=True, text=True)
    return p.returncode, json.loads(p.stdout)


class HarnessTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.img = str(Path(self.tmp.name) / "shot.png")
        Path(self.img).write_bytes(PNG_1PX)
        self.checks = [{"id": "c1", "text": "toolbar visible"},
                       {"id": "c2", "text": "no error dialog"}]

    def tearDown(self):
        self.tmp.cleanup()

    def test_prompt_is_terse_and_numbered(self):
        prompt = q.build_prompt(self.checks)
        self.assertIn("c1: toolbar visible", prompt)
        self.assertLess(len(prompt), 300)

    def test_parse_pass_fail_and_missing(self):
        r = q.parse_reply('{"checks":[{"id":"c1","result":"PASS","note":"ok"},'
                          '{"id":"c2","result":"FAIL","note":"dialog"}]}', self.checks)
        self.assertEqual(r["verdict"], "FAIL")
        r = q.parse_reply('```json\n{"checks":[{"id":"c1","result":"pass"}]}\n```',
                          self.checks)
        self.assertEqual([c["result"] for c in r["checks"]], ["PASS", "FAIL"])
        self.assertEqual(r["checks"][1]["note"], "no verdict")

    def test_parse_garbage_raises(self):
        with self.assertRaises(ValueError):
            q.parse_reply("looks fine!", self.checks)

    def test_cli_dry_run_and_mocks(self):
        code, out = run_cli(self.img, "--check", "toolbar visible", "--dry-run")
        self.assertEqual((code, out["dry_run"], out["model"]),
                         (0, True, "qwen3-vl:8b-instruct"))
        self.assertNotIn("images", json.dumps(out))  # no b64 leaked
        code, out = run_cli(self.img, "--check", "a", "--check", "b", "--mock", "pass")
        self.assertEqual((code, out["verdict"]), (0, "PASS"))
        code, out = run_cli(self.img, "--check", "a", "--check", "b", "--mock", "fail")
        self.assertEqual((code, out["verdict"]), (1, "FAIL"))
        code, out = run_cli(self.img, "--check", "a", "--mock", "garbage")
        self.assertEqual((code, out["verdict"]), (2, "ERROR"))

    def test_cli_against_mock_ollama_server(self):
        seen = {}

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_POST(self):
                seen["path"] = self.path
                seen["body"] = json.loads(self.rfile.read(
                    int(self.headers["Content-Length"])))
                reply = json.dumps({"message": {"content": json.dumps(
                    {"checks": [{"id": "c1", "result": "PASS", "note": "seen"}]})}})
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(reply.encode())

        server = HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            code, out = run_cli(self.img, "--check", "toolbar visible",
                                "--host", f"http://127.0.0.1:{server.server_port}")
        finally:
            server.shutdown()
            server.server_close()
        self.assertEqual((code, out["verdict"]), (0, "PASS"))
        body = seen["body"]
        self.assertEqual(seen["path"], "/api/chat")
        self.assertEqual(body["model"], "qwen3-vl:8b-instruct")
        self.assertFalse(body["stream"])
        self.assertEqual(body["options"]["temperature"], 0)
        msg = body["messages"][0]
        self.assertIn("c1: toolbar visible", msg["content"])
        self.assertEqual(base64.b64decode(msg["images"][0]), PNG_1PX)


if __name__ == "__main__":
    unittest.main()
