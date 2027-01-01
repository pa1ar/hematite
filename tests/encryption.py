"""Client compatibility and data integrity against a disposable local Worker."""
import base64
import json
from pathlib import Path
import tempfile
import urllib.request

from sync import Device, ROOT, Server


def check_encryption(base, server):
    mac = Device(base, "writer")
    peer = Device(base, "reader")
    export = base / "recovery.json"
    title = "Expeditions/Confidential log 761.md"
    content = "The lake at midnight 1482"
    (mac.vault / "Expeditions").mkdir()
    (mac.vault / title).write_text(content)
    mac.encrypted(server, export)
    setup = export.read_text()
    credentials = json.loads(setup)
    assert not credentials.get("token")  # old clients must refuse this invitation
    key, scope = credentials["key"], credentials["encryption"]
    assert key != server.token and len(scope) == 64
    status = mac.send("sync", "status")
    assert status["data"]["encrypted"]
    assert not mac.send("sync", "export", str(export))["ok"]
    assert not mac.send("sync", "export", str(mac.vault / "setup.json"))["ok"]
    assert not mac.send("sync", "off")["ok"]
    assert mac.sync()["pushed"] == [title]
    assert mac.send("sync")["message"] == "Up to date"
    for text in [json.dumps(status), *(f.read_text() for f in mac.home.glob("sync*.json"))]:
        assert key not in text and server.token not in text

    def request(path, **kw):
        req = urllib.request.Request(server.url + path, **kw)
        req.add_header("Authorization", "Bearer " + server.token)
        with urllib.request.urlopen(req, timeout=5) as response:
            return response.read()

    vault = "/v2/" + scope

    def snapshot():
        listing = json.loads(request(vault))
        assert listing["api"] == 2 and len(listing["files"]) == 1
        entry = listing["files"][0]
        assert set(entry) == {"id", "meta", "version"} and len(entry["id"]) == 64
        return entry, request(vault + "/" + entry["id"])

    first, body = snapshot()
    assert len(body) == len(content.encode()) + 28
    clear = [key, "fieldwork", "Expeditions", "Confidential log", content]
    # Check what an authorized HTTP reader sees, plus the storage itself.
    files = [p for p in (server.data / "storage").rglob("*") if p.is_file()]
    assert files
    for data in [body, request(vault), base64.b64decode(first["meta"]), *(p.read_bytes() for p in files)]:
        assert all(term.encode() not in data for term in clear)
    # This explicit v1 request itself names the alias in workerd's SQLite log.
    assert not json.loads(request("/v1/fieldwork"))["files"]

    def join(device, pairing):
        return device.send("--vault", str(device.vault), "sync", "join", "--stdin", stdin=pairing)["ok"]

    assert not join(peer, json.dumps({**credentials, "key": "0" * 64}))
    assert not (peer.home / "sync.json").exists()
    assert join(peer, setup)
    assert peer.sync()["pulled"] == [title]
    assert mac.notes() == peer.notes()

    # Each device can go offline and edit the same note.
    (peer.vault / title).write_text("From the phone")
    (mac.vault / title).write_text("From the Mac")
    mac.sync()
    second, second_body = snapshot()
    assert second["meta"] != first["meta"] and second["id"] == first["id"]
    assert second_body[:12] != body[:12]
    conflicts = peer.sync()["conflicts"]
    assert len(conflicts) == 1
    mac.sync()
    assert mac.notes() == peer.notes()
    assert mac.notes()[conflicts[0]] == "From the phone"
    assert mac.notes()[title] == "From the Mac"

    # No plaintext tombstone or delete flag, even for an authenticated reader.
    (mac.vault / title).unlink()
    assert mac.sync()["retired"] == [title]
    assert b"deleted" not in request(vault)
    assert peer.sync()["erased"] == [title]
    assert any(p.read_text() == "From the Mac" for p in (peer.home / "removed").rglob("*.md"))
    assert mac.send("sync", "off", "--forget-key")["ok"]
    assert not (mac.home / "sync-secret").exists()
    assert join(mac, setup)
    assert mac.send("sync")["message"] == "Up to date"
    assert mac.notes() == peer.notes()

    # Replacing a key, removing it or dropping the encryption flag must never
    # trigger plaintext uploads. Keep the fixture isolated from other scenarios.
    secret = mac.home / "sync-secret"
    auth = json.loads(secret.read_text())
    secret.write_text(json.dumps({**auth, "key": "a" * 64}))
    mac.sync(state="setup")
    secret.unlink()
    mac.sync(state="setup")
    secret.write_text(json.dumps(auth))
    path = mac.home / "sync.json"
    config = json.loads(path.read_text())
    del config["encryption"]
    path.write_text(json.dumps(config))
    mac.sync(state="setup")
    assert not json.loads(request("/v1/fieldwork"))["files"]

    # A legacy profile can upgrade without erasing any existing server data.
    old = Device(base, "legacy", ROOT / "Fieldwork")
    old.pair(server)
    path = old.home / "sync.json"
    original = json.loads(path.read_text())
    del original["encryption"]  # simulated pre-v2 config
    path.write_text(json.dumps(original))
    assert len(old.sync()["pushed"]) == 14
    assert not old.send("sync", "status")["data"]["encrypted"]
    v1 = request("/v1/field")
    upgrade = old.send("sync", "encrypt")
    assert upgrade["ok"] and "plaintext" in upgrade["message"]
    namespace = upgrade["data"]["encryption"]
    assert not (old.home / "sync-token").exists()
    assert len(old.sync()["pushed"]) == 14
    assert old.send("sync", "encrypt")["data"]["encryption"] == namespace
    assert request("/v1/field") == v1
    assert len(json.loads(request("/v2/" + namespace))["files"]) == 14


