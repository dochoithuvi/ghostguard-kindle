#!/usr/bin/env python3
"""End-to-end test of the IntentShield OneClick installer in a throwaway fake Kindle.

The installer runs unmodified except for path rewriting (/mnt/us, /var/local/kmc,
/proc/usid), under BusyBox ash with BusyBox applets, against real KOReader sources
and real ZenOS / ZenFM / Kindle Library archives. The network is a local curl/wget
stub, so outages, TLS errors and future releases can be simulated.

Not covered: Kindle hardware, fbink/eips screens, real KPM, real network.

  python3 scripts/test_intentshield_installer.py INSTALLER.sh FIXTURES_DIR

Fixtures are downloaded once into FIXTURES_DIR and checked by SHA256.
Needs: busybox, luajit, curl.
"""
import base64
import hashlib
import io
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import zipfile

MARK = b"\n__DCPRO_PAYLOAD_BELOW__\n"
ZEN = "https://github.com/xZenLabs/zen-os/releases/download/v{0}/zenos.koplugin.zip"
ZENFM = "https://github.com/xZenLabs/zen-fm/releases/download/v1.2.2/ZenFM-koreader-ereader-1.2.2.zip"
KVL = "https://github.com/kaikozlov/kindle.koplugin/releases/download/v0.0.11/kindle-koplugin-armv7.zip"
KO_RAW = "https://raw.githubusercontent.com/koreader/koreader/v2026.07.2/"
ZEN_API = "https://api.github.com/repos/xZenLabs/zen-os/releases/latest"
KO_API = "https://api.github.com/repos/koreader/koreader/releases/latest"
FIXTURES = {
    "zen-4.4.1.zip": (ZEN.format("4.4.1"), "4862a84158fe7fd7e75c67070e5b5258151d8f82ac4ffa84e853d5abd61f0483"),
    "zen-4.4.2.zip": (ZEN.format("4.4.2"), "a1977c2df40ab3e9e783ced36da465dbe25c9f48a2f7438d22a9ced41a615320"),
    "zenfm.zip": (ZENFM, "9e3add7810da6dacda1dc4b448872073060d7297a5e6a1a00332f72e67305bdd"),
    "kvl.zip": (KVL, "fbbda29e0d46a54ab9d3d8ddf9b606f02341ef789f45bd3463bcda05d853b330"),
    "gesturedetector.lua": (KO_RAW + "frontend/device/gesturedetector.lua", "3a2d733a66f94e5cb1cc003c7ba736a03006e7c9242211adc243d74bc2c67db8"),
    "touchmenu.lua": (KO_RAW + "frontend/ui/widget/touchmenu.lua", "770499fc0182416f0ad3dc72535d49a532440e3eecbe3a5b44dbce886251bc6f"),
    "koreader.sh": (KO_RAW + "platform/kindle/koreader.sh", None),
}
sha = lambda b: hashlib.sha256(b).hexdigest()


def fixtures(d):
    d.mkdir(parents=True, exist_ok=True)
    for name, (url, digest) in FIXTURES.items():
        p = d / name
        if not p.exists():
            subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", str(p), url], check=True)
        assert digest is None or sha(p.read_bytes()) == digest, f"fixture changed: {name}"
    return d


def release_json(tag, data, url, pretty=True):
    """Shape and rough size of a real GitHub release, including awkward body text."""
    assets = [{"url": f"https://api.github.com/x/{i}", "id": i, "name": f"other-{i}.zip", "label": None,
               "uploader": {"login": "bot", "id": 1, "site_admin": False}, "size": 1, "digest": "sha256:" + "b" * 64,
               "browser_download_url": f"https://github.com/x/{i}.zip"} for i in range(12)]
    assets.insert(5, {"url": "https://api.github.com/x/z", "id": 99, "name": "zenos.koplugin.zip", "label": "",
                      "uploader": {"login": "bot", "id": 1, "site_admin": False}, "size": len(data),
                      "digest": "sha256:" + sha(data), "browser_download_url": url})
    doc = {"tag_name": tag, "name": tag, "draft": False, "prerelease": False, "assets": assets,
           "body": "## Mới ✨\r\n* \"quoted\" \\ back\\slash {json: [1]}\n" * 60}
    return json.dumps(doc, indent=2 if pretty else None, ensure_ascii=False).encode()


