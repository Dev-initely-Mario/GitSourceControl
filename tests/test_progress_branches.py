"""Integration tests of Git commands against disposable local repositories.

Tests Git behavior and parsing of emitted CR/LF-delimited output.
Does not compile Unreal C++ or execute the Windows reboot helper.
"""
import subprocess
import tempfile
from pathlib import Path

def run(repo, *args, check=True, **kwargs):
    result = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, **kwargs)
    if check:
        assert result.returncode == 0, (args, result.stderr)
    return result

def git(repo, *args):
    return run(repo, *args).stdout.decode("utf-8").strip()

def setup(repo, bare=False):
    repo.mkdir()
    git(repo, "init", "--bare" if bare else "-b", *(["main"] if not bare else []))
    if not bare:
        git(repo, "config", "user.name", "Integration test")
        git(repo, "config", "user.email", "test@example.invalid")

def clean(repo):
    return not git(repo, "status", "--porcelain=v1", "--untracked-files=no") and not git(
        repo, "status", "--porcelain=v1", "--untracked-files=all", "--", ".", ":(exclude,top,literal)Plugins/GitSourceControl")

def refs(repo):
    query = "--format=%(HEAD)%09%(refname)%09%(symref)%09END"
    data = run(repo, "for-each-ref", query, "refs/heads", "refs/remotes/origin").stdout.decode()
    return [s.split("\t") for s in data.splitlines() if s.endswith("\tEND")]

def switch(repo, target):
    assert clean(repo)
    git(repo, "show-ref", "--verify", target)
    run(repo, "cat-file", "-e", target + ":Test.uproject")
    assert not git(repo, "diff", "--name-only", "HEAD", target, "--", "Plugins/GitSourceControl")
    if target.startswith("refs/heads/"):
        git(repo, "switch", "--no-guess", "--", target.removeprefix("refs/heads/"))
    else:
        git(repo, "switch", "--no-guess", "--create", target.removeprefix("refs/remotes/origin/"), "--track", target)

with tempfile.TemporaryDirectory(prefix="native-git-v2-") as directory:
    root = Path(directory)
    repo, remote = root / "repo", root / "remote"
    setup(repo)
    setup(remote, bare=True)
    (repo / "Test.uproject").write_text("{}")
    (repo / ".gitignore").write_text("Saved/\n")
    git(repo, "lfs", "install", "--local")
    git(repo, "lfs", "track", "*.bin")
    (repo / "sample.bin").write_bytes(b"0123456789" * 10000)
    git(repo, "add", ".")
    git(repo, "commit", "-m", "test LFS")
    git(repo, "remote", "add", "origin", remote.as_uri())

    p = run(repo, "-c", "lfs.forceprogress=true", "push", "--progress", "--porcelain",
            "--no-force", "--no-follow-tags", "--set-upstream", "--", "origin", "HEAD")
    lines = (p.stdout + b"\n" + p.stderr).decode().splitlines()
    assert any("Uploading LFS objects:" in line and "100%" in line for line in lines), lines
    assert any("Writing objects:" in line and "100%" in line for line in lines), lines
    print("PASS: real LFS and Git transfer progress with stdout/stderr redirected")

    git(repo, "push", "origin", "HEAD:refs/heads/feature/one")
    # Simulate fresh branch created elsewhere which is not yet locally tracked.
    git(repo, "update-ref", "-d", "refs/remotes/origin/feature/one")
    git(repo, "fetch", "--progress", "--prune", "--no-tags", "--no-recurse-submodules",
        "origin", "+refs/heads/*:refs/remotes/origin/*")
    assert any(r[1] == "refs/remotes/origin/feature/one" for r in refs(repo))
    assert any(r[0] == "*" and r[1] == "refs/heads/main" for r in refs(repo))
    print("PASS: fetch discovers remote branch and current local branch")
    
    plugin = repo / "Plugins/GitSourceControl"
    plugin.mkdir(parents=True)
    (plugin / "untracked.uplugin").write_text("{}")
    assert clean(repo)
    print("PASS: untracked installed plugin alone does not block a switch")

    (repo / "new_asset.uasset").write_text("new")
    assert not clean(repo)
    (repo / "new_asset.uasset").unlink()
    (repo / "Test.uproject").write_text('{"modified":true}')
    assert not clean(repo)
    git(repo, "restore", "Test.uproject")
    print("PASS: tracked modifications and untracked project assets block switching")

    switch(repo, "refs/remotes/origin/feature/one")
    assert git(repo, "branch", "--show-current") == "feature/one"
    assert git(repo, "config", "branch.feature/one.remote") == "origin"
    print("PASS: remote branch creates and checks out local tracking branch")
    
    switch(repo, "refs/heads/main")
    assert git(repo, "branch", "--show-current") == "main"
    assert (plugin / "untracked.uplugin").exists()
    print("PASS: switch to local branch leaves installed plugin untouched")

    git(repo, "switch", "-c", "no-project")
    git(repo, "rm", "Test.uproject")
    git(repo, "commit", "-m", "remove project")
    git(repo, "switch", "main")
    assert run(repo, "cat-file", "-e", "refs/heads/no-project:Test.uproject", check=False).returncode != 0
    print("PASS: detects branch lacking the project file")

    git(repo, "switch", "-c", "changes-plugin")
    git(repo, "add", "Plugins/GitSourceControl")
    git(repo, "commit", "-m", "track plugin")
    git(repo, "switch", "main")
    assert git(repo, "diff", "--name-only", "HEAD", "refs/heads/changes-plugin",
               "--", "Plugins/GitSourceControl")
    print("PASS: detects target branch changes to the installed plugin")
