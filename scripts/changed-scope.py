#!/usr/bin/env python3
"""Which crates or packages does a card gate build and test?

  changed-scope.py rust    prints "--workspace" or "-p crate -p crate"
  changed-scope.py swift   prints package names, separated by spaces
  changed-scope.py selftest

The changed files are the ones that differ from the merge base with develop
(committed or not) plus the new files that git does not track yet: a builder
never commits, so the working tree is what counts. When in doubt the scope is
everything. A wrong "nothing" would let a broken card pass.
"""
import json
import os
import subprocess
import sys
import tempfile

SWIFT_ALL = ["BastionKit", "MacApp", "PhoneApp"]
# Paths that cannot change what Rust or Swift builds.
NEUTRAL = ("docs/", "tasks/", "notes/", "review/", "research/", "design/", "conversation/")


def run(args, cwd):
    return subprocess.run(args, cwd=cwd, capture_output=True, text=True, check=True).stdout


def changed_files(root):
    """The changed paths, or None when git cannot tell (then: full scope)."""
    try:
        base = None
        # Work merges to develop. The promotions to main have one parent, so
        # its merge base with develop stays weeks old (30 Nov, seen on 22 Dec).
        for ref in ("origin/develop", "origin/main", "main"):
            try:
                base = run(["git", "merge-base", "HEAD", ref], root).strip()
                break
            except subprocess.CalledProcessError:
                continue
        if not base:
            return None
        diff = run(["git", "diff", "--name-only", "--no-renames", base], root)
        new = run(["git", "ls-files", "--others", "--exclude-standard"], root)
        return sorted(set((diff + new).split()))
    except (OSError, subprocess.CalledProcessError):
        return None


def is_neutral(path):
    return path.startswith(NEUTRAL) or ("/" not in path and path.endswith(".md"))


def rust_scope(root):
    files = changed_files(root)
    if files is None:
        return "--workspace"
    try:
        meta = json.loads(run(["cargo", "metadata", "--no-deps", "--format-version", "1", "--offline"], os.path.join(root, "engine")))
    except (OSError, subprocess.CalledProcessError, ValueError):
        return "--workspace"
    by_dir = {}
    deps = {}  # crate -> crates it depends on inside the workspace
    for p in meta["packages"]:
        by_dir[os.path.relpath(os.path.dirname(p["manifest_path"]), os.path.realpath(root))] = p["name"]
    names = set(by_dir.values())
    for p in meta["packages"]:
        deps[p["name"]] = {d["name"] for d in p["dependencies"] if d["name"] in names}
    hit = set()
    for f in files:
        if is_neutral(f) or f.startswith("apple/"):
            continue
        parts = f.split("/")
        crate = by_dir.get("/".join(parts[:2])) if parts[0] == "engine" and len(parts) > 2 else None
        if crate is None:
            return "--workspace"  # lockfile, schema, migrations, tests, scripts, unknown
        hit.add(crate)
    if not hit:
        return "--workspace"
    grew = True
    while grew:
        grew = False
        for crate, needs in deps.items():
            if crate not in hit and needs & hit:
                hit.add(crate)
                grew = True
    return " ".join("-p " + c for c in sorted(hit))


def swift_scope(root):
    files = changed_files(root)
    if files is None:
        return " ".join(SWIFT_ALL)
    hit = set()
    for f in files:
        if is_neutral(f) or f.startswith("engine/"):
            continue
        parts = f.split("/")
        pkg = parts[1] if parts[0] == "apple" and len(parts) > 2 else None
        if pkg == "BastionKit":
            return " ".join(SWIFT_ALL)  # MacApp and PhoneApp depend on it
        if pkg not in ("MacApp", "PhoneApp"):
            return " ".join(SWIFT_ALL)
        hit.add(pkg)
    if not hit:
        return " ".join(SWIFT_ALL)
    return " ".join(p for p in SWIFT_ALL if p in hit)


