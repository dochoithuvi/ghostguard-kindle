#!/usr/bin/env python3
"""Release gate for 1.2.4. Refuses to pass without a valid production signature.

--unsigned checks everything else before signing, using a throwaway key for the OTA run.
"""
import base64
import hashlib
import io
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

UNSIGNED = sys.argv[1:] == ["--unsigned"]
HERE = pathlib.Path(__file__).resolve().parent
PREV = HERE.parent / "1.2.3"
SH = "DCPRO_IntentShield_OneClick_Install.sh"
MARK = b"\n__DCPRO_PAYLOAD_BELOW__\n"
TRIAL = "COPY_TO_KINDLE_ROOT/GhostGuardIntentTrial/"
PLUGIN = TRIAL + "dcprointentgate.koplugin/"
TOOLS = "COPY_TO_KINDLE_ROOT/.dcpro_intentshield/tools/"
sha = lambda b: hashlib.sha256(b).hexdigest()


def read_zip(data):
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        assert z.testzip() is None and len(z.namelist()) == len(set(z.namelist()))
        return {n: z.read(n) for n in z.namelist()}


def split(path):
    header, encoded = path.read_bytes().split(MARK, 1)
    return header, read_zip(base64.b64decode(encoded))


header, files = split(HERE / SH)
_, prev_files = split(PREV / SH)
new = read_zip((HERE / "IntentShield_UPDATE.zip").read_bytes())
old = read_zip((PREV / "IntentShield_UPDATE.zip").read_bytes())

# Plugin: the signed 1.2.3 code with nothing but the version changed.
assert len(new) == 23 and set(new) == set(old)
assert {n for n in new if new[n] != old[n]} == {"_meta.lua", "main.lua", "global_shield.lua", "smart_update.lua", "update-version.txt"}
for n in new:
    if n != "update-version.txt":
        assert new[n].replace(b"1.2.4", b"1.2.3") == old[n], n
assert new["update-version.txt"] == b"12410\n"
assert new == {n[len(PLUGIN):]: d for n, d in files.items() if n.startswith(PLUGIN)}

# Installer: consistent, only expected payload changes, no secrets.
subprocess.run(["sh", "-n"], input=header, check=True)
assert b"1.2.4 Stable" in header and b"1.2.3" not in header and b"Hotfix" not in header
changed = {n for n in files if files[n] != prev_files.get(n)}
assert set(files) == set(prev_files)
assert {n for n in changed if not n.startswith(PLUGIN)} == {TRIAL + "SHA256SUMS", TOOLS + "GhostGuard_IntentGate_INSTALL.tool"}
for manifest, prefix, expected in [("SHA256SUMS", PLUGIN, 23), ("BOOT_SHA256SUMS", TRIAL, 2)]:
    lines = files[TRIAL + manifest].decode().splitlines()
    assert len(lines) == expected
    for line in lines:
        digest, n = line.split(None, 1)
        assert sha(files[prefix + n]) == digest, n
for n, d in files.items():
    assert not re.search(rb"-----BEGIN (?:RSA |EC |ENCRYPTED )?PRIVATE KEY-----", d), n
    assert not n.endswith(("license.key", "database.json")), n
    if n.endswith((".sh", ".tool")):
        subprocess.run(["sh", "-n"], input=d, check=True)
oneclick = read_zip((HERE / "DCPRO_IntentShield_1.2.4_Stable_OneClick.zip").read_bytes())
assert oneclick == {SH: (HERE / SH).read_bytes(), "README.md": (HERE / "README.md").read_bytes()}

# OTA manifest.
pkg = (HERE / "IntentShield_UPDATE.zip").read_bytes()
manifest = (HERE / "IntentShield_UPDATE.manifest").read_bytes()
assert manifest == f"DCPRO-UPDATE-1\nsequence=12410\nversion=1.2.4\nsha256={sha(pkg)}\nbytes={len(pkg)}\n".encode()

