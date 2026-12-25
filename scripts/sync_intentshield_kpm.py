#!/usr/bin/env python3
"""Build a versioned KPM package from the exact public Latest Stable release.
No private signing keys, no changes to the released OneClick or OTA payload.
"""
import base64
import gzip
import hashlib
import io
import json
import pathlib
import re
import subprocess
import tarfile
import tempfile
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
REPO = "dochoithuvi/ghostguard-kindle"
BASE = ROOT / "packages/intentshield/kpm"
SH = "DCPRO_IntentShield_OneClick_Install.sh"
ANCHOR_COMMIT = "7acd476638f8f31745865bcf81713c19ae5a434b"
ANCHOR_PATH = "packages/intentshield/releases/1.2.3/" + SH
PUB = "COPY_TO_KINDLE_ROOT/.dcpro_intentshield/tools/IntentShield_UPDATE_RC.pub"
PLUGIN = "COPY_TO_KINDLE_ROOT/GhostGuardIntentTrial/dcprointentgate.koplugin/"
DEPS = [{"id": "koreader", "min": [2026, 3, 0]}]
PLATFORMS = ["kindlepw2", "kindlehf"]
DESCRIPTION = "Official DCPRO IntentShield full OneClick installer for supported jailbroken Kindle models. KOReader, ZenOS, ZenFM and Kindle Library; existing valid license required for protection."

def run(*args):
    return subprocess.check_output(args, cwd=ROOT)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def payload(sh):
    _, encoded = sh.split(b"\n__DCPRO_PAYLOAD_BELOW__\n", 1)
    with zipfile.ZipFile(io.BytesIO(base64.b64decode(encoded))) as z:
        require(z.testzip() is None and len(z.namelist()) == len(set(z.namelist())), "invalid embedded ZIP")
        return {n: z.read(n) for n in z.namelist() if not n.endswith("/")}

def make_tar(files):
    out = io.BytesIO()
    with gzip.GzipFile(fileobj=out, mode="wb", mtime=0, filename="") as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as tar:
            for name, data in sorted(files.items()):
                info = tarfile.TarInfo(name)
                info.size = len(data)
                info.mode = 0o755 if name.endswith(".sh") else 0o644
                info.mtime = 0
                tar.addfile(info, io.BytesIO(data))
    return out.getvalue()

def encoded_json(obj):
    return (json.dumps(obj, indent=2, ensure_ascii=False) + "\n").encode()