class Kindle:
    """One fake device. self.net maps URL -> bytes, or an int curl exit code."""

    def __init__(self, tmp, installer, fx, ko="v2026.07.2"):
        self.dir = pathlib.Path(tmp)
        self.root = self.dir / "us"
        self.kmc = self.dir / "kmc"
        self.ko = self.root / "koreader"
        self.fx = fx
        (self.root / "documents").mkdir(parents=True)
        (self.dir / "usid").write_text("G0022D0000000000")  # Basic 2022
        header, encoded = installer.split(MARK, 1)
        rewrite = lambda b: (b.replace(b"/mnt/us", str(self.root).encode())
                             .replace(b"/var/local/kmc", str(self.kmc).encode())
                             .replace(b"/proc/usid", str(self.dir / "usid").encode()))
        out = io.BytesIO()
        with zipfile.ZipFile(io.BytesIO(base64.b64decode(encoded))) as src, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as dst:
            for n in src.namelist():
                data = src.read(n)
                dst.writestr(n, rewrite(data) if n.endswith(".tool") else data)
        self.script = self.root / "documents" / "DCPRO_IntentShield_OneClick_Install.sh"
        self.body = rewrite(header) + MARK + base64.encodebytes(out.getvalue())
        self.bin = self.dir / "bin"
        self.bin.mkdir()
        for a in subprocess.check_output(["busybox", "--list"], text=True).split():
            if a not in ("curl", "wget", "sync", "sleep", "id"):
                (self.bin / a).symlink_to(shutil.which("busybox"))
        self.stub("sync", "exit 0")
        self.stub("sleep", "exec busybox sleep 0.05")
        self.stub("id", "echo 0")
        fetch = 'f="$NET/$(printf %s "$url" | sha256sum | cut -c1-64)"\necho "$TOOL $url" >> "$NET/log"\n'
        self.stub("curl", 'TOOL=curl; url=; out=\nwhile [ $# -gt 0 ]; do case "$1" in -o) out=$2; shift;; https://*) url=$1;; esac; shift; done\n'
                  + fetch + '[ ! -f "$f.curl" ] || exit "$(cat "$f.curl")"\n[ -f "$f" ] || exit 22\ncp "$f" "$out"')
        self.stub("wget", 'TOOL=wget; url=; out=\nwhile [ $# -gt 0 ]; do case "$1" in -O) out=$2; shift;; https://*) url=$1;; esac; shift; done\n'
                  + fetch + 'if [ -f "$f.wget" ]; then cp "$f.wget" "$out"; exit; fi\n[ -f "$f" ] && [ ! -f "$f.curl" ] || exit 1\ncp "$f" "$out"')
        self.net = self.dir / "net"
        self.net.mkdir()
        self.seed = self.dir / "ko-seed"
        self.make_koreader(self.seed, ko)
        self.serve(ZENFM, (fx / "zenfm.zip").read_bytes())
        self.serve(KVL, (fx / "kvl.zip").read_bytes())
        self.zen_latest("4.4.1")

    def stub(self, name, text):
        p = self.bin / name
        p.write_text("#!/bin/sh\n" + text + "\n")
        p.chmod(0o755)

    def make_koreader(self, d, version):
        for sub in ("plugins", "settings", "frontend/device", "frontend/ui/widget"):
            (d / sub).mkdir(parents=True)
        (d / "git-rev").write_text(version + "\n")
        shutil.copy(self.fx / "koreader.sh", d / "koreader.sh")
        shutil.copy(self.fx / "gesturedetector.lua", d / "frontend/device/")
        shutil.copy(self.fx / "touchmenu.lua", d / "frontend/ui/widget/")
        (d / "luajit").symlink_to(shutil.which("luajit"))

    def with_koreader(self):
        shutil.copytree(self.seed, self.ko, symlinks=True)
        return self

    def with_kpm(self):
        k = self.kmc / "bin" / "kpm"
        k.parent.mkdir(parents=True)
        k.write_text(f'#!/bin/sh\ncase "$*" in *list-repo*) echo kindlemodding;; *"install koreader"*) cp -a "{self.seed}" "{self.ko}";; esac\n')
        k.chmod(0o755)
        return self

    def _slot(self, url):
        return self.net / sha(url.encode())

    def serve(self, url, data):
        self._slot(url).write_bytes(data)

    def curl_fails(self, url, rc):
        pathlib.Path(str(self._slot(url)) + ".curl").write_text(str(rc))

    def wget_serves(self, url, data):
        pathlib.Path(str(self._slot(url)) + ".wget").write_bytes(data)

    def network_ok(self):
        for p in list(self.net.glob("*.curl")) + list(self.net.glob("*.wget")):
            p.unlink()

    def zen_latest(self, version, data=None, pretty=True):
        data = data or (self.fx / f"zen-{version}.zip").read_bytes()
        url = ZEN.format(version)
        self.serve(url, data)
        self.serve(ZEN_API, release_json("v" + version, data, url, pretty))

    def ko_latest(self, tag):
        self.serve(KO_API, release_json(tag, b"x", "https://github.com/x/z.zip"))

    def run(self):
        self.script.write_bytes(self.body)
        log = self.root / "GhostGuard_Reports/IntentGate/IntentShield_OneClick.log"
        if log.exists():
            log.unlink()
        r = subprocess.run([shutil.which("busybox"), "sh", str(self.script)], capture_output=True, timeout=300,
                           env={"PATH": str(self.bin), "NET": str(self.net), "HOME": "/", "LC_ALL": "C"})
        self.log = log.read_text(errors="replace") if log.exists() else r.stderr.decode()
        self.rc = r.returncode
        return self

    # --- state checks
    @property
    def shielded(self):
        return ((self.ko / "plugins/dcprointentgate.koplugin/main.lua").is_file()
                and (self.root / "ENABLE_INTENTSHIELD_GLOBAL").is_file()
                and (self.root / "DISABLE_INTENTSHIELD_BOOT").is_file())

    def has(self, plugin):
        return (self.ko / "plugins" / plugin / "main.lua").is_file()

    def zen_version(self):
        t = (self.ko / "plugins/zenos.koplugin/_meta.lua").read_text()
        return t.split('version = "', 1)[1].split('"', 1)[0]

    def navbar(self):
        """Load the installed ZenOS defaults and return visible tabs, custom tabs, font."""
        code = r'''
local fake=setmetatable({BUNDLED_DEFAULT="BUNDLED"},{__index=function() return function() return true end end})
local real=require; function require(n) local ok,m=pcall(real,n); return ok and m or fake end
local d=dofile(arg[1]); local n=d.navbar; local o={}
for _,id in ipairs(n.tab_order) do if n.show_tabs[id] then o[#o+1]=id end end
local c={}; for _,t in ipairs(n.custom_tabs or {}) do c[#c+1]=t.id..":"..t.plugin.key end
print(table.concat(o,",").."|"..table.concat(c,",").."|"..tostring(d.library_font.font_face))'''
        with tempfile.NamedTemporaryFile("w", suffix=".lua") as f:
            f.write(code)
            f.flush()
            return subprocess.check_output(["luajit", f.name, str(self.ko / "plugins/zenos.koplugin/config/defaults.lua")], text=True).strip()

    def leftovers(self):
        return [p.name for p in self.root.glob(".intentshield-oneclick-*")]


