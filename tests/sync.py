"""Two Mac profiles and the real Worker. Every folder is temporary."""
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "dist/Hematite.app/Contents/MacOS/Hematite"


class Server:
    def __init__(self, data):
        self.data = data
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        self.url = f"http://127.0.0.1:{self.port}"
        self.process = None

    def start(self):
        self.process = subprocess.Popen(
            ["bash", ROOT / "sync/serve.sh", self.data, str(self.port)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        for _ in range(300):
            try:
                urllib.request.urlopen(self.url + "/health", timeout=1).read()
                return self
            except OSError:
                time.sleep(0.1)
        raise AssertionError("The sync service did not start.")

    def stop(self):
        if self.process and self.process.poll() is None:
            os.killpg(self.process.pid, signal.SIGTERM)
            self.process.wait(timeout=20)

    @property
    def token(self):
        return (self.data / "token").read_text()


class Device:
    def __init__(self, base, name, seed=None):
        self.home = base / name
        self.vault = base / f"{name} notes"
        shutil.copytree(seed, self.vault) if seed else self.vault.mkdir()
        self.env = dict(os.environ, HEMATITE_HOME=str(self.home))
        for key in ["HEMATITE_VAULT", "HEMATITE_SHOT"]:
            self.env.pop(key, None)
        self.name = name

    def send(self, *args, stdin=None):
        p = subprocess.run([APP, *args], env=self.env, input=stdin, capture_output=True, text=True, timeout=60)
        r = json.loads(p.stdout)
        assert r["ok"] == (p.returncode == 0), (args, r, p.stderr)
        return r

    def pair(self, server):
        r = self.send("--vault", str(self.vault), "sync", "setup", server.url, "field", "--legacy", "--stdin", stdin=server.token + "\n")
        assert r["ok"], r
        config = self.home / "sync.json"
        value = json.loads(config.read_text())
        value["device"] = self.name
        config.write_text(json.dumps(value))
        assert (self.home / "sync-token").stat().st_mode & 0o777 == 0o600

    def encrypted(self, server, recovery):
        result = self.send("--vault", str(self.vault), "sync", "setup", server.url, "fieldwork", "--stdin", stdin=server.token)
        assert result["ok"] and result["data"]["encryption"]
        assert self.send("sync", "export", str(recovery))["ok"]
        assert (self.home / "sync-secret").stat().st_mode & 0o777 == 0o600
        assert recovery.stat().st_mode & 0o777 == 0o600
        assert not (self.home / "sync-token").exists()

    def sync(self, *args, state="ok"):
        r = self.send("sync", *args)
        assert r["data"]["state"] == state, r
        return r["data"]

    def notes(self):
        return {str(p.relative_to(self.vault)): p.read_text() for p in sorted(self.vault.rglob("*.md"))}


def test_sync():
    with tempfile.TemporaryDirectory(prefix="hematite-sync-") as tmp:
        base = Path(tmp).resolve()
        server = Server(base / "server").start()
        try:
            mac, phone = Device(base, "Mac", ROOT / "Fieldwork"), Device(base, "iPhone")
            assert not mac.send("sync")["ok"]
            assert not mac.send("sync", "setup", "http://example.com", "field", "--stdin", stdin="x" * 40)["ok"]
            mac.pair(server)
            phone.pair(server)
            assert len(mac.sync()["pushed"]) == 14
            assert len(phone.sync()["pulled"]) == 14
            assert phone.notes() == mac.notes()
            assert mac.send("sync")["message"] == "Up to date"
            assert server.token not in json.dumps(mac.send("sync", "status"))

            # Edits, new folders and odd names travel both ways
            note = "Expeditions/Black Lake.md"
            (phone.vault / note).write_text("# Black Lake\n\nFrom the phone\n")
            odd = "Å new/50% [done] #1?.md"
            (mac.vault / odd).parent.mkdir()
            (mac.vault / odd).write_text("")
            assert mac.send("sync", "status")["data"]["pending"] == [{"path": odd, "change": "edited"}]
            assert phone.sync()["pushed"] == [note]
            assert mac.sync()["pulled"] == [note]
            phone.sync()
            assert phone.notes() == mac.notes() and odd in phone.notes()

            # Edits collide while one device is offline. Both texts survive on both devices.
            server.stop()
            (mac.vault / note).write_text("Mac version")
            (phone.vault / note).write_text("Phone version")
            assert mac.send("sync")["data"]["state"] == "offline"
            assert mac.send("sync", "status")["data"]["pending"][0]["path"] == note
            server.start()
            mac.sync()
            copies = phone.sync()["conflicts"]
            assert len(copies) == 1 and "conflict iPhone" in copies[0]
            mac.sync()
            assert mac.notes() == phone.notes()
            assert mac.notes()[note] == "Mac version" and mac.notes()[copies[0]] == "Phone version"

            # A reply lost after the server stored the note, and a wiped memory
            (mac.vault / "Lost.md").write_text("Stored once")
            state = (mac.home / "sync-state.json").read_text()
            mac.sync()
            (mac.home / "sync-state.json").write_text(state)
            assert mac.sync()["conflicts"] == []
            (mac.home / "sync-state.json").unlink()
            assert mac.send("sync")["message"] == "Up to date"

            # Another Hematite process saves a note at the moment a sync replaces it
            phone.sync()
            (mac.vault / note).write_text("Arriving")
            mac.sync()
            with open(phone.home / "runtime/.notes.lock.lock", "a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                run = subprocess.Popen([APP, "sync"], env=phone.env, stdout=subprocess.PIPE)
                time.sleep(0.5)
                assert run.poll() is None
                (phone.vault / note).write_text("Saved meanwhile")
            copy = json.loads(run.communicate(timeout=20)[0])["data"]["conflicts"]
            assert (phone.vault / note).read_text() == "Arriving"
            assert [(phone.vault / c).read_text() for c in copy] == ["Saved meanwhile"]
            (phone.vault / copy[0]).unlink()
            phone.sync()
            mac.sync()

            # Killed right after a note arrived. Then the other side returns to the older text.
            old = json.loads((phone.home / "sync-state.json").read_text())
            (mac.vault / note).write_text("Second thoughts")
            mac.sync()
            phone.sync()
            old["arriving"] = [{"path": note, "version": hashlib.md5(b"Second thoughts").hexdigest(), "deleted": False}]
            (phone.home / "sync-state.json").write_text(json.dumps(old))
            (mac.vault / note).write_text("Arriving")
            mac.sync()
            assert phone.sync()["pulled"] == [note]
            assert mac.notes() == phone.notes()

            # Deletions stay recoverable. A newer edit beats one.
            phone.sync()
            (mac.vault / "Lost.md").unlink()
            (mac.vault / note).unlink()
            (phone.vault / note).write_text("Edited after the deletion")
            assert sorted(mac.sync()["retired"]) == [note, "Lost.md"]
            r = phone.sync()
            assert r["erased"] == ["Lost.md"] and r["pushed"] == [note]
            assert [p.read_text() for p in (phone.home / "removed").rglob("*.md")] == ["Stored once"]
            assert mac.sync()["pulled"] == [note]
            assert mac.notes() == phone.notes()

            # An emptied folder is held back until someone insists
            moved = mac.vault.rename(base / "elsewhere")
            mac.vault.mkdir()
            assert not mac.send("sync")["ok"]
            assert json.loads((mac.home / "sync-status.json").read_text())["state"] == "held"
            mac.vault.rmdir()
            assert mac.send("sync")["data"]["state"] == "error"
            moved.rename(mac.vault)
            assert mac.send("sync")["message"] == "Up to date"

            # Symlinks never lead a write outside the vault
            outside = base / "outside"
            outside.mkdir()
            (phone.vault / "Trap").symlink_to(outside)
            (mac.vault / "Trap").mkdir()
            (mac.vault / "Trap/Out.md").write_text("x")
            mac.sync()
            assert phone.send("sync")["data"]["state"] in ("attention", "pending")
            assert list(outside.iterdir()) == []
            (phone.vault / "Trap").unlink()
            phone.sync()

            # Lost server storage refills from the devices. Nothing is deleted.
            server.stop()
            shutil.rmtree(server.data / "storage")
            server.start()
            before = mac.notes()
            mac.sync()
            phone.sync()
            assert mac.notes() == phone.notes() == before

            # A wrong token changes nothing
            (mac.home / "sync-token").write_text("y" * 64)
            assert mac.send("sync")["data"]["state"] == "setup"
            (mac.home / "sync-token").write_text(server.token)

            # An open window shows an arriving note, and starts a sync without waiting for it
            p = subprocess.Popen([APP, "--desktop"], env=mac.env, stdout=subprocess.PIPE, text=True)
            try:
                assert p.stdout.readline() == "ready\n"
                assert mac.send("open", note)["ok"]
                (phone.vault / note).write_text("# Seen live\n")
                phone.sync()
                assert mac.send("sync", "status")["ok"]
                assert mac.send("batch", "--stdin", stdin='[["sync"],["status"]]')["ok"]
                for _ in range(100):
                    if mac.send("read", note)["data"] == "# Seen live\n":
                        break
                    time.sleep(0.1)
                else:
                    raise AssertionError("The window kept the old note.")
                mac.send("quit")
                p.wait(timeout=8)
            finally:
                if p.poll() is None:
                    p.terminate()

            assert mac.send("sync", "off")["ok"]
            assert not (mac.home / "sync-token").exists() and mac.notes() == phone.notes()
            print("Sync round trip, collisions, offline recovery, deletion and restart passed")
        finally:
            server.stop()


if __name__ == "__main__":
    test_sync()
