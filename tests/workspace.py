"""Black-box acceptance via the packaged executable. All data is temporary."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import http.server
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading

from git import git, test_git, test_git_nested

APP = Path(__file__).resolve().parents[1] / "dist/Hematite.app/Contents/MacOS/Hematite"


def atomic(path, value):
    tmp = path.with_suffix(".pending")
    tmp.write_text(value if isinstance(value, str) else json.dumps(value, indent=2))
    tmp.replace(path)


class Driver:
    def __init__(self, base):
        self.home = base / "profile"
        self.env = dict(os.environ, HEMATITE_HOME=str(self.home))
        for key in ["HEMATITE_VAULT", "HEMATITE_SHOT"]:
            self.env.pop(key, None)
        self.exe = base / "hematite"
        self.exe.symlink_to(APP)

    def launch(self):
        p = subprocess.Popen([self.exe, "--desktop"], stdout=subprocess.PIPE,
                             env=self.env, text=True)
        assert p.stdout.readline() == "ready\n", p.poll()
        return p

    def send(self, *args, stdin=None):
        p = subprocess.run([self.exe, *map(str, args)], env=self.env, input=stdin,
                           capture_output=True, text=True, timeout=30)
        assert p.returncode in (0, 1), (args, p.returncode, p.stderr)
        result = json.loads(p.stdout)
        assert result["ok"] == (p.returncode == 0), (args, result)
        return result

    def ok(self, *args, **kw):
        r = self.send(*args, **kw)
        assert r["ok"], (args, r["message"])
        return r["data"]

    def bad(self, *args, **kw):
        r = self.send(*args, **kw)
        assert not r["ok"], (args, r)
        return r["message"]

    def layout(self):
        return self.ok("status")["workspace"]

    def click(self, title):
        ui = self.ok("ui")
        item = next((c for c in ui["controls"] if c["title"] == title), None)
        assert item, (title, [c["title"] for c in ui["controls"]])
        return self.ok("click", item["id"], ui["revision"])

    def parity(self):
        ids = [row["id"].split() for row in self.ok("commands")]
        ui = self.ok("ui")
        for a in [c["args"] for c in ui["controls"]] + ui["choices"]:
            assert a and any(a[:len(id)] == id for id in ids), (ui["panel"], a)

    def shot(self, name):
        dst = self.home / (name + ".png")
        self.ok("capture", dst)
        data = dst.read_bytes()
        assert data.startswith(b"\x89PNG") and len(data) > 16000
        return data


class Page(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        title = "Spring" if self.path == "/" else "Summer"
        body = (f"<title>{title}</title>"
                "<style>body{margin:0}a,input{display:block;width:220px;height:60px}</style>"
                '<a href="/summer">Next season</a>'
                '<form action="/result"><input name="name"></form>'
                f"<h1>{title} laboratory</h1><p>Field notebooks and thermometers.</p>").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


@contextmanager
def site():
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}"
        finally:
            server.shutdown()
            thread.join(timeout=3)


def offline(d, base):
    fresh = d.ok("status")
    assert fresh["notes"] == 14, "The command link must find bundled notes."
    assert fresh["settings"]["theme"] == "blood"
    assert d.ok("theme", "graphite")["theme"] == "graphite"
    assert "blood" in d.bad("theme", "unknown")
    assert d.ok("settings")["theme"] == "graphite"
    d.ok("theme", "blood")
    assert "workspace.json" in d.send("--help")["message"]
    vault = Path(d.layout()["vault"])
    # Both preflight failure and a second file that conflicts on case-insensitive disks.
    before = d.layout()
    d.bad("workspace", "--create", "--left", "Staged", "--right", "a" * 261)
    assert not (vault / "Staged.md").exists() and d.layout() == before
    d.bad("workspace", "--create", "--left", "Missing", "--right", "file:///tmp/x")
    d.bad("workspace", "--create", "--left", "Missing", "--right", "Missing.md/Inner")
    assert not (vault / "Missing.md").exists()
    d.bad("open", "../Outside.md")
    d.bad("web", "https://person:pass@example.com")
    (vault / "outside").symlink_to(base)
    d.bad("new", "outside/Leak")
    assert not (base / "Leak.md").exists()
    d.ok("new", "Field notes/One", "--stdin", stdin="# One\n\n[[Two]] #field\n")
    d.ok("new", "Two", "# Two\n\n- [ ] Walk\n")
    d.ok("task", 3)
    assert "- [x]" in d.ok("read")
    d.ok("open", "Field notes/One")
    assert d.ok("links")["outgoing"] == ["Two.md"]
    d.ok("follow", "Two")
    assert d.ok("links")["backlinks"] == ["Field notes/One.md"]
    d.ok("new", "Elsewhere/One", "# Different")
    d.bad("read", "One")
    d.bad("append", "Notes/One.md", "wrong")
    assert "Two.md" in d.ok("quick", "tw")
    assert "Field notes/One.md" in d.ok("search", "field")
    d.ok("new", "Move/Original", "[[Salt]]\n")
    d.ok("new", "Move/Salt", "Brine")
    d.ok("new", "Archive/Salt", "Other")
    example = "See [[Original#Intro|here]]\n`[[Original]]`\n```\n[[Original]]\n```\n"
    example += "`` [[Original]] ``\n````markdown\n```\n[[Original]]\n```\n````\n"
    d.ok("new", "Report", example)
    d.ok("open", "Original")
    d.ok("pin", "Original")
    candidate = d.ok("move", "Original", "Archive/Renamed", "--preview")
    assert set(candidate["linkEdits"]) == {"Report.md", "Move/Original.md"}
    assert d.ok("read", "Report") == example
    d.bad("move", "Original", "Archive/Salt")
    d.bad("move", "Original", "outside/Leak")
    assert d.ok("move", "Original", "Archive/Renamed") == candidate
    assert d.ok("read") == "[[Move/Salt]]\n"
    assert d.ok("read", "Report") == example.replace("Original#", "Archive/Renamed#")
    assert "Archive/Renamed.md" in d.layout()["pins"]
    d.ok("pin", "Renamed")
    data = d.ok("batch", "--stdin", stdin=json.dumps([
        ["new", "Draft", "🐚 code\n## Salt water\n"], ["read"]
    ]))
    assert data[1]["data"].startswith("🐚")
    r = d.send("batch", json.dumps([["list"], ["open", "Missing"], ["new", "Skipped"]]))
    assert not r["ok"] and len(r["data"]) == 2 and not (vault / "Skipped.md").exists()
    d.bad("batch", '[["new","Skipped"],["batch","[]"]]')
    assert not (vault / "Skipped.md").exists()
    d.bad("write", "Draft", "wrong", "stale snapshot")
    assert d.ok("read").startswith("🐚")
    return vault


def profiles(d):
    prefs = d.home / "settings.json"
    layout = d.home / "workspace.json"
    css = d.home / "theme.css"
    original = d.ok("settings")
    atomic(prefs, dict(original, theme="pine", fontSize=20))
    assert d.ok("status")["settings"]["fontSize"] == 20
    atomic(prefs, '{"theme":"partial"')
    d.bad("set", "fontSize", 16)
    assert prefs.read_text() == '{"theme":"partial"'
    atomic(prefs, original)
    assert d.ok("settings") == original
    space = d.layout()
    atomic(layout, dict(space, ratio=62))
    assert d.layout()["ratio"] == 62
    atomic(layout, dict(space, ratio=101))
    d.bad("split")
    assert json.loads(layout.read_text())["ratio"] == 101
    atomic(layout, space)
    baseline = d.shot("baseline")
    atomic(css, ":root { --background: #512222; }")
    assert d.ok("css") == css.read_text() and baseline != d.shot("red")
    d.ok("panel", "css")
    d.ok("input", 0, "body { color: #123456; }")
    d.ok("dismiss")
    assert d.ok("css") == ":root { --background: #512222; }"
    d.ok("panel", "css")
    atomic(css, "body { color: #ff8866; }")
    d.bad("submit")
    assert css.read_text() == "body { color: #ff8866; }"
    d.ok("dismiss")
    d.bad("css", "article { color: red; }")
    d.ok("css", "")
    d.ok("panel", "palette", "Change theme")
    d.ok("pick", 0)
    d.parity()
    themes = next(s for s in d.ok("commands", "theme") if s["id"] == "theme")
    choices = [c["args"][1] for c in d.ok("ui")["controls"] if c["args"][0] == "theme"]
    assert choices == themes["parameters"].split("|") == ["blood", "graphite", "paper", "pine", "ocean"]
    d.click("Paper")
    assert d.ok("settings")["theme"] == "paper"
    d.click("Blood")
    assert json.loads(prefs.read_text())["theme"] == "blood"
    d.click("Increase Text size")
    assert d.ok("settings")["fontSize"] == original["fontSize"] + 1
    d.ok("dismiss")
    actions = d.ok("custom")
    actions.append(dict(id="lowlight", title="Low light", action=["theme", "pine"]))
    actions.append(dict(id="excerpt", title="Add excerpt", parameters=["note", "line"],
                        action=["append", "{note}", "\n{line}\n"]))
    atomic(d.home / "commands.json", actions)
    revision = d.ok("ui")["revision"]
    d.ok("run", "lowlight")
    assert d.ok("ui")["revision"] != revision and d.ok("settings")["theme"] == "pine"
    d.ok("panel", "palette", "Add excerpt")
    d.ok("pick", 0)
    assert d.ok("ui")["fields"] == ["note", "line"]
    d.ok("submit", "Draft", "{note} $(no-shell)")
    assert d.ok("read", "Draft").endswith("\n{note} $(no-shell)\n")


def desktop(d, url):
    s = d.ok("run", "research", "Draft", url)
    assert s["active"] == "left" and s["left"]["mode"] == "live"
    assert s["right"]["target"] == url and s["right"]["kind"] == "web"
    info = d.ok("web", "wait", "right")
    assert info["title"] == "Spring" and not info["loading"], info
    assert "thermometers" in d.ok("web", "read", "right")
    assert url + "/summer" in d.ok("web", "links", "right")
    assert d.ok("web", "find", "notebooks", "right")
    d.shot("web")
    frame = d.ok("web", "viewport", "right")
    assert frame["width"] > 0 and frame["left"] > 0
    d.bad("web", "click", int(frame["width"]), 15, "right")
    d.ok("panel", "quick")
    d.bad("web", "click", 20, 15, "right")
    d.ok("dismiss")
    d.ok("web", "click", 30, 12, "right")
    assert d.ok("web", "wait", "right", "/summer")["title"] == "Summer"
    d.ok("web", "click", 40, 81, "right")
    d.ok("web", "type", "The Sound", "right")
    d.ok("web", "key", "return", "right")
    assert d.ok("web", "wait", "right", "/result?")["url"].endswith("/result?name=The+Sound")
    d.ok("web", "back", "right")
    assert d.ok("web", "wait", "right", "/summer")["title"] == "Summer"
    d.ok("web", "back", "right")
    assert d.ok("web", "wait", "right")["title"] == "Spring"
    sizes = d.ok("batch", json.dumps([
        ["window", "1040", "680"], ["window"], ["window", "1400", "850"], ["focus", "left"]
    ]))
    assert sizes[1]["data"] == {"width": 1040, "height": 680}
    d.bad("window", 0, 0)
    d.parity()
    d.ok("mode", "source")
    d.bad("select", 1, 0)
    d.ok("select", 0, 2)
    assert d.ok("selection")["text"] == "🐚"
    d.ok("insert", "美")
    assert d.ok("read").startswith("美")
    d.ok("undo")
    assert d.ok("read").startswith("🐚")
    d.ok("redo")
    assert d.ok("read").startswith("美")
    d.ok("goto", "Salt water")
    assert "Salt water" in d.ok("selection")["text"]
    d.click("Reading view")
    d.bad("insert", "should be blocked")
    d.click("Live preview")
    d.ok("close", "right")
    d.ok("split")
    d.ok("select", 0, 0)
    d.ok("insert", "Twin view\n")
    d.ok("focus", "right")
    assert d.ok("draft")["draft"].startswith("Twin view")
    d.ok("focus", "left")
    d.ok("undo")
    assert not d.ok("read").startswith("Twin view")
    d.ok("redo")
    assert d.ok("read").startswith("Twin view")
    d.ok("close", "right")
    prior = d.ok("ui")
    d.click("Quick switcher")
    d.bad("click", 1, prior["revision"])
    d.ok("input", 0, "Hydro")
    d.parity()
    d.ok("pick", 0)
    assert d.layout()["left"]["target"] == "Reference/Hydrophone.md"
    d.click("Command palette")
    d.ok("input", 0, "Set note property")
    d.ok("pick", 0)
    d.ok("submit", "rating", "4")
    assert d.ok("property", "list")["rating"] == "4"
    d.ok("dock", "move", "properties", "left", 0)
    assert d.layout()["leftTabs"][0] == "properties"
    d.parity()
    before = d.layout()
    d.bad("dock", "move", "properties", "invalid")
    assert d.layout() == before
    d.ok("dock", "hide", "left")
    d.ok("dock", "toggle", "left")
    assert d.layout()["leftTab"] == "properties"
    d.ok("panel", "dock", "left")
    d.parity()
    d.ok("dismiss")
    assert "Field notes/One.md" in d.ok("navigator", "#field")
    d.ok("pin", "Two")
    assert d.ok("navigator", "pins") == ["Two.md"]
    d.parity()
    d.ok("navigator")
    d.ok("order", "recent")
    d.ok("open", "Two")
    d.ok("graph", "local")
    graph = d.ok("graph", "data")
    assert set(graph["paths"]) == {"Two.md", "Field notes/One.md"}
    assert len(graph["edges"]) == 1
    d.parity()
    d.click("Two.md")
    d.ok("base", "new", "Library")
    d.parity()
    d.click("Edit status of Two.md")
    d.ok("submit", "status", "urgent", "Two.md")
    rows = d.ok("base", "filter", 'status == "urgent"')
    assert rows["paths"] == ["Two.md"]
    d.ok("base", "sort", "Name", "desc")
    old = d.ok("base", "source")
    d.bad("base", "source", "bad: [")
    assert d.ok("base", "source") == old
    yaml = """views:
  - type: table
    name: Overview
    order: [file.name, file.backlinks]
  - type: table
    name: Linked
    filters: file.hasLink(this.file)
