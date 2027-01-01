"""Git flows for a disposable vault. run('git', ...) returns {ok, message}."""
import os
import subprocess

MB = 1 << 20


def git(root, *args, ok=True):
    r = subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True)
    assert r.returncode == 0 or not ok, r.stderr
    return r.stdout


def test_git(run, root):
    """root is an existing disposable vault. It becomes a repository if it is not one."""

    def good(*args):
        r = run("git", *args)
        assert r["ok"], (args, r)
        return r["message"]

    def bad(*args):
        r = run("git", *args)
        assert not r["ok"], (args, r)
        return r["message"]

    def files(rev="HEAD"):
        return git(root, "ls-tree", "-rz", "--name-only", rev).split("\0")

    def put(name, data):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data if isinstance(data, bytes) else data.encode())
        return path

    if not (root / ".git").exists():
        assert "init" in bad("status")
    good("init")
    assert "already" in good("init")
    git(root, "config", "user.name", "Hematite Test")
    git(root, "config", "user.email", "test@example.invalid")
    # A hook or signing setup in the vault must neither run nor block.
    hook = put(".git/hooks/pre-commit", "#!/bin/sh\ntouch hook-ran\nexit 1\n")
    hook.chmod(0o755)
    git(root, "config", "commit.gpgSign", "true")

    note = put("Git Ünit/[a]* $(touch pwned) `x`.md", "one\n")
    name = note.relative_to(root).as_posix()
    # No final newline, a CRLF and a late exception: all must survive editing.
    own = b"# mine\r\n*.tmp\n!keep.pdf"
    ignore = put(".gitignore", own)
    good("commit", "First $(touch pwned) \"note\"")
    assert {name, ".gitignore"} <= set(files())
    assert git(root, "log", "-1", "--format=%s").strip() == 'First $(touch pwned) "note"'
    assert not (root / "pwned").exists() and not (root / "hook-ran").exists()
    assert "Nothing" in good("commit", "Again")

    # Diff and log see one literal path; show returns exact old text.
    note.write_text("two\n")
    put("other.md", "other\n")
    assert "+two" in good("diff", name) and "other.md" not in good("diff", name)
    assert "other.md" in good("diff") and "other.md" in good("status")

    # A path commit leaves another file's staged version alone, even a partial one.
    git(root, "add", "other.md")
    put("other.md", "other, edited\n")
    staged = git(root, "ls-files", "-s", "other.md")
    good("commit", "Second", name)
    assert "other.md" not in files()
    assert git(root, "ls-files", "-s", "other.md") == staged
    # A whole-vault commit would lose that staged version, so it refuses.
    assert "staged" in bad("commit", "All")
    assert git(root, "ls-files", "-s", "other.md") == staged
    git(root, "add", "other.md")
    assert good("show", "HEAD~1", name) == "one\n"
    assert "Second" in good("log", name) and "First" in good("log", name)

    # Restore changes only the file, and its own undo command brings the edit back.
    note.write_text("unsaved work\n")
    before, index = git(root, "rev-parse", "HEAD"), git(root, "ls-files", "-s")
    message = good("restore", "HEAD~1", name)
    assert note.read_text() == "one\n"
    assert (before, index) == (git(root, "rev-parse", "HEAD"), git(root, "ls-files", "-s"))
    good("restore", message.split("git restore ")[1].split(" ")[0], name)
    assert note.read_text() == "unsaved work\n"
    note.unlink()
    good("restore", "HEAD", name)
    assert note.read_text() == "two\n"
    good("commit", "Third")

    # Paths and revisions cannot escape the vault or become options.
    outside = root.parent / (root.name + "-outside")
    outside.mkdir()
    try:
        for path in ["../x", "/etc/hosts", ".git/config", ".GIT/config", "a//b", "."]:
            bad("restore", "HEAD", path)
        bad("show", "--output=pwned", name)
        bad("show", "nope", name)
        put("linked/n.md", "tracked\n")
        good("commit", "Linked")
        (root / "linked/n.md").unlink()
        (root / "linked").rmdir()
        os.symlink(outside, root / "linked")
        bad("restore", "HEAD", "linked/n.md")
        assert not list(outside.iterdir())
        (root / "linked").unlink()
        good("commit", "Unlinked")
    finally:
        outside.rmdir()

    # A failed commit does not leave new files marked in the index.
    put("fresh.md", "fresh\n")
    index = git(root, "ls-files", "-s")
    git(root, "config", "user.name", "")
    assert "Not committed" in bad("commit", "No name")
    assert git(root, "ls-files", "-s") == index
    git(root, "config", "user.name", "Hematite Test")

    # Type, folder and size rules, with odd names, tracked files and exceptions.
    tracked = put("tracked.pdf", "v1")
    put("big-tracked.bin", b"x" * (MB + 1))
    good("commit", "Before rules")
    # Accept earlier ignore blocks without creating a second managed section.
    old = b"# spicule:begin (managed by Spicule, write your own rules below this block)\n# type wav\n*.wav\n# spicule:end\n"
    ignore.write_bytes(old + own)
    good("ignore", "type", ".pdf")
    assert b"# hematite:begin" in ignore.read_bytes()
    assert b"*.wav\n" in ignore.read_bytes() and b"spicule:" not in ignore.read_bytes()
    good("ignore", "folder", "Private stuff/")
    good("ignore", "size", str(MB))
    put("new.pdf", "x")
    put("keep.pdf", "x")
    put("Private stuff/a.md", "x")
    put("exact.bin", b"x" * MB)
    odd = ["big [1]*?.bin", "big\\ !x .bin ", "Sub/#big\nline.bin", "Große.bin"]
    for item in odd:
        put(item, b"x" * (MB + 1))
    tracked.write_text("v2")
    good("commit", "Rules")
    now = set(files())
    assert {"tracked.pdf", "big-tracked.bin", "keep.pdf", "exact.bin", "fresh.md"} <= now
    assert not {"new.pdf", "Private stuff/a.md", *odd} & now
    assert git(root, "show", "HEAD:tracked.pdf") == "v2"
    assert ignore.read_bytes().endswith(own)
    text = ignore.read_bytes()
    good("ignore", "refresh")
    assert ignore.read_bytes() == text
    assert "type pdf" in good("ignore") and "*.tmp" in good("ignore")
    assert "ignored" in bad("commit", "Ignored", "new.pdf")
    assert "No file" in bad("commit", "Typo", "missing.md")

    # Untracking an ignored file with Git itself sticks, and the file stays on disk.
    git(root, "rm", "-q", "--cached", "tracked.pdf")
    assert "staged for removal" in bad("commit", "Path", "tracked.pdf")
    good("commit", "Untrack")
    assert "tracked.pdf" not in files() and tracked.read_text() == "v2"

    # A file that shrinks is versioned on the next commit.
    put(odd[0], "small")
    good("commit", "Shrunk")
    assert odd[0] in files()
    for args in [("size", "0"), ("size", "-1"), ("size", "1k"), ("type", "a/b"), ("type", ""), ("folder", "../x"), ("nope", "x")]:
        bad("ignore", *args)
    good("ignore", "clear")
    assert ignore.read_bytes() == own
    mixed = old.replace(b"spicule:end", b"hematite:end") + own
    ignore.write_bytes(mixed)
    bad("ignore", "clear")
    assert ignore.read_bytes() == mixed
    ignore.write_bytes(b"# hematite:begin\n*.md\n")
    bad("ignore", "clear")
    assert ignore.read_bytes() == b"# hematite:begin\n*.md\n"
    ignore.write_bytes(own)
    bad("push")


def test_git_nested(run, root):
    """root is a plain folder inside another disposable repository."""
    for args in [("init",), ("status",), ("commit", "x"), ("ignore", "type", "pdf")]:
        r = run("git", *args)
        assert not r["ok"] and "another Git repository" in r["message"], (args, r)
    assert not (root / ".git").exists() and not (root / ".gitignore").exists()
