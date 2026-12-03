#!/usr/bin/env python3
"""Isolated hook tests. No actual Kindle paths, KPM calls or installer writes."""
import hashlib
import pathlib
import subprocess
import tempfile

base = pathlib.Path(__file__).resolve().parents[1] / "packages/intentshield/kpm"
with tempfile.TemporaryDirectory() as td:
    root = pathlib.Path(td)
    kindle = root / "kindle"
    pkg = root / "pkg"
    pkg.mkdir()
    script = pkg / "install.sh"
    script.write_text((base/"install.sh").read_text().replace("ROOT=/mnt/us", "ROOT=" + str(kindle), 1))
    sh = pkg / "DCPRO_IntentShield_OneClick_Install.sh"
    cur = kindle/"koreader/plugins/dcprointentgate.koplugin/update-version.txt"
    called = pkg/"called"
    (pkg/"sequence.txt").write_text("12310\n")
    def fake(rc=0):
        sh.write_text("#!/bin/sh\n: > called\n" + ("exit 1\n" if rc else f"mkdir -p '{cur.parent}'\nprintf '12310\\n' > '{cur}'\n"))
        (pkg/"installer.sha256").write_text(hashlib.sha256(sh.read_bytes()).hexdigest()+"  "+sh.name+"\n")
    def check(ok, executed):
        called.unlink(missing_ok=True)
        p = subprocess.run(["sh", str(script)], capture_output=True, text=True)
        assert (p.returncode == 0) == ok and called.exists() == executed, p.stdout+p.stderr
    fake()
    check(False, False)  # no KOReader
    (kindle/"koreader/plugins").mkdir(parents=True)
    (kindle/"koreader/koreader.sh").touch()
    (kindle/"extensions/koreader/plugins").mkdir(parents=True)
    (kindle/"extensions/koreader/koreader.sh").touch()
    check(False, False)  # ambiguous roots
    (kindle/"extensions/koreader/koreader.sh").unlink()
    cur.parent.mkdir()
    cur.write_text("12410\n")
    check(False, False)  # stale KPM index cannot downgrade OTA
    cur.write_text("invalid\n")
    check(False, False)
    cur.write_text("12310\n")
    sh.write_text("tampered\n")
    check(False, False)
    fake(1)
    check(False, True)  # propagate failed OneClick
    fake()
    cur.write_text("12210\n")
    check(True, True)
    check(True, True)  # repair same release
    assert cur.read_text() == "12310\n"
    subprocess.run(["sh", str(base/"uninstall.sh")], check=True)
    assert cur.exists()
print("PASS: KPM preflight, dependency layout, checksum, downgrade guard, failure propagation, upgrade and non-destructive removal")