"""
    d.ok("panel", "base-source")
    d.ok("input", 0, yaml)
    d.ok("submit")
    assert d.ok("base", "views") == ["Overview", "Linked"]
    d.ok("base", "context", "Two")
    assert d.ok("base", "view", "Linked")["paths"] == ["Field notes/One.md"]
    d.ok("dock", "show", "git")
    d.parity()
    d.ok("template", "new", "Session", "Field notes/Template trial")
    assert "{{date}}" not in d.ok("read") and "## Location" in d.ok("read")
    d.ok("open", "Draft")
    d.ok("select", 0, 0)
    d.ok("panel", "templates")
    d.ok("pick", 0)
    assert d.ok("read").startswith("# Session")
    d.ok("undo")
    assert not d.ok("read").startswith("# Session")
    d.click("Initialize repository")
    d.ok("submit")
    d.ok("dismiss")
    root = Path(d.layout()["vault"])
    git(root, "config", "user.name", "Hematite Test")
    git(root, "config", "user.email", "test@example.invalid")
    d.click("Commit note")
    initial = d.ok("read", "Draft")
    d.ok("submit", "First version")
    d.ok("dismiss")
    d.ok("append", "Draft", "\nRecover this text\n")
    d.click("Note history")
    d.parity()
    d.click("First version")
    assert d.ok("ui")["values"] == [initial]
    d.click("Restore this version…")
    d.ok("submit")
    d.ok("dismiss")
    assert d.ok("read") == initial


def extensions(d):
    invalid = d.home / "unknown.js"
    invalid.write_text("throw 1;")
    d.bad("plugin", "enable", invalid)
    if "HEMATITE_SORT_PLUGIN" not in os.environ:
        print("Optional extension skipped. Set HEMATITE_SORT_PLUGIN for the pinned release.")
        return
    d.ok("plugin", "enable", os.environ["HEMATITE_SORT_PLUGIN"])
    original = "---\nstatus: fresh\n---\nZebra\nAnt\nAnt\n"
    d.ok("new", "List", original)
    assert d.ok("plugin", "preview", "permute-unique").endswith("Zebra\nAnt\n")
    d.ok("select", len(original.split("Zebra")[0]), 10)
    d.ok("panel", "palette", "Reverse lines")
    d.ok("pick", 0)
    assert d.ok("read") == original.replace("Zebra\nAnt", "Ant\nZebra")
    d.ok("undo")
    assert d.ok("read") == original
    (d.home / "sort-and-permute-lines.js").write_text("throw 1;")
    d.bad("plugin", "run", "sort-alphabetically")
    d.ok("plugin", "disable")
    assert not d.ok("plugin", "list")


def restart(d, vault):
    # Another tool creates a note while this window is running.
    atomic(vault / "Unopened.md", "An external note")
    for _ in range(35):
        if "Unopened.md" in d.ok("list"):
            break
    assert d.ok("read", "Unopened") == "An external note"
    d.ok("new", "Log", "Start\n")
    with ThreadPoolExecutor(max_workers=6) as pool:
        list(pool.map(lambda n: d.ok("append", "Log", f"entry {n}\n"), range(12)))
    before = d.ok("read")
    assert sorted(before.splitlines()[1:]) == sorted(f"entry {i}" for i in range(12))
    path = vault / "Log.md"
    atomic(path, "External")
    d.bad("write", "Log", "Overwrite", before)
    d.ok("reload")
    assert d.ok("read") == "External"
    other = d.home / "other"
    other.mkdir()
    d.ok("form", "git commit")
    d.bad("--vault", other, "submit", "Wrong vault")
    assert d.layout()["vault"] == str(vault)
    d.ok("vault", other)
    d.bad("submit", "Wrong vault")
    assert not (other / ".git").exists()
    d.ok("vault", vault)
    d.ok("open", "Log")
    return d.layout()


def test_vault():
    with tempfile.TemporaryDirectory(prefix="hematite-accept-") as tmp, site() as url:
        base = Path(tmp)
        d = Driver(base)
        vault = offline(d, base)
        print("Offline operations and guarded paths passed", flush=True)
        p = d.launch()
        try:
            desktop(d, url)
            print("Web, editor, keyboard controls, navigation, graph and Bases passed", flush=True)
            profiles(d)
            extensions(d)
            print("Profiles, styles and plugin checks passed", flush=True)
            layout = restart(d, vault)
            stale = (d.home / "runtime/session").read_text()
            p.kill()
            p.wait(timeout=5)
            request = dict(session=stale, token="old", args=["append", "Log", "replayed"], vault="")
            atomic(d.home / "runtime/request", request)
            assert d.ok("read", "Log") == "External"
            p = d.launch()
            assert d.layout() == layout and d.ok("read") == "External"
            d.ok("quit")
            assert p.wait(timeout=5) == 0
            assert d.ok("--show", "status")["workspace"] == layout
            d.ok("quit")
            print("Concurrent requests, crash recovery and --show passed", flush=True)
        finally:
            if p.poll() is None:
                p.terminate()
                p.wait(timeout=8)


def test_rename():
    with tempfile.TemporaryDirectory(prefix="hematite-install-") as tmp:
        home = Path(tmp)
        support = home / "Library/Application Support"
        legacy = support / "Spicule"
        vault = legacy / "Fieldwork"
        vault.mkdir(parents=True)
        (legacy / "settings.json").write_text('{"theme":"graphite"}')
        note = vault / "Same.md"
        note.write_text("Existing work")
        env = dict(os.environ, HOME=tmp)
        for key in ["HEMATITE_HOME", "HEMATITE_SHOT", "HEMATITE_VAULT"]:
            env.pop(key, None)
        subprocess.run(["bash", "install.sh"], cwd=APP.parents[4], env=env, check=True)
        assert (support / "Hematite").samefile(legacy)
        assert (home / "Applications/Hematite.app").samefile(APP.parents[2])
        cmd = home / ".local/bin/hematite"
        assert cmd.samefile(APP)
        result = json.loads(subprocess.check_output([cmd, "status"], env=env))
        assert result["ok"] and result["message"] == "Hematite"
        assert Path(result["data"]["profile"]).samefile(legacy)
        assert result["data"]["notes"] == 1
        assert result["data"]["settings"]["theme"] == "graphite"
        assert note.read_text() == "Existing work"
        print("Installed links and existing profile survived the rename")


def test_missing_paths():
    with tempfile.TemporaryDirectory(prefix="hematite-missing-") as tmp:
        base = Path(tmp)
        d = Driver(base)
        root = base / "Current"
        root.mkdir()
        d.ok("--vault", root, "new", "Archive/Same", "Other folder")
        d.ok("new", "Same", "Original")
        (root / "Same.md").unlink()
        d.bad("property", "set", "status", "done")
        d.bad("read")
        d.bad("open", "Same.md")
        assert d.ok("read", "Same") == "Other folder"
        root.rename(base / "Renamed")
        assert d.ok("--vault", base / "Renamed", "status")["notes"] == 1
        (base / "Renamed").rename(root)
        assert d.ok("vault", root)["vault"] == str(root)
        root.rename(base / "Renamed")
        assert d.ok("--show", "vault", base / "Renamed")["vault"] == str(base / "Renamed")
        d.ok("quit")
        print("Exact active paths and switching away from missing vaults passed")


def test_local_graph():
    with tempfile.TemporaryDirectory(prefix="hematite-sidebar-") as tmp, site() as url:
        base = Path(tmp)
        d = Driver(base)
        vault = base / "Notes"
        (vault / "Lab").mkdir(parents=True)
        (vault / "Old").mkdir()
        notes = {
            "Home": "[[Home]] [[Lab/Ice|Ice]] [[Lab/Ice#Day]] [[Ghost]] [[Salt]]",
            "Lab/Ice": "[[Home]] [[Salt]]",
            "Old/Ice": "Unrelated",
            "Salt": "No outgoing links",
            "Dawn": "[[Home]]",
            "Alone": "No links",
            "Hub": " ".join(f"[[N{i:02}]]" for i in range(10)),
            **{f"N{i:02}": "Leaf" for i in range(10)},
        }
        for path, body in notes.items():
            (vault / (path + ".md")).write_text(body)

        def page():
            return d.ok("dock", "data", "local-graph")

        start = d.ok("--vault", vault, "workspace", "--left", "Home", "--right", "Salt",
                     "--right-mode", "reading", "--focus", "left")
        assert start["rightTab"] == "outline" and "local-graph" in start["rightTabs"]
        # A saved six-tab workspace must still load without forcing in a new tab.
        config = d.home / "workspace.json"
        saved = json.loads(config.read_text())
        saved["rightTabs"].remove("local-graph")
        del saved["hiddenLeftTab"], saved["hiddenRightTab"]
        atomic(config, saved)
        assert d.layout()["rightTabs"] == saved["rightTabs"]
        assert d.ok("commands", "local graph")[0]["id"] == "dock show local-graph"
        assert d.ok("dock", "show", "local-graph", "right")["left"] == start["left"]
        home = page()
        assert home["graph"]["paths"] == ["Home.md", "Dawn.md", "Lab/Ice.md", "Salt.md"]
        assert len(home["graph"]["edges"]) == 5
        assert {(e["source"], e["target"]) for e in home["graph"]["edges"]} == {
            (0, 2), (0, 3), (1, 0), (2, 0), (2, 3)}
        assert set(d.ok("graph", "data", "local")["paths"]) == set(home["graph"]["paths"])
        p = d.launch()
        try:
            d.ok("window", 980, 620)
            d.ok("select", 1, 3)
            d.ok("dock", "hide", "right")
            assert d.ok("dock", "toggle", "right")["rightTab"] == "local-graph"
            assert d.ok("selection")["length"] == 3
            d.parity()
            d.click("Lab/Ice.md")
            assert page()["graph"]["paths"] == ["Lab/Ice.md", "Home.md", "Salt.md"]
            assert d.layout()["right"] == start["right"]
            d.ok("focus", "right")
            d.ok("zoom", 120)
            assert page()["graph"]["paths"][0] == "Salt.md"
            d.click("Home.md")
            assert d.layout()["right"] == dict(start["right"], target="Home.md", zoom=120)
            assert d.layout()["left"]["target"] == "Lab/Ice.md"
            d.click("Open local graph in editor pane")
            assert d.layout()["right"]["kind"] == "graph" and page()["pages"] == 0
            d.click("Return to Home")
            assert d.layout()["right"] == dict(start["right"], target="Home.md", zoom=120)
            d.ok("dock", "remove", "local-graph")
            d.ok("panel", "dock", "left")
            d.ok("input", 0, "Local graph")
            assert d.ok("ui")["choices"][0] == ["dock", "show", "local-graph", "left"]
            d.ok("pick", 0)
            assert d.layout()["leftTab"] == "local-graph"
            assert "local-graph" not in d.layout()["rightTabs"]
            d.ok("open", "Alone")
            assert page()["graph"] == {"paths": ["Alone.md"], "edges": []}
            d.ok("insert", "[[Salt]] ")
            assert page()["graph"]["paths"] == ["Alone.md", "Salt.md"]
            d.click("Salt.md")
            assert d.layout()["right"]["target"] == "Salt.md"
            d.ok("open", "Hub")
            first = page()
            assert (first["total"], first["pages"], first["page"]) == (10, 2, 0)
            d.click("Next graph page")
            last = page()
            assert last["graph"]["paths"] == ["Hub.md", "N08.md", "N09.md"]
            assert set(first["graph"]["paths"] + last["graph"]["paths"]) == set(d.ok("graph", "data", "local")["paths"])
            d.bad("dock", "page", "local-graph", 2)
            assert page() == last
            layout = d.layout()
            d.ok("quit")
            assert p.wait(timeout=5) == 0
            p = d.launch()
            assert d.layout() == layout and page() == last
            d.click("Previous graph page")
            assert page() == first
            d.ok("base", "open")
            assert page()["pane"] == "left" and page()["graph"]["paths"][0] == "Lab/Ice.md"
            d.ok("web", url, "right")
            assert d.ok("web", "wait", "right")["title"] == "Spring"
            assert page()["pane"] == "left" and d.layout()["active"] == "right"
            assert d.ok("graph", "data", "local")["paths"][0] == "Lab/Ice.md"
            d.click("Home.md")
            assert d.layout()["active"] == "left" and page() == home
            assert d.ok("web", "status", "right")["title"] == "Spring"
            d.ok("close", "left")
            assert page()["pane"] == "" and page()["graph"]["paths"] == []
            d.bad("dock", "page", "local-graph", 0)
            d.ok("quit")
            assert p.wait(timeout=5) == 0
            print("Local graph navigation, compact split, paging and persistence passed")
        finally:
            if p.poll() is None:
                p.terminate()
                p.wait(timeout=8)


def test_versions():
    with tempfile.TemporaryDirectory(prefix="hematite-versions-") as tmp:
        base = Path(tmp)
        d = Driver(base)
        root = base / "Local"
        root.mkdir()
        d.ok("--vault", root, "status")
        test_git(d.send, root)
        parent = base / "Parent"
        parent.mkdir()
        git(parent, "init", "--quiet")
        child = parent / "Child"
        child.mkdir()
        d.ok("--vault", child, "status")
        test_git_nested(d.send, child)
        print("Git versions, exclusions, staged files, restore and repository boundaries passed")


if __name__ == "__main__":
    test_rename()
    test_missing_paths()
    test_local_graph()
    test_vault()
    test_versions()
