"""Run Node fixtures on Linux without inherited credentials or sockets."""
import ctypes as c
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

root = Path(__file__).resolve().parent
node = shutil.which("node")
version = subprocess.check_output([node, "--version"], env={}).strip() if node else b""
if not version.startswith(b"v24."):
    sys.exit("Node 24 required")


def deny_network():
    libc = c.CDLL(None)
    sec = c.CDLL("libseccomp.so.2")
    sec.seccomp_init.restype = c.c_void_p
    ctx = c.c_void_p(sec.seccomp_init(0x7fff0000))  # SCMP_ACT_ALLOW
    if not ctx or libc.prctl(38, 1, 0, 0, 0):  # PR_SET_NO_NEW_PRIVS
        raise RuntimeError("cannot initialize network isolation")
    for name in (b"socket", b"connect", b"io_uring_setup"):
        nr = sec.seccomp_syscall_resolve_name(name)
        if nr < 0 or sec.seccomp_rule_add(ctx, 0x50001, nr, 0):  # EPERM
            raise RuntimeError("cannot deny " + name.decode())
    if sec.seccomp_load(ctx):
        raise RuntimeError("cannot install network filter")


with tempfile.TemporaryDirectory() as tmp:
    args = [node, "--permission", f"--allow-fs-read={tmp}", f"--allow-fs-write={tmp}"]
    for path in (root, "release-please-config.json", ".release-please-manifest.json",
                 ".github/workflows/release-please.yml"):
        args.append(f"--allow-fs-read={path}")
    # Prove the sandbox is active before loading any third-party code.
    probe = """
      const assert = require('node:assert/strict')
      assert.equal(process.permission.has('child'), false)
      assert.equal(process.permission.has('fs.read', '/etc/passwd'), false)
      assert.equal(process.permission.has('fs.write', process.cwd()), false)
      const socket = require('node:dgram').createSocket('udp4')
      socket.on('error', error => assert.equal(error.code, 'EPERM'))
      socket.bind(0, '127.0.0.1', () => assert.fail('network available'))
    """
    subprocess.run([*args, "-e", probe], check=True, env={}, preexec_fn=deny_network,
                   stdin=subprocess.DEVNULL, timeout=10)
    if sys.argv[1:] == ["bundles"]:
        # Verify object contents before materializing only the pinned trees.
        for name, pin in (
            ("app", "acaece7d8da19e4b5d04e168913c70a76932682e"),
            ("release", "27f1e904f8f8f51ba798e71484ab92895a74d0dc"),
        ):
            git = ["git", "--no-replace-objects", "-C", f".tools/release/{name}"]
            env = {"PATH": os.environ["PATH"], "GIT_NO_LAZY_FETCH": "1",
                   "GIT_CONFIG_NOSYSTEM": "1", "HOME": tmp}
            subprocess.run(git + ["fsck", "--full", pin], env=env, check=True)
            dest = Path(tmp, name)
            dest.mkdir()
            with tempfile.TemporaryFile() as archive:
                subprocess.run(git + ["archive", pin], env=env, stdout=archive, check=True)
                archive.seek(0)
                with tarfile.open(fileobj=archive) as tree:
                    tree.extractall(dest, filter="data")
            (dest / "pin").write_text(pin)
        cases = [["actions.cjs", name, mode] for name in ("app", "release")
                 for mode in ("missing", "denied")]
        cases.append(["actions.cjs", "app", "success"])
    elif not sys.argv[1:]:
        cases = [["manifest.cjs"]]
    else:
        sys.exit("expected no arguments or bundles")
    failed = False
    for script, *case in cases:
        result = subprocess.run([*args, root / script, *case], env={"HOME": tmp, "TMPDIR": tmp},
                                stdin=subprocess.DEVNULL, preexec_fn=deny_network, timeout=90)
        if result.returncode:
            failed = True
    sys.exit(int(failed))