def edit_zen(data, version, fn=None, drop=()):
    """A plausible future ZenOS: same archive, new version, optional layout change."""
    out = io.BytesIO()
    with zipfile.ZipFile(io.BytesIO(data)) as src, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as dst:
        for n in src.namelist():
            if any(n.endswith(x) for x in drop):
                continue
            b = src.read(n)
            if n.endswith("koplugin/_meta.lua"):
                b = b.replace(b"4.4.2", version.encode())
            if fn and n.endswith("config/defaults.lua"):
                b = fn(b)
            dst.writestr(n, b)
    return out.getvalue()


TESTS = []
def test(f):
    TESTS.append(f)
    return f


@test
def fresh_zen_441(k):
    k.with_koreader().run()
    assert k.rc == 0 and k.shielded and k.zen_version() == "4.4.1"
    assert k.navbar() == "books,home,ct_1,ct_2|ct_1:dcprointentgate,ct_2:zenfm|fonts/readerly/Readerly_R-Regular.ttf", k.navbar()
    assert k.has("zenfm.koplugin") and k.has("kindle.koplugin") and not k.leftovers() and not k.script.exists()


@test
def fresh_zen_442_keeps_intentshield_tab(k):
    k.zen_latest("4.4.2")
    k.with_koreader().run()
    assert k.rc == 0 and k.shielded and k.zen_version() == "4.4.2"
    assert k.navbar() == "books,home,search,ct_1,ct_2|ct_1:dcprointentgate,ct_2:zenfm|fonts/readerly/Readerly_R-Regular.ttf", k.navbar()


