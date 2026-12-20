"""Integration test of the Git command sequence using isolated local repositories.

No Unreal Engine or remote network service is required. This tests the Git
behavior, not Unreal's C++ API, editor integration, or Windows process quoting.
"""
from pathlib import Path
import tempfile
import subprocess

QUERY = "--format=%(HEAD)%09%(upstream:remotename)%09%(upstream:remoteref)%09END"
FLAGS = ["--progress", "--porcelain", "--no-force", "--no-follow-tags"]


def git(repo, *args, ok=True):
    result = subprocess.run(["git", "-C", str(repo), *args], text=True, capture_output=True)
    if ok:
        assert result.returncode == 0, (args, result.stderr, result.stdout)
    return result


def commit(repo, msg):
    git(repo, "commit", "--allow-empty", "-m", msg)


def push(repo):
    rows = git(repo, "for-each-ref", QUERY, "refs/heads").stdout.splitlines()
    current = next((row.split("\t") for row in rows if row.startswith("*\t")), [])
    if len(current) != 4 or current[3] != "END":
        return False
    _, remote, ref, _ = current
    if not remote and not ref:
        params = ["--set-upstream", "--", "origin", "HEAD"]
    else:
        if not remote or remote == "." or not ref.startswith("refs/heads/") or any(c in remote + ref for c in '"\\'):
            return False
        params = ["--", remote, "HEAD:" + ref]
    return git(repo, "-c", "lfs.forceprogress=true", "push", *FLAGS, *params, ok=False).returncode == 0


def head(repo, ref="HEAD"):
    return git(repo, "rev-parse", ref).stdout.strip()


def init(repo, bare=False):
    repo.mkdir()
    git(repo, "init", "--bare" if bare else "-b", *(["main"] if not bare else []))
    if not bare:
        git(repo, "config", "user.name", "Integration test")
        git(repo, "config", "user.email", "test@example.invalid")


with tempfile.TemporaryDirectory(prefix="native-git-push-") as temp:
    root = Path(temp)
    repo, remote, second = root / "repo", root / "remote", root / "second"
    init(repo)
    init(remote, bare=True)
    assert not push(repo)
    print("PASS: unborn branch rejected")
    commit(repo, "initial")
    assert not push(repo)
    print("PASS: missing origin rejected")
    git(repo, "remote", "add", "origin", str(remote))
    assert push(repo)
    assert head(repo) == head(remote, "refs/heads/main")
    assert git(repo, "config", "branch.main.remote").stdout.strip() == "origin"
    assert git(repo, "config", "branch.main.merge").stdout.strip() == "refs/heads/main"
    print("PASS: initial push and upstream setup")
    commit(repo, "next")
    assert push(repo)
    assert head(repo) == head(remote, "refs/heads/main")
    print("PASS: subsequent push")
    assert push(repo)
    print("PASS: already up to date")
    (repo / "uncommitted.txt").write_text("unchanged")
    assert push(repo)
    assert (repo / "uncommitted.txt").read_text() == "unchanged"
    assert git(repo, "status", "--porcelain").stdout.strip() == "?? uncommitted.txt"
    print("PASS: uncommitted changes untouched")
    git(repo, "update-ref", "-d", "refs/remotes/origin/main")
    assert push(repo)
    print("PASS: configured upstream with missing tracking ref")
    git(repo, "branch", "never-push")
    git(repo, "config", "remote.origin.push", "+refs/heads/*:refs/heads/*")
    assert push(repo)
    assert git(remote, "show-ref", "--verify", "refs/heads/never-push", ok=False).returncode != 0
    git(repo, "config", "--unset", "remote.origin.push")
    print("PASS: unrelated branch not pushed even with wildcard remote.push")
    git(repo, "switch", "--detach")
    assert not push(repo)
    git(repo, "switch", "main")
    print("PASS: detached HEAD rejected")
    init(second)
    git(second, "remote", "add", "origin", str(remote))
    git(second, "fetch", "origin", "main")
    git(second, "reset", "--hard", "origin/main")
    commit(second, "remote-only")
    git(second, "push", "origin", "main")
    commit(repo, "local-only")
    remote_head = head(remote, "refs/heads/main")
    assert not push(repo)
    assert head(remote, "refs/heads/main") == remote_head
    print("PASS: non-fast-forward rejected, remote unchanged")
    alt = root / "alternate"
    init(alt, bare=True)
    git(repo, "remote", "add", "other", str(alt))
    git(repo, "push", "--set-upstream", "other", "HEAD:other-branch")
    commit(repo, "alternate target")
    assert push(repo)
    assert head(alt, "refs/heads/other-branch") == head(repo)
    assert head(remote, "refs/heads/main") == remote_head
    print("PASS: configured remote and differently named upstream respected")
