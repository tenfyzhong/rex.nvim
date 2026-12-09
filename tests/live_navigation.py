"""Opt-in acceptance test against installed Neovim and Rex configurations.

REX_EXECUTABLE=/path/to/rex python3 -m unittest discover -s tests -p 'live_*.py' -v
Creates and removes only its own Rex session. Requires the README setup.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest
from urllib.parse import unquote, urlsplit


def navigation_ready(expr):
    return expr('!empty(maparg("<C-h>", "n", 0, 1))') == "1"


def navigation_bindings(cli):
    bindings = {}
    for binding in json.loads(cli("keymap", "--json"))["bindings"]:
        if len(binding["keys"]) == 1 and not binding.get("mode"):
            bindings.setdefault(binding["keys"][0], binding)
    return bindings


class LiveNavigation(unittest.TestCase):
    def test_window_and_pane_navigation(self):
        rex = os.environ.get("REX_EXECUTABLE") or shutil.which("rex")
        if not rex:
            self.skipTest("Set REX_EXECUTABLE or install rex on PATH")
        nvim = shutil.which("nvim")
        root = str(Path(__file__).resolve().parents[1])

        def cli(*args):
            return subprocess.check_output([rex, *args], text=True)

        bindings = navigation_bindings(cli)

        with tempfile.TemporaryDirectory(prefix="rex-nvim-") as temp:
            socket = temp + "/nvim.sock"
            result = json.loads(cli("new", "rex-nvim-test", "--json", "-c", root,
                                    "--", nvim, "--listen", socket, "README.md"))
            session = result["session_id"]
            editor = result["initial_windows"][0]["block_ids"][0]
            try:
                def expr(value):
                    return subprocess.check_output(
                        [nvim, "--server", socket, "--remote-expr", value], text=True).strip()

                def wait_for(check):
                    for _ in range(100):
                        if check():
                            return
                        time.sleep(0.05)
                    self.fail("Timed out waiting for navigation")

                wait_for(lambda: Path(socket).exists())
                wait_for(lambda: navigation_ready(expr))
                pane = json.loads(cli("split", "-s", session, "-b", editor,
                                      "--split", "right", "--focus=false", "--json"))["block_ids"][0]

                def focus():
                    state = json.loads(cli("session", "inspect", session, "--json"))
                    return next(w["focused_block_id"] for w in state["windows"]
                                if w["window_id"] == state["active_window_id"])

                def key(letter):
                    binding = bindings["ctrl+" + letter]
                    cli("do", "-s", session, "--origin", "key", binding["action"],
                        "--args", json.dumps(binding["args"]))

                expr('execute("vsplit | wincmd h")')
                cli("focus", "-s", session, editor)
                key("l")
                wait_for(lambda: expr("winnr()") == "2")
                self.assertEqual(focus(), editor)
                key("l")
                wait_for(lambda: focus() == pane)
                key("h")
                wait_for(lambda: focus() == editor)
                key("h")
                wait_for(lambda: expr("winnr()") == "1")
                expr('execute("only | split | wincmd k")')
                key("j")
                wait_for(lambda: expr("winnr()") == "2")
                key("k")
                wait_for(lambda: expr("winnr()") == "1")
                expr('execute("wincmd j | terminal")')
                expr('execute("startinsert")')
                wait_for(lambda: expr("mode()") == "t")
                key("k")
                wait_for(lambda: expr("winnr()") == "1")
            finally:
                cli("kill", session)

    def test_remote_pane_navigation(self):
        remote_socket = os.environ.get("REX_TEST_REMOTE_SOCKET")
        rex = os.environ.get("REX_EXECUTABLE") or shutil.which("rex")
        if not (remote_socket and rex):
            self.skipTest("Set REX_TEST_REMOTE_SOCKET to a socket forwarded over SSH")

        from websockets.sync.client import unix_connect

        def local(*args):
            return subprocess.check_output([rex, *args], text=True, timeout=10)

        def remote(*args):
            return local("--autostart=false", "-S", "unix://" + remote_socket, *args)

        server = json.loads(local("whoami", "--json"))
        bindings = navigation_bindings(local)
        created = json.loads(remote("new", "rex-nvim-ssh-test", "--json"))
        session = created["session_id"]
        first = created["initial_windows"][0]["block_ids"][0]
        try:
            second = json.loads(remote("split", "-s", session, "-b", first,
                                       "--split", "right", "--focus=false", "--json"))["block_ids"][0]
            third = json.loads(remote("split", "-s", session, "-b", second,
                                      "--split", "below", "--focus=false", "--json"))["block_ids"][0]
            socket_path = unquote(urlsplit(server["endpoint"]).path)
            with unix_connect(socket_path, uri="ws://localhost/api/control",
                              subprotocols=["rex.control.v1"]) as control:
                control.send(json.dumps({"type": "hello", "api_revision": server["api_revision"]}))
                self.assertEqual(json.loads(control.recv(timeout=10))["type"], "welcome")

                def request(request_id, method, payload):
                    control.send(json.dumps({"type": "request", "id": request_id,
                                             "method": method, "payload": payload}))

                for key, source, target in (("l", first, second), ("j", second, third),
                                            ("k", third, second), ("h", second, first)):
                    shortcut = "ctrl+" + key
                    binding = bindings[shortcut]
                    if binding["action"] == "client.key.forward":
                        request(key, "client.key", {
                            "session_id": session, "block_id": source,
                            "key": {"key": "key_" + key, "mods": "ctrl", "consumed_mods": "",
                                    "text": "", "unshifted_codepoint": ord(key), "composing": False,
                                    "action": "press"},
                        })
                    else:
                        request(key, "client.action", {
                            "action": binding["action"], "args": binding.get("args"), "origin": "key",
                            "session_id": session, "block_id": source, "server": "ssh",
                            "servers": [{"name": "ssh", "id": "test-remote"}],
                        })
                    while True:
                        message = json.loads(control.recv(timeout=10))
                        if message["type"] == "response":
                            self.assertNotIn("error", message)
                            if message["id"] == key:
                                break
                        elif message["payload"]["type"] == "client_call_requested":
                            call = message["payload"]["payload"]
                            self.assertEqual(call["server"], "test-remote")
                            result = json.loads(remote("api", "call", call["method"],
                                                       json.dumps(call["args"])))
                            request(call["call_id"], "client.reply",
                                    {"call_id": call["call_id"], "result": result})

                    state = json.loads(remote("session", "inspect", session, "--json"))
                    self.assertEqual(state["windows"][0]["focused_block_id"], target)
        finally:
            remote("kill", session)
