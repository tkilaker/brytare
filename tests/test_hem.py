"""Runs the real `hem` command against the app's real socket code with a made-up home."""
import json, os, pathlib, plistlib, re, socket, stat, subprocess, sys, tempfile, datetime, unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CORE = sys.argv.pop()


class Hem(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.sock = os.path.join(cls.tmp.name, "Brytare", "hem.sock")
        cls.server = subprocess.Popen([CORE, "serve", cls.sock], stdout=subprocess.PIPE, text=True)
        assert cls.server.stdout.readline() == "ready\n"

    @classmethod
    def tearDownClass(cls):
        cls.server.kill(); cls.server.wait(); cls.server.stdout.close(); cls.tmp.cleanup()

    def hem(self, *args, **env):
        return subprocess.run([sys.executable, ROOT / "cli" / "hem", *args], capture_output=True, text=True,
                              env={**os.environ, "HEM_SOCKET": self.sock, "HEM_APP": "/nowhere/Brytare.app", **env})

    def raw(self, data):
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(10); s.connect(self.sock); s.sendall(data)
            out = b""
            while chunk := s.recv(65536): out += chunk
        return out

    def test_list_shows_everything_with_the_lock(self):
        r = self.hem("list")
        self.assertEqual(r.returncode, 0, r.stderr)
        rows = r.stdout.splitlines()
        self.assertEqual(len(rows), 11)
        self.assertRegex(r.stdout, r"Bedroom +Twin Lamp +light +off, 65% +controllable")
        self.assertNotIn("Globe E27", r.stdout)
        self.assertRegex(r.stdout, r"Hallway +Front Door +lock +lock-state locked +locked")
        self.assertRegex(r.stdout, r"Hallway +Alarm +alarm, switch .* locked")
        self.assertRegex(r.stdout, r"Café +Ceiling Lamp +light +on, 40% +controllable")
        self.assertRegex(r.stdout, r"Café +Radiator +thermostat .*20.5°C.* locked")
        self.assertIn("no contact", r.stdout)

    def test_names_cannot_steer_the_terminal(self):
        self.assertNotIn("\x1b", self.hem("list").stdout)

    def test_filters_and_json(self):
        items = json.loads(self.hem("list", "--room", "CAFÉ", "--kind", "light", "--json").stdout)
        self.assertEqual([(a["name"], a["room"]) for a in items], [("Ceiling Lamp", "Café")])
        self.assertEqual(self.hem("list", "--room", "Attic").returncode, 3)

    def test_get_needs_one_match(self):
        r = self.hem("get", "ceiling lamp")
        self.assertEqual(r.returncode, 3); self.assertIn("--room", r.stderr)
        r = self.hem("get", "Front Door")
        self.assertEqual(r.returncode, 0); self.assertNotIn("yes", r.stdout)
        r = self.hem("get", "Ceiling Lamp", "--room", "Café", "--json")
        self.assertTrue(all(v["settable"] for p in json.loads(r.stdout)["parts"] for v in p["values"]))
        r = self.hem("get", "lamp")
        self.assertEqual(r.returncode, 3); self.assertIn("Ceiling Lamp (Café)", r.stderr)

    def test_nothing_on_a_locked_thing_is_settable(self):
        for a in json.loads(self.hem("list", "--json").stdout):
            if a["protection"] != "controllable":
                self.assertFalse([v for p in a["parts"] for v in p["values"] if v["settable"]], a["name"])

    def test_scenes_rooms_automations_status(self):
        out = self.hem("scenes").stdout
        self.assertRegex(out, r"Good Night +3 +locked"); self.assertRegex(out, r"Movie +1 +controllable"); self.assertRegex(out, r"Empty +empty")
        self.assertRegex(self.hem("rooms").stdout, r"Test Home +Hallway +6")
        self.assertIn("Evening", self.hem("automations").stdout)
        self.assertEqual(self.hem("status").returncode, 0)

    def ok(self, *args):
        r = self.hem(*args)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def refused(self, code, text, *args):
        r = self.hem(*args)
        self.assertEqual(r.returncode, code, r.stdout + r.stderr); self.assertIn(text, r.stderr)

    def test_lamps_sockets_and_scenes(self):
        self.assertEqual(self.ok("on", "Socket"), "Socket, Hallway: on\n")
        self.assertEqual(self.ok("off", "Socket"), "Socket, Hallway: off\n")
        self.assertEqual(self.ok("on", "ceiling lamp", "15", "--room", "Café"), "Ceiling Lamp, Café: on, 15%\n")
        self.ok("on", "Ceiling Lamp", "40", "--room", "Café")
        self.assertIn("Ran Movie, 1 changes", self.ok("run", "movie"))

    def test_grouped_lamps_act_as_one(self):
        self.assertEqual(self.ok("on", "Twin Lamp", "30"), "Twin Lamp, Bedroom: on, 30%\n")
        bulbs = [a for a in json.loads(self.raw(b'{"command":"snapshot"}\n'))["homes"][0]["accessories"] if a["name"] == "Globe E27"]
        self.assertEqual([[v["value"] for v in a["parts"][0]["values"]] for a in bulbs], [[True, 30, 400]] * 2)
        self.ok("color", "Twin Lamp", "4000K")
        self.refused(2, "2203K to 6536K", "color", "Twin Lamp", "9000K")
        self.refused(2, "no colors", "color", "Twin Lamp", "#ff0000")
        self.ok("on", "Twin Lamp", "65"); self.ok("off", "Twin Lamp")
        self.refused(2, "is off", "color", "Twin Lamp", "2700K")

    def test_color(self):
        self.ok("color", "Color Lamp", "#00ff00")
        values = {v["name"]: v["value"] for v in json.loads(self.ok("get", "Color Lamp", "--json"))["parts"][0]["values"]}
        self.assertEqual((values["hue"], values["saturation"]), (120, 100))
        self.refused(2, "adjustable white", "color", "Color Lamp", "2700K")
        self.refused(2, "Give the color", "color", "Color Lamp", "red")

    def test_the_command_refuses_what_is_locked_or_wrong(self):
        for name in ("Front Door", "Alarm", "Radiator"):
            self.refused(6, "locked", "on", name)
        self.refused(6, "locked", "run", "Good Night"); self.refused(6, "empty", "run", "Empty")
        self.refused(3, "0 scenes", "run", "No such scene"); self.refused(3, "--room", "on", "Ceiling Lamp")
        self.refused(7, "no contact", "on", "Broken"); self.refused(2, "can't be dimmed", "on", "Socket", "50")
        for wrong in ("0", "101", "x"):
            self.assertEqual(self.hem("on", "Ceiling Lamp", wrong, "--room", "Café").returncode, 2)

    def test_the_app_refuses_without_the_command(self):
        things = json.loads(self.raw(b'{"command":"snapshot"}\n'))["homes"][0]["accessories"]
        tried = 0
        for a in things:
            for p in a["parts"]:
                for name in ("on", "target-lock-state", "target-alarm-state", "target-temperature", "target-door-state"):
                    if a["protection"] == "controllable" and name == "on": continue
                    answer = self.raw(json.dumps({"command": "set", "part": p["id"], "changes": [{"name": name, "to": 0}]}).encode() + b"\n")
                    self.assertEqual(json.loads(answer)["error"], "refused", (a["name"], name)); tried += 1
        self.assertGreater(tried, 40)
        self.assertIn(b"refused", self.raw(b'{"command":"run","scene":"1"}\n'))
        self.assertIn(b"not-found", self.raw(b'{"command":"set","part":"x","changes":[{"name":"on","to":true}]}\n'))
        self.assertIn(b"not-found", self.raw(b'{"command":"set"}\n')); self.assertIn(b"not-found", self.raw(b'{"command":"run"}\n'))
        self.assertEqual(json.loads(self.raw(b'{"command":"snapshot"}\n'))["homes"][0]["accessories"], things)

    def test_bad_requests(self):
        self.assertIn(b"bad-request", self.raw(b"not json\n"))
        self.assertIn(b"bad-request", self.raw(b"x" * 5000))
        self.assertIn(b"unknown-command", self.raw(b'{"command":"unlock"}\n'))
        self.assertGreater(len(self.raw(b'{"command":"big"}\n')), 4_000_000)

    def test_hanging_up_does_not_end_the_app(self):
        for _ in range(20):
            with socket.socket(socket.AF_UNIX) as s:
                s.connect(self.sock); s.sendall(b'{"command":"big"}\n')
        self.assertEqual(self.hem("status").returncode, 0)

    def test_only_the_owner_can_open_the_socket(self):
        self.assertEqual(stat.S_IMODE(os.stat(self.sock).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(self.sock)).st_mode), 0o700)

    @unittest.skipUnless(hasattr(os, "geteuid") and os.geteuid() == 0, "needs root to act as another user")
    def test_another_user_is_refused_even_past_the_file_rights(self):
        os.chmod(self.tmp.name, 0o755); os.chmod(os.path.dirname(self.sock), 0o755); os.chmod(self.sock, 0o666)
        try:
            code = ("import os,socket,sys; os.setuid(65534); s=socket.socket(socket.AF_UNIX); s.connect(sys.argv[1])\n"
                    "try:\n s.sendall(b'{\"command\":\"status\"}\\n'); print(len(s.recv(100)))\nexcept OSError: print(0)")
            r = subprocess.run([sys.executable, "-c", code, self.sock], capture_output=True, text=True)
            self.assertEqual(r.stdout.strip(), "0", r.stderr)
        finally:
            os.chmod(self.sock, 0o600); os.chmod(os.path.dirname(self.sock), 0o700)

    def test_second_copy_steps_aside_and_a_dead_socket_is_replaced(self):
        r = subprocess.run([CORE, "serve", self.sock], capture_output=True, text=True, timeout=10)
        self.assertIn("alreadyRunning", r.stdout)
        path = os.path.join(self.tmp.name, "dead", "hem.sock"); os.mkdir(os.path.dirname(path))
        s = socket.socket(socket.AF_UNIX); s.bind(path); s.close()
        p = subprocess.Popen([CORE, "serve", path], stdout=subprocess.PIPE, text=True)
        try: self.assertEqual(p.stdout.readline(), "ready\n")
        finally: p.kill(); p.wait(); p.stdout.close()

    def test_clear_answers_when_the_app_is_missing_or_expired(self):
        gone = os.path.join(self.tmp.name, "none.sock")
        r = self.hem("list", HEM_SOCKET=gone)
        self.assertEqual(r.returncode, 4); self.assertIn("not installed", r.stderr)
        app = os.path.join(self.tmp.name, "Old.app"); os.makedirs(app + "/Contents")
        with open(app + "/Contents/embedded.provisionprofile", "wb") as f:
            f.write(b"\x30\x82junk" + plistlib.dumps({"ExpirationDate": datetime.datetime(2026, 1, 1)}) + b"junk")
        r = self.hem("list", HEM_SOCKET=gone, HEM_APP=app)
        self.assertEqual(r.returncode, 4); self.assertIn("expired", r.stderr)
        self.assertIn("2026-01-01", self.hem("status", HEM_APP=app).stdout)

    def test_the_app_only_sets_values_and_runs_scenes_and_never_talks_to_the_network(self):
        source = "\n".join(f.read_text() for d in ("App", "Core") for f in sorted((ROOT / d).glob("*.swift")))
        code = re.sub(r"//.*", "", source)
        writer = re.sub(r"//.*", "", (ROOT / "App" / "HomeWriter.swift").read_text())
        for word in ("writeValue", "executeActionSet"):   # one place each, right after the lock has been asked
            self.assertEqual((code.count(word), writer.count(word)), (1, 1), word)
            self.assertIn("Control.refusal(", writer[:writer.index(word)].rsplit("func ", 1)[1])
        for word in ("updateValue", "addAccessory", "removeAccessory", "addTrigger",
                     "removeTrigger", "addActionSet", "removeActionSet", "addAction(", "removeAction(", "updateName",
                     "enable(", "addHome", "addServiceGroup", "removeServiceGroup", "addService", "removeService", "assignAccessory",
                     "addRoom", "removeRoom", "addZone", "removeZone", "addUser", "manageUsers", "unblockAccessory", "removeHome", "updateAuthorizationData", "URLSession", "NWConnection", "NWListener",
                     "AF_INET", "Process("):
            self.assertNotIn(word, code)


unittest.main(argv=sys.argv, verbosity=1)
