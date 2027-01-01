"""Runs the iPhone tests in a simulator against the Mac binary and the real Worker.

Usage: SIMULATOR=device-id python3 -B tests/ios.py
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from sync import ROOT, Device, Server

with tempfile.TemporaryDirectory(prefix="hematite-ios-") as tmp:
    base = Path(tmp).resolve()
    vault = base / "Vault"
    shutil.copytree(ROOT / "Fieldwork", vault)
    (vault / "Archive").mkdir()
    for i in range(986):  # the same file mix as bench.py
        (vault / f"Archive/Log {i}.md").write_text(f"# Log {i}\n\n[[Log {i + 1}]]\n\n" + "The water was still at first light. " * 24)
    mac = Device(base, "Mac")
    ok = lambda *args: mac.send("--vault", str(vault), *args)["data"]
    notes = ["Expeditions/Black Lake.md", "Expeditions/The sound of ice.md", "Reference/Hydrophone.md", "Archive/Log 985.md"]
    follow = []
    for origin, target in [(notes[1], "Take 07"), (notes[1], "hydrophone"), (notes[1], "Nowhere"), (notes[3], "Log 3#Top"), (notes[3], "Expeditions/Black Lake")]:
        r = mac.send("--vault", str(vault), "open", origin)
        assert r["ok"]
        r = mac.send("follow", target)
        opened = mac.send("status")["data"]["workspace"]["left"]["target"] if r["ok"] else ""
        follow.append([origin, target, opened])
    (base / "expected.json").write_text(json.dumps({
        "search": {q: ok("search", q) for q in ["hydrophone", "WATER", "water", "Åland", "log 98", "zzz"]},
        "quick": {q: ok("quick", q) for q in ["ice", "log500", "Blue", "lk"]},
        "links": {n: ok("links", n) for n in notes},
        "follow": follow,
    }))
    server = Server(base / "server").start()
    try:
        encrypted = Device(base, "Encrypted Mac", ROOT / "Fieldwork")
        encrypted.encrypted(server, base / "encrypted-pairing.json")
        assert len(encrypted.sync()["pushed"]) == 14
        env = dict(os.environ, TEST_RUNNER_HEMATITE_LAB=str(base), TEST_RUNNER_HEMATITE_LAB_URL=server.url, TEST_RUNNER_HEMATITE_LAB_TOKEN=server.token)
        subprocess.run(["bash", ROOT / "ios/build.sh", "test"], env=env, check=True)
        # Swift must read the Mac's records and produce records that Blood can open.
        result = encrypted.sync()
        assert "Expeditions/Black Lake.md" in result["erased"]
        assert encrypted.notes()["Reference/Hydrophone.md"] == "Changed on iPhone"
        assert encrypted.notes()["Private/Åland 50% #2.md"] == "From CryptoKit"
    finally:
        server.stop()
    summary = json.loads(subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", ROOT / "ios/build/tests.xcresult"]))
    assert summary["passedTests"] == summary["totalTestCount"] >= 6, summary
    measured = {k: round(v, 3) for k, v in sorted(json.loads((base / "measured.json").read_text()).items())}
    print(json.dumps(measured, indent=2))
    print(f"iPhone parity, collisions and file safety passed ({summary['passedTests']} tests)")