def selftest():
    def sh(cwd, *args):
        subprocess.run(args, cwd=cwd, check=True, capture_output=True)

    def put(root, path, text="x\n"):
        full = os.path.join(root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w") as f:
            f.write(text)

    def repo(tmp, branch):
        root = os.path.join(tmp, branch)
        os.makedirs(root)
        sh(root, "git", "init", "-q", "-b", branch)
        sh(root, "git", "config", "user.email", "t@t")
        sh(root, "git", "config", "user.name", "t")
        put(root, "engine/Cargo.toml", '[workspace]\nmembers = ["base", "mid", "leaf"]\nresolver = "2"\n')
        crates = {"base": "", "mid": 'bastion-base = { path = "../base" }\n', "leaf": 'bastion-mid = { path = "../mid" }\n'}
        for name, dep in crates.items():
            put(root, f"engine/{name}/Cargo.toml", f'[package]\nname = "bastion-{name}"\nversion = "0.0.0"\nedition = "2021"\n[dependencies]\n{dep}')
            put(root, f"engine/{name}/src/lib.rs", "")
        for f in ("proto/a.proto", "tests/t.py", "docs/a.md", "README.md", "apple/BastionKit/Sources/a.swift", "apple/MacApp/Sources/a.swift", "apple/PhoneApp/Sources/a.swift"):
            put(root, f)
        sh(root, "git", "add", "-A")
        sh(root, "git", "commit", "-qm", "base")
        return root

    bad = []

    def check(label, got, want):
        if got != want:
            bad.append(f"{label}: got {got!r}, want {want!r}")

    with tempfile.TemporaryDirectory() as tmp:
        r = repo(tmp, "main")
        sh(r, "git", "checkout", "-qb", "card")
        check("unchanged", rust_scope(r), "--workspace")
        put(r, "docs/a.md", "y\n")
        check("docs only", rust_scope(r), "--workspace")
        check("docs only swift", swift_scope(r), "BastionKit MacApp PhoneApp")
        put(r, "engine/leaf/src/lib.rs", "// y\n")
        check("leaf", rust_scope(r), "-p bastion-leaf")
        put(r, "engine/base/src/new.rs", "")  # untracked
        check("untracked base", rust_scope(r), "-p bastion-base -p bastion-leaf -p bastion-mid")
        sh(r, "git", "checkout", "-q", "--", "engine")
        os.remove(os.path.join(r, "engine/base/src/new.rs"))
        put(r, "engine/mid/src/lib.rs", "// y\n")
        sh(r, "git", "commit", "-qam", "mid")  # committed since the base counts
        check("mid committed", rust_scope(r), "-p bastion-leaf -p bastion-mid")
        put(r, "apple/MacApp/Sources/a.swift", "y\n")
        check("rust ignores apple", rust_scope(r), "-p bastion-leaf -p bastion-mid")
        for path in ("engine/Cargo.toml", "proto/a.proto", "tests/t.py"):
            put(r, path, "y\n")
            check(path, rust_scope(r), "--workspace")
            sh(r, "git", "checkout", "-q", "--", path)
        # Swift
        sh(r, "git", "checkout", "-q", "main")
        sh(r, "git", "checkout", "-q", "-b", "swift")
        put(r, "apple/MacApp/Sources/a.swift", "y\n")
        check("macapp", swift_scope(r), "MacApp")
        put(r, "engine/leaf/src/lib.rs", "// z\n")
        check("swift ignores engine", swift_scope(r), "MacApp")
        put(r, "apple/BastionKit/Sources/a.swift", "y\n")
        check("bastionkit", swift_scope(r), "BastionKit MacApp PhoneApp")
        sh(r, "git", "checkout", "-q", "--", "apple")
        put(r, "tests/t.py", "y\n")
        check("swift tests/", swift_scope(r), "BastionKit MacApp PhoneApp")
        # Work merges to develop: what is there already is no change of this one, however old main is.
        sh(r, "git", "checkout", "-q", "-f", "main")
        sh(r, "git", "checkout", "-q", "-b", "merged")
        put(r, "engine/base/src/lib.rs", "// merged\n")
        put(r, "apple/BastionKit/Sources/a.swift", "merged\n")
        sh(r, "git", "commit", "-qam", "merged")
        sh(r, "git", "update-ref", "refs/remotes/origin/develop", "HEAD")
        put(r, "engine/leaf/src/lib.rs", "// y\n")
        put(r, "apple/PhoneApp/Sources/a.swift", "y\n")
        check("since develop", rust_scope(r), "-p bastion-leaf")
        check("since develop swift", swift_scope(r), "PhoneApp")
        # No base branch: full scope.
        n = repo(tmp, "other")
        put(n, "engine/leaf/src/lib.rs", "// y\n")
        check("no base rust", rust_scope(n), "--workspace")
        check("no base swift", swift_scope(n), "BastionKit MacApp PhoneApp")
    for line in bad:
        print("FAIL", line)
    if bad:
        return 1
    print("changed-scope selftest ok")
    return 0


def main():
    root = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
    cmd = sys.argv[1] if len(sys.argv) == 2 else ""
    if cmd == "rust":
        print(rust_scope(root))
    elif cmd == "swift":
        print(swift_scope(root))
    elif cmd == "selftest":
        sys.exit(selftest())
    else:
        print(__doc__, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