@test
def compact_metadata(k):
    k.zen_latest("4.4.2", pretty=False)
    assert k.with_koreader().run().rc == 0 and k.zen_version() == "4.4.2"


@test
def font_change_does_not_lose_tab(k):
    z = edit_zen((k.fx / "zen-4.4.2.zip").read_bytes(), "4.5.0", lambda b: b.replace(b"font_size = 18,\n", b"font_size = 19,\n"), drop=("Readerly_R-Regular.ttf",))
    k.zen_latest("4.5.0", z)
    k.with_koreader().run()
    assert k.rc == 0 and k.navbar().startswith("books,home,search,ct_1,ct_2|ct_1:dcprointentgate"), k.navbar()


@test
def unknown_schema_installs_and_reruns(k):
    z = edit_zen((k.fx / "zen-4.4.2.zip").read_bytes(), "4.6.0", lambda b: b.replace(b"tab_order = {", b"tab_order = list {").replace(b"local defaults = {", b"local function list(t) return t end\nlocal defaults = {", 1), drop=("Readerly_R-Regular.ttf",))
    k.zen_latest("4.6.0", z)
    k.with_koreader().run()
    assert k.rc == 0 and k.shielded and "|" in k.navbar(), k.log
    k.run()
    assert k.rc == 0 and k.shielded, "second run must accept what the first run installed"


@test
def rerun_preserves_everything(k):
    k.with_koreader().run()
    lic = k.ko / "plugins/dcprointentgate.koplugin/license.key"
    lic.write_text("LICENSE")
    before = (k.ko / "plugins/zenos.koplugin/config/defaults.lua").read_bytes()
    k.zen_latest("4.4.2")
    k.run()
    assert k.rc == 0 and lic.read_text() == "LICENSE" and k.zen_version() == "4.4.1"
    assert before == (k.ko / "plugins/zenos.koplugin/config/defaults.lua").read_bytes()
    assert (k.ko / "koreader.sh").read_text().count("DCPRO_SMART_UPDATE_HOOK_V1") == 1


@test
def kpm_koreader_one_release_behind(k):
    (k.seed / "git-rev").write_text("v2026.07.1\n")
    k.ko_latest("v2026.07.2")
    k.with_kpm().run()
    assert k.rc == 0 and k.shielded, "KPM lagging behind GitHub must not abort a supported KOReader"
    assert "2026.07.2" in k.log


@test
def kpm_koreader_too_old(k):
    (k.seed / "git-rev").write_text("v2025.10\n")
    k.ko_latest("v2026.07.2")
    k.with_kpm().run()
    assert k.rc != 0 and not k.has("dcprointentgate.koplugin")


@test
def github_api_down_uses_pinned_zen(k):
    k.zen_latest("4.4.2")
    k.curl_fails(ZEN_API, 22)
    k.with_koreader().run()
    assert k.rc == 0 and k.shielded and k.zen_version() == "4.4.2", k.log