def main():
    release = json.loads(run("gh", "api", f"repos/{REPO}/releases/latest"))
    tag = release["tag_name"]
    match = re.fullmatch(r"intentshield-v([0-9]+)\.([0-9]+)\.([0-9]+)", tag)
    require(match and not release["draft"] and not release["prerelease"], "Latest release is not an IntentShield Stable release")
    version = [int(x) for x in match.groups()]
    version_text = ".".join(map(str, version))
    indexes = [ROOT / n for n in ("manifest.json", "manifest.v2.json", "manifest.mirror.json")]
    old_indexes = [json.loads(p.read_text()) for p in indexes]
    for idx in old_indexes:
        require(idx["id"] == "dochoithuvi-ghostguard", "wrong repository ID")
        old = idx["packages"].get("intentshield")
        if old:
            require(max(a["version"] for a in old["artifacts"]) <= version, "refusing to downgrade KPM channel")
    source = ROOT / "packages/intentshield/releases" / version_text
    names = [SH, "IntentShield_UPDATE.zip", "IntentShield_UPDATE.manifest", "IntentShield_UPDATE.sig", "SHA256SUMS"]
    assets = {}
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        for n in names:
            matches = [a for a in release["assets"] if a["name"] == n]
            require(len(matches) == 1, f"missing/ambiguous release asset: {n}")
            asset = matches[0]
            require(asset["state"] == "uploaded" and asset["browser_download_url"] == f"https://github.com/{REPO}/releases/download/{tag}/{n}", f"unexpected release asset: {n}")
            run("gh", "release", "download", tag, "--repo", REPO, "--dir", str(tmp), "--pattern", n)
            data = (tmp / n).read_bytes()
            require(len(data) == asset["size"] and asset.get("digest") == "sha256:" + sha(data), f"GitHub digest mismatch: {n}")
            require(data == (source / n).read_bytes(), f"release asset differs from repository source: {n}")
            assets[n] = data
        sums = {}
        for line in assets["SHA256SUMS"].decode("ascii").splitlines():
            digest, name = line.split(None, 1)
            require(name not in sums and re.fullmatch(r"[a-f0-9]{64}", digest), "invalid SHA256SUMS")
            sums[name] = digest
        for n in names[:-1]:
            require(sums.get(n) == sha(assets[n]), f"release SHA256SUMS mismatch: {n}")
        manifest = assets["IntentShield_UPDATE.manifest"].decode("ascii")
        m = re.fullmatch(r"DCPRO-UPDATE-1\nsequence=([1-9][0-9]{0,8})\nversion=([0-9]+\.[0-9]+\.[0-9]+)\nsha256=([a-f0-9]{64})\nbytes=([0-9]+)\n", manifest)
        # An installer-only release (1.2.4) keeps the last signed plugin, never a newer one.
        require(m and [int(x) for x in m[2].split(".")] <= version and m[3] == sha(assets["IntentShield_UPDATE.zip"]) and int(m[4]) == len(assets["IntentShield_UPDATE.zip"]), "invalid OTA manifest")
        seq = m[1]
        sh = assets[SH]
        subprocess.run(["sh", "-n", str(tmp / SH)], check=True)
        header = sh.split(b"\n__DCPRO_PAYLOAD_BELOW__\n", 1)[0]
        require((version_text + " Stable").encode() in header, "installer version mismatch")
        require(b"detect_ko" in header and b'if [ -z "$KR" ]; then' in header and b'install koreader' in header, "OneClick KOReader dependency contract changed; review required")
        files = payload(sh)
        anchor = payload(run("git", "show", ANCHOR_COMMIT + ":" + ANCHOR_PATH))[PUB]
        require(files[PUB] == anchor, "production trust anchor changed; review required")
        (tmp / "production.pub").write_bytes(anchor)
        subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(tmp / "production.pub"), "-signature", str(tmp / "IntentShield_UPDATE.sig"), str(tmp / "IntentShield_UPDATE.manifest")], check=True)
        with zipfile.ZipFile(io.BytesIO(assets["IntentShield_UPDATE.zip"])) as z:
            require(z.testzip() is None and len(z.namelist()) == len(set(z.namelist())), "invalid signed ZIP")
            update = {n:z.read(n) for n in z.namelist() if not n.endswith("/")}
        require(update == {n[len(PLUGIN):]:d for n,d in files.items() if n.startswith(PLUGIN)}, "installer plugin differs from signed update")
        require(update["update-version.txt"] == (seq + "\n").encode(), "plugin sequence mismatch")
    package = {"manifest_version": 2, "id": "intentshield", "name": "DCPRO IntentShield", "author": "Dochoithuvi", "description": DESCRIPTION, "version": version, "dependencies": DEPS, "supported_platforms": PLATFORMS}
    data = {"manifest.json": encoded_json(package), "install.sh": (BASE/"install.sh").read_bytes(), "uninstall.sh": (BASE/"uninstall.sh").read_bytes(), SH: sh, "installer.sha256": (sha(sh)+"  "+SH+"\n").encode(), "sequence.txt": (seq+"\n").encode()}
    for n in ("install.sh", "uninstall.sh"):
        subprocess.run(["sh", "-n", str(BASE/n)], check=True)
    archive = make_tar(data)
    rel = f"packages/intentshield/kpm/artifacts/intentshield_{version_text}_kindlepw2-kindlehf.kpkg"
    path = ROOT / rel
    if path.exists():
        require(path.read_bytes() == archive, "existing versioned KPM artifact differs; never silently replace a released package")
    else:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(archive)
    with tarfile.open(path, "r:gz") as tar:
        require(set(tar.getnames()) == set(data) and all(tar.extractfile(n).read() == b for n,b in data.items()), "KPKG validation failed")
    item = {"name": package["name"], "author": package["author"], "description": DESCRIPTION, "artifacts": [{"url": rel, "version": version, "dependencies": DEPS, "supported_platforms": PLATFORMS}]}
    # All three entrypoints use v2; preserve unrelated packages from their canonical v2 indexes.
    canonical = old_indexes[1]
    for p, idx in zip(indexes, old_indexes):
        idx["manifest_version"] = 2
        idx["description"] = "KPM channel for DCPRO IntentShield and Kindle tools. Legacy GhostGuard packages are retired."
        if p.name == "manifest.json":
            for k, v in canonical["packages"].items():
                idx["packages"].setdefault(k, v)
        idx["packages"]["intentshield"] = item
        p.write_bytes(encoded_json(idx))
    print(f"Verified {tag}: {rel}, SHA256={sha(archive)}, sequence={seq}")

if __name__ == "__main__":
    main()
