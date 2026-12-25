#!/usr/bin/env python3
"""Release gate for 1.2.4, an installer-only Stable release.

The plugin and its OTA package are the 1.2.3 ones, byte for byte, so the production
signature made for 1.2.3 stays valid and Smart Update keeps working.
"""
import base64
import hashlib
import io
import pathlib
import shutil
import subprocess
import tempfile
import zipfile

HERE = pathlib.Path(__file__).resolve().parent
PREV = HERE.parent / "1.2.3"
SH = "DCPRO_IntentShield_OneClick_Install.sh"
MARK = b"\n__DCPRO_PAYLOAD_BELOW__\n"
PLUGIN = "COPY_TO_KINDLE_ROOT/GhostGuardIntentTrial/dcprointentgate.koplugin/"
TOOLS = "COPY_TO_KINDLE_ROOT/.dcpro_intentshield/tools/"
OTA = ["IntentShield_UPDATE.zip", "IntentShield_UPDATE.manifest", "IntentShield_UPDATE.sig"]


def read_zip(data):
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        assert z.testzip() is None and len(z.namelist()) == len(set(z.namelist()))
        return {n: z.read(n) for n in z.namelist()}


subprocess.run(["sha256sum", "-c", "SHA256SUMS"], cwd=HERE, check=True)
assert len((HERE / "SHA256SUMS").read_text().splitlines()) == 6
for n in OTA:
    assert (HERE / n).read_bytes() == (PREV / n).read_bytes(), n

header, payload = (HERE / SH).read_bytes().split(MARK, 1)
assert payload == (PREV / SH).read_bytes().split(MARK, 1)[1]
subprocess.run(["sh", "-n"], input=header, check=True)
assert b"1.2.4 Stable" in header and b"1.2.3" not in header and b"Hotfix" not in header
files = read_zip(base64.b64decode(payload))
new = read_zip((HERE / OTA[0]).read_bytes())
assert new == {n[len(PLUGIN):]: d for n, d in files.items() if n.startswith(PLUGIN)}
assert read_zip((HERE / "DCPRO_IntentShield_1.2.4_Stable_OneClick.zip").read_bytes()) == {
    SH: (HERE / SH).read_bytes(), "README.md": (HERE / "README.md").read_bytes()}

with tempfile.TemporaryDirectory() as t:
    t = pathlib.Path(t)
    pub = t / "production.pub"
    pub.write_bytes(files[TOOLS + "IntentShield_UPDATE_RC.pub"])
    subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(pub), "-signature", str(HERE / OTA[2]), str(HERE / OTA[1])], check=True)

    # A 1.2.2 device applies the feed of this release with the updater it already has.
    old = read_zip((HERE.parent / "1.2.2/IntentShield_UPDATE.zip").read_bytes())
    def device(name, package):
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
        tool.write_bytes(files[TOOLS + "IntentShield_UPDATE.tool"].replace(b"/mnt/us", str(root).encode()))
        shutil.copy(pub, tools / "IntentShield_UPDATE_RC.pub")
        shutil.copy(HERE / OTA[1], state / "manifest")
        shutil.copy(HERE / OTA[2], state / "signature")
        (state / "plugin.zip").write_bytes(package)
        (state / "ready").write_text("12310\n")
        return p, subprocess.run(["sh", str(tool), "apply", str(kr)]).returncode
    pkg = (HERE / OTA[0]).read_bytes()
    p, rc = device("good", pkg)
    assert rc == 0 and {n: (p / n).read_bytes() for n in new} == new and (p / "license.key").read_text() == "LICENSE"
    p, rc = device("tampered", pkg[:-1] + b"X")
    assert rc != 0 and (p / "update-version.txt").read_bytes() == b"12210\n"
print("PASS: 1.2.4 installer, unchanged signed 1.2.3 plugin, OTA from 1.2.2")