@test
def bad_metadata_uses_pinned_zen(k):
    k.zen_latest("4.4.2")
    k.serve(ZEN_API, b'{"message":"API rate limit exceeded"}')
    k.with_koreader().run()
    assert k.rc == 0 and k.shielded and k.has("zenos.koplugin"), k.log


@test
def wget_metadata_is_not_trusted(k):
    k.zen_latest("4.4.2")
    # curl rejects the certificate; some BusyBox wget builds validate nothing, so
    # an attacker on the Wi-Fi could answer it with their own hash AND their own ZIP.
    evil = edit_zen((k.fx / "zen-4.4.2.zip").read_bytes(), "4.9.9", lambda b: b + b"-- EVIL\n")
    url = ZEN.format("4.9.9")
    k.curl_fails(ZEN_API, 60)
    k.curl_fails(url, 60)
    k.wget_serves(ZEN_API, release_json("v4.9.9", evil, url))
    k.wget_serves(url, evil)
    k.with_koreader().run()
    d = k.ko / "plugins/zenos.koplugin/config/defaults.lua"
    assert not d.exists() or b"EVIL" not in d.read_bytes(), "unverified code installed as root"
    assert k.rc == 0 and k.shielded


@test
def wget_rescues_archive_with_trusted_hash(k):
    k.zen_latest("4.4.2")
    k.curl_fails(ZEN.format("4.4.2"), 35)
    k.wget_serves(ZEN.format("4.4.2"), (k.fx / "zen-4.4.2.zip").read_bytes())
    k.with_koreader().run()
    assert k.rc == 0 and k.zen_version() == "4.4.2"


@test
def corrupted_zip_refused(k):
    data = (k.fx / "zen-4.4.1.zip").read_bytes()
    k.serve(ZEN.format("4.4.1"), data[:-1] + b"X")
    k.with_koreader().run()
    assert k.rc != 0 and not k.has("zenos.koplugin") and not k.leftovers()


@test
def optional_addon_outage_keeps_protection(k):
    k.curl_fails(ZENFM, 28)
    k.curl_fails(KVL, 28)
    k.with_koreader().run()
    assert k.rc == 0 and k.shielded, "IntentShield must not be reported failed because an optional add-on is offline"
    assert not k.has("zenfm.koplugin") and not k.has("kindle.koplugin") and not k.leftovers()
    k.network_ok()
    k.run()
    assert k.rc == 0 and k.has("zenfm.koplugin") and k.has("kindle.koplugin")


@test
def tampered_addon_refused(k):
    k.serve(ZENFM, b"not a zip")
    k.with_koreader().run()
    assert not k.has("zenfm.koplugin") and k.shielded


@test
def unsupported_model_refused(k):
    (k.dir / "usid").write_text("G00ZZZ0000000000")
    k.with_koreader().run()
    assert k.rc != 0 and not k.has("zenos.koplugin") and not k.has("dcprointentgate.koplugin")


@test
def usb_rescue_marker_respected(k):
    (k.root / "DISABLE_INTENTGATE").touch()
    k.with_koreader().run()
    assert k.rc == 0 and not (k.root / "ENABLE_INTENTSHIELD_GLOBAL").exists() and (k.root / "DISABLE_INTENTGATE").exists()


def main():
    installer = pathlib.Path(sys.argv[1]).read_bytes()
    fx = fixtures(pathlib.Path(sys.argv[2]).resolve())
    only = sys.argv[3:]
    failed = 0
    for t in TESTS:
        if only and t.__name__ not in only:
            continue
        with tempfile.TemporaryDirectory() as tmp:
            k = Kindle(tmp, installer, fx)
            try:
                t(k)
                print("PASS", t.__name__)
            except (AssertionError, subprocess.CalledProcessError) as e:
                failed += 1
                why = next((l for l in getattr(k, "log", "").splitlines() if l.startswith("FAIL")), "")
                print("FAIL", t.__name__, "|", str(e).splitlines()[0][:200] if str(e) else "", "|", why)
                if os.environ.get("VERBOSE"):
                    print(getattr(k, "log", ""))
    print("PASS: all installer scenarios" if not failed else f"{failed} scenario(s) failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