def check_integrity(base, server):
    # Simulate damaged storage using the normal conditional write API.
    mac, peer = Device(base, "first"), Device(base, "second")
    export = base / "integrity.json"
    (mac.vault / "A.md").write_text("Last good copy")
    mac.encrypted(server, export)
    assert peer.send("--vault", str(peer.vault), "sync", "join", "--stdin", stdin=export.read_text())["ok"]
    mac.sync()
    peer.sync()
    scope = json.loads(export.read_text())["encryption"]
    url = server.url + "/v2/" + scope
    auth = {"Authorization": "Bearer " + server.token}

    def listing():
        req = urllib.request.Request(url, headers=auth)
        with urllib.request.urlopen(req, timeout=5) as response:
            return json.load(response)["files"][0]

    first = listing()
    obj = url + "/" + first["id"]

    def get():
        with urllib.request.urlopen(urllib.request.Request(obj, headers=auth), timeout=5) as response:
            return response.read()

    def put(meta, body):
        headers = {**auth, "If-Match": '"' + listing()["version"] + '"', "Hematite-Meta": meta}
        req = urllib.request.Request(obj, data=body, method="PUT", headers=headers)
        with urllib.request.urlopen(req, timeout=5) as response:
            assert response.status == 200

    original = get()
    (mac.vault / "A.md").write_text("Second revision")
    mac.sync()
    current, data = listing(), get()
    assert current != first
    put(current["meta"], data[:-1] + bytes([data[-1] ^ 1]))
    peer.sync(state="error")
    assert peer.notes() == {"A.md": "Last good copy"}
    damaged = bytearray(base64.b64decode(current["meta"]))
    damaged[-1] ^= 1
    put(base64.b64encode(damaged).decode(), data)
    peer.sync(state="error")
    assert peer.notes() == {"A.md": "Last good copy"}
    put(current["meta"], data)
    peer.sync()
    assert peer.notes() == {"A.md": "Second revision"}
    put(first["meta"], original)
    peer.sync(state="error")
    assert peer.notes() == {"A.md": "Second revision"}


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="hematite-encryption-") as tmp:
        base = Path(tmp).resolve()
        server = Server(base / "worker").start()
        try:
            check_encryption(base, server)
            check_integrity(base, server)
        finally:
            server.stop()
    print("Encrypted sync, storage privacy, recovery, conflicts, upgrade and integrity checks passed")