with tempfile.TemporaryDirectory() as t:
    t = pathlib.Path(t)
    pub, sig = t / "update.pub", t / "update.sig"
    if UNSIGNED:
        key = t / "test-only.pem"
        subprocess.run(["openssl", "genpkey", "-quiet", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:3072", "-out", str(key)], check=True)
        pub.write_bytes(subprocess.check_output(["openssl", "pkey", "-in", str(key), "-pubout"]))
        subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(key), "-out", str(sig), str(HERE / "IntentShield_UPDATE.manifest")], check=True)
    else:
        pub.write_bytes(files[TOOLS + "IntentShield_UPDATE_RC.pub"])
        sig.write_bytes((HERE / "IntentShield_UPDATE.sig").read_bytes())
        subprocess.run(["sha256sum", "-c", "SHA256SUMS"], cwd=HERE, check=True)
        assert len((HERE / "SHA256SUMS").read_text().splitlines()) == 6
    assert sig.stat().st_size == 384
    subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(pub), "-signature", str(sig), str(HERE / "IntentShield_UPDATE.manifest")], check=True)

    # Apply the update with the updater already on customers' devices (from 1.2.3).
    def device(name):
        root = t / name
        kr, tools, state = root / "koreader", root / ".dcpro_intentshield/tools", root / ".dcpro_intentshield/update-state"
        p = kr / "plugins/dcprointentgate.koplugin"
        for d in (p / "keys", p / "guide", tools, state):
            d.mkdir(parents=True)
        (kr / "koreader.sh").touch()
        (kr / "luajit").symlink_to(shutil.which("luajit"))
        for n, d in old.items():
            (p / n).write_bytes(d)
        (p / "license.key").write_text("LICENSE")
        tool = tools / "IntentShield_UPDATE.tool"
        tool.write_bytes(prev_files[TOOLS + "IntentShield_UPDATE.tool"].replace(b"/mnt/us", str(root).encode()))
        shutil.copy(pub, tools / "IntentShield_UPDATE_RC.pub")
        (state / "manifest").write_bytes(manifest)
        shutil.copy(sig, state / "signature")
        (state / "plugin.zip").write_bytes(pkg)
        (state / "ready").write_text("12410\n")
        return p, state, lambda: subprocess.run(["sh", str(tool), "apply", str(kr)]).returncode
    p, state, apply = device("good")
    assert apply() == 0 and {n: (p / n).read_bytes() for n in new} == new
    assert (p / "license.key").read_text() == "LICENSE" and (state / "result").read_text() == "INSTALLED 12410 1.2.4\n"
    p, state, apply = device("tampered")
    (state / "plugin.zip").write_bytes(pkg[:-1] + b"X")
    assert apply() != 0 and (p / "update-version.txt").read_bytes() == b"12310\n"
    p, state, apply = device("forged")
    (state / "manifest").write_bytes(manifest.replace(b"1.2.4", b"1.2.5"))
    assert apply() != 0 and (p / "update-version.txt").read_bytes() == b"12310\n"

    # Earlier behaviour suites against the new plugin.
    target = t / "plugin"
    for n, d in new.items():
        (target / n).parent.mkdir(parents=True, exist_ok=True)
        (target / n).write_bytes(d)
    subprocess.run(["lua5.4", str(PREV / "test_persistence.lua"), str(target)], check=True)
    recovery = (HERE.parent / "1.2.1/test_recovery.lua").read_text()
    recovery = recovery.replace("local stubs={", "local stubs={logger={warn=function()end},", 1)
    recovery = recovery.replace("S.active=true; S.gate=", "S.active=true; S.rawOwned=function()return true end; S.gate=", 1)
    (t / "recovery.lua").write_text(recovery)
    subprocess.run(["lua5.4", str(t / "recovery.lua"), str(target)], check=True)

print("PASS (UNSIGNED: not releasable)" if UNSIGNED else "PASS: signed 1.2.4 release")
