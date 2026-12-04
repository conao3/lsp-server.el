"""Exercise the public launcher with unmodified wire-format LSP packets."""

import json
import os
from pathlib import Path
import select
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]


def frame(body, extra_headers=b""):
    return f"content-length: {len(body)}\r\n".encode() + extra_headers + b"\r\n" + body


def request(method, request_id=None, params=None):
    obj = {"jsonrpc": "2.0", "method": method}
    if request_id is not None:
        obj["id"] = request_id
    if params is not None:
        obj["params"] = params
    return frame(json.dumps(obj, indent=2, ensure_ascii=False).encode())


class StdioTest(unittest.TestCase):
    def setUp(self):
        self.server = subprocess.Popen(
            [str(ROOT / "bin/lsp-server-stdio"), os.environ.get("EMACS", "emacs"),
             "-Q", "--batch", "-L", str(ROOT), "-l", str(ROOT / "maint/echo-server.el"),
             "-f", "lsp-server-echo-main"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0,
        )
        self.addCleanup(self.stop_server)

    def stop_server(self):
        with self.server:
            if self.server.poll() is None:
                self.server.terminate()
                try:
                    self.server.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    self.server.kill()

    def send(self, packet):
        remaining = memoryview(packet)
        while remaining:
            remaining = remaining[self.server.stdin.write(remaining):]

    def receive(self):
        stream = self.server.stdout
        self.assertTrue(select.select([stream], [], [], 5)[0], "no response")
        length = int(stream.readline().split(b":")[1])
        self.assertEqual(stream.readline(), b"\r\n")
        body = bytearray()
        while len(body) < length:
            self.assertTrue(select.select([stream], [], [], 5)[0], "short response")
            chunk = stream.read(length - len(body))
            self.assertTrue(chunk, "unexpected EOF")
            body.extend(chunk)
        return json.loads(body)

    def test_session(self):
        self.send(request("$/echo", 0))
        self.assertEqual(self.receive()["error"]["code"], -32002)

        self.send(request("initialize", "init", {"capabilities": {}}))
        self.assertEqual(self.receive()["result"]["capabilities"], {})

        data = {"text": "日本語🌱\n", "false": False, "null": None, "items": []}
        # Two successive requests with no newline after the first body.
        message = {"jsonrpc": "2.0", "id": "🌱", "method": "$/echo", "params": data}
        first = frame(json.dumps(message, ensure_ascii=False).encode(),
                      b"Content-Type: application/vscode-jsonrpc; charset=utf-8\r\n")
        self.send(first + request("missing", 2))
        reply = self.receive()
        self.assertEqual(reply["id"], "🌱")
        self.assertEqual(reply["result"], data)
        self.assertEqual(self.receive()["error"]["code"], -32601)

        self.send(frame(b"{") + frame(b'{"invalid":"\xff"}') + request("$/fail", 3))
        self.assertEqual(self.receive()["error"]["code"], -32700)
        self.assertEqual(self.receive()["error"]["code"], -32700)
        self.assertEqual(self.receive()["error"]["code"], -32603)

        big = "🌱" * 262144
        self.send(request("$/echo", 4, {"text": big}))
        self.assertEqual(self.receive()["result"]["text"], big)

        self.send(request("shutdown", 5))
        self.assertIsNone(self.receive()["result"])
        self.send(request("$/echo", 6))
        self.assertEqual(self.receive()["error"]["code"], -32600)
        self.send(request("exit"))
        self.assertEqual(self.server.wait(timeout=5), 0)

    def test_parameter_structure(self):
        self.send(request("initialize", "bad", 42))
        reply = self.receive()
        self.assertEqual(reply["id"], "bad")
        self.assertEqual(reply["error"]["code"], -32602)
        self.send(request("initialize", "init", {}))
        self.assertIn("capabilities", self.receive()["result"])

        self.send(frame(b'{"jsonrpc":"2.0","method":"$/echo","id":0,"params":null}'))
        reply = self.receive()
        self.assertEqual(reply["id"], 0)
        self.assertEqual(reply["error"]["code"], -32602)

        self.send(request("$/notify", params=False) + request("$/notify", params=[1]))
        self.assertEqual(self.receive(), {
            "jsonrpc": "2.0", "method": "$/received", "params": [1],
        })
        self.send(request("$/echo", 1, []))
        self.assertEqual(self.receive()["result"], [])

    def test_exit_without_shutdown(self):
        self.send(request("exit"))
        self.assertEqual(self.server.wait(timeout=5), 1)

    def test_unusable_frame_terminates(self):
        self.send(b"Content-Length: 2\r\nContent-Length: 5\r\n\r\n{}")
        self.assertEqual(self.server.wait(timeout=5), 1)


if __name__ == "__main__":
    unittest.main()
