#!/usr/bin/env python3
"""Build IntentShield 1.2.4 from the signed 1.2.3 plugin and the hotfix.2 installer.

  build_release.py            build everything that is signed or derived from it
  build_release.py --finish   after IntentShield_UPDATE.sig is added: verify it, write SHA256SUMS

The private update key is never needed or read here; see ../1.2.0/SIGNING.md.
"""
import base64
import hashlib
import io
import pathlib
import subprocess
import sys
import tempfile
import zipfile

OLD, NEW = ("1.2.3", "12310"), ("1.2.4", "12410")
HERE = pathlib.Path(__file__).resolve().parent
PACK = HERE.parents[1]
SH = "DCPRO_IntentShield_OneClick_Install.sh"
MARK = b"\n__DCPRO_PAYLOAD_BELOW__\n"
TRIAL = "COPY_TO_KINDLE_ROOT/GhostGuardIntentTrial/"
PLUGIN = TRIAL + "dcprointentgate.koplugin/"
TOOLS = "COPY_TO_KINDLE_ROOT/.dcpro_intentshield/tools/"
VERSIONED = {"_meta.lua": 1, "global_shield.lua": 2, "main.lua": 2, "smart_update.lua": 2}
DATE = (2026, 12, 25, 0, 0, 0)
sha = lambda b: hashlib.sha256(b).hexdigest()


def read_zip(data):
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        return {n: z.read(n) for n in z.namelist()}


def make_zip(files):
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        for n, d in files.items():
            i = zipfile.ZipInfo(n, DATE)
            i.compress_type = zipfile.ZIP_DEFLATED
            i.external_attr = 0o644 << 16
            z.writestr(i, d)
    return out.getvalue()


def bump(data, count):
    old, new = OLD[0].encode(), NEW[0].encode()
    assert data.count(old) == count, f"expected {count} version strings, found {data.count(old)}"
    return data.replace(old, new)


def build():
    signed = read_zip((HERE.parent / OLD[0] / "IntentShield_UPDATE.zip").read_bytes())
    plugin = {n: bump(d, VERSIONED[n]) if n in VERSIONED else d for n, d in signed.items()}
    assert plugin["update-version.txt"] == (OLD[1] + "\n").encode()
    plugin["update-version.txt"] = (NEW[1] + "\n").encode()
    package = make_zip(plugin)
    (HERE / "IntentShield_UPDATE.zip").write_bytes(package)
    (HERE / "IntentShield_UPDATE.manifest").write_bytes(
        f"DCPRO-UPDATE-1\nsequence={NEW[1]}\nversion={NEW[0]}\nsha256={sha(package)}\nbytes={len(package)}\n".encode())

    header, encoded = (PACK / "hotfix" / OLD[0] / SH).read_bytes().split(MARK, 1)
    payload = read_zip(base64.b64decode(encoded))
    assert {n[len(PLUGIN):]: d for n, d in payload.items() if n.startswith(PLUGIN)} == signed
    payload.update({PLUGIN + n: d for n, d in plugin.items()})
    tool = TOOLS + "GhostGuard_IntentGate_INSTALL.tool"
    payload[tool] = bump(payload[tool], 1)
    names = [l.split(None, 1)[1] for l in payload[TRIAL + "SHA256SUMS"].decode().splitlines()]
    assert set(names) == set(plugin)
    payload[TRIAL + "SHA256SUMS"] = "".join(f"{sha(plugin[n])}  {n}\n" for n in names).encode()
    title = b"line 2 '1.2.3 Stable - Hotfix 2'"
    assert header.count(title) == 1
    header = bump(header.replace(title, b"line 2 '1.2.3 Stable'"), 5)
    installer = header + MARK + base64.encodebytes(make_zip(payload))
    (HERE / SH).write_bytes(installer)
    (HERE / SH).chmod(0o755)
    (HERE / f"DCPRO_IntentShield_{NEW[0]}_Stable_OneClick.zip").write_bytes(
        make_zip({SH: installer, "README.md": (HERE / "README.md").read_bytes()}))
    print("Built. Sign IntentShield_UPDATE.manifest, SHA256", sha((HERE / "IntentShield_UPDATE.manifest").read_bytes()))


def finish():
    payload = read_zip(base64.b64decode((HERE / SH).read_bytes().split(MARK, 1)[1]))
    with tempfile.NamedTemporaryFile() as pub:
        pub.write(payload[TOOLS + "IntentShield_UPDATE_RC.pub"])
        pub.flush()
        subprocess.run(["openssl", "dgst", "-sha256", "-verify", pub.name, "-signature",
                        str(HERE / "IntentShield_UPDATE.sig"), str(HERE / "IntentShield_UPDATE.manifest")], check=True)
    names = [SH, f"DCPRO_IntentShield_{NEW[0]}_Stable_OneClick.zip", "IntentShield_UPDATE.zip",
             "IntentShield_UPDATE.manifest", "IntentShield_UPDATE.sig", "README.md"]
    (HERE / "SHA256SUMS").write_text("".join(f"{sha((HERE / n).read_bytes())}  {n}\n" for n in names))
    print("Signature valid; SHA256SUMS written.")


finish() if sys.argv[1:] == ["--finish"] else build()
