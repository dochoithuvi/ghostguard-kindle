import base64, hashlib, io, pathlib, re, subprocess, tempfile, zipfile
p=pathlib.Path(__file__).resolve().parent
sha=lambda b:hashlib.sha256(b).hexdigest()
subprocess.run(["sha256sum","-c","SHA256SUMS"],cwd=p,check=True)
sh=p/"DCPRO_IntentShield_OneClick_Install.sh"
subprocess.run(["sh","-n",str(sh)],check=True)
header,encoded=sh.read_bytes().split(b"\n__DCPRO_PAYLOAD_BELOW__\n",1)
assert b"1.2.3 Stable" in header
assert b"fbbda29e0d46a54ab9d3d8ddf9b606f02341ef789f45bd3463bcda05d853b330" in header
assert b"kindle-koplugin-armv7.zip" in header
with zipfile.ZipFile(io.BytesIO(base64.b64decode(encoded))) as z:
    assert z.testzip() is None and len(z.namelist())==len(set(z.namelist()))
    files={n:z.read(n) for n in z.namelist()}
pre="COPY_TO_KINDLE_ROOT/GhostGuardIntentTrial/"
plugin=pre+"dcprointentgate.koplugin/"
tools="COPY_TO_KINDLE_ROOT/.dcpro_intentshield/tools/"
for manifest,prefix,expected in [(pre+"SHA256SUMS",plugin,23),(pre+"BOOT_SHA256SUMS",pre,2)]:
    lines=files[manifest].decode().splitlines()
    assert len(lines)==expected
    for line in lines:
        digest,n=line.split(None,1)
        assert sha(files[prefix+n])==digest,n
assert sha(files[plugin+"intent_gate.lua"])=="28e1fc837e588a1bc7935aeedf46bbae7f1a6c97ad7e9134a5812943d467a357"
assert files[plugin+"update-version.txt"]==b"12310\n"
for n,d in files.items():
    assert not re.search(rb"-----BEGIN (?:RSA |EC |ENCRYPTED )?PRIVATE KEY-----",d),n
    assert not n.endswith(("license.key","database.json")),n
    if n.endswith((".sh",".tool")): subprocess.run(["sh","-n"],input=d,check=True)
pkg=p/"IntentShield_UPDATE.zip"
with zipfile.ZipFile(p.parent/"1.2.2"/"IntentShield_UPDATE.zip") as z:
    old={n:z.read(n) for n in z.namelist()}
with zipfile.ZipFile(pkg) as z:
    assert z.testzip() is None and len(z.namelist())==23
    new={n:z.read(n) for n in z.namelist()}
    assert new=={n[len(plugin):]:d for n,d in files.items() if n.startswith(plugin)}
    assert set(old)==set(new)
    assert {n for n in old if old[n]!=new[n]}=={"_meta.lua","main.lua","global_shield.lua","smart_update.lua","update-version.txt"}
    with tempfile.TemporaryDirectory() as t:
        r=pathlib.Path(t); target=r/"plugin"; target.mkdir(); z.extractall(target)
        for n in new:
            if n.endswith(".lua"): subprocess.run(["luac5.4","-p",str(target/n)],check=True)
        subprocess.run(["lua5.4",str(p/"test_persistence.lua"),str(target)],check=True)
        # Preserve all 11 previous test cases; add only logger and hook-ownership stubs.
        recovery=(p.parent/"1.2.1"/"test_recovery.lua").read_text()
        recovery=recovery.replace("local stubs={","local stubs={logger={warn=function()end},",1)
        recovery=recovery.replace("S.active=true; S.gate=", "S.active=true; S.rawOwned=function()return true end; S.gate=",1)
        assert "S.rawOwned=function()return true end" in recovery
        (r/"recovery.lua").write_text(recovery)
        subprocess.run(["lua5.4",str(r/"recovery.lua"),str(target)],check=True)
        # Ensure kernel snapshot and recovery state machine implementation is unchanged.
        for before,after in [(b"local function snapshotGoodix()",b"local function elapsedMs(start)")]:
            assert old["global_shield.lua"].split(before,1)[1].split(after,1)[0]==new["global_shield.lua"].split(before,1)[1].split(after,1)[0]
        root=r/"kindle"; logs=root/"GhostGuard_Reports"/"IntentGate"; logs.mkdir(parents=True)
        output=root/"documents"/"DCPRO_Reports"; output.mkdir(parents=True)
        kr=root/"koreader"; kr.mkdir()
        (logs/"20261129_090000_1_GLOBAL.log").write_text("CONTACT,12345,OVERLAPPING_CONTACT,120000,5,123,SECRET_BOOK\nFAULT,SECRET_TOKEN\nWATCHDOG,rejected_run=42,contact_open=true\nSTARTUP,verified_idle,stream_slot=0,kernel_slot=0\nRECOVERY_V2,verified_all_up,slot=1\nPERF,dispatch_ms=352,kind=SELECT\nACTION,SELECT,123,333,444\nSHIELD,ui_hook_repaired\nEND,raw_hook_changed,raw=1\n")
        (logs/"auto_license.log").write_text("SECRET_LICENSE")
        (logs/"20261130_080000_GLOBAL.log").symlink_to(logs/"auto_license.log")
        (kr/"crash.log").write_text(" [*] Version: v2026.07.1\n11/28/26-16:15:12 INFO  Restoring user input handling\n11/28/26-16:15:14 INFO  opening file SECRET_BOOK\n")
        for i in range(12): (output/f"DCPRO_Report_20261128_090000_{i:03}.zip").write_bytes(b"old")
        (output/"personal.zip").write_bytes(b"keep")
        subprocess.run(["lua5.4",str(p.parent/"1.2.2"/"test_export.lua"),str(target),str(root)],check=True)
        with zipfile.ZipFile(output/"DCPRO_Report_20261130_090000_000.zip") as report:
            assert report.testzip() is None
            assert set(report.namelist())=={"README.txt","20261129_090000_1_GLOBAL.log","koreader-events.txt"}
            data=b"\n".join(report.read(n) for n in report.namelist())
            for expected in [b"CONTACT,12345,OVERLAPPING_CONTACT,120000,5",b"RECOVERY_V2,verified_all_up,slot=1",b"INPUT_RESTORED",b"COUNT_OVERLAPPING_CONTACT=1",b"SHIELD,ui_hook_repaired",b"END,raw_hook_changed,raw=1"]:
                assert expected in data
            for prohibited in [b"SECRET",b"333,444"]:
                assert prohibited not in data
        assert (output/"personal.zip").read_bytes()==b"keep"
        assert (logs/"auto_license.log").read_text()=="SECRET_LICENSE"
assert (p/"IntentShield_UPDATE.manifest").read_text()==f"DCPRO-UPDATE-1\nsequence=12310\nversion=1.2.3\nsha256={sha(pkg.read_bytes())}\nbytes={pkg.stat().st_size}\n"
assert (p/"IntentShield_UPDATE.sig").stat().st_size==384
oldsh=(p.parent/"1.2.2"/sh.name).read_bytes()
with zipfile.ZipFile(io.BytesIO(base64.b64decode(oldsh.split(b"\n__DCPRO_PAYLOAD_BELOW__\n",1)[1]))) as z:
    assert files[tools+"IntentShield_UPDATE_RC.pub"]==z.read(tools+"IntentShield_UPDATE_RC.pub")
    assert files[tools+"IntentShield_UPDATE.tool"]==z.read(tools+"IntentShield_UPDATE.tool")
with tempfile.TemporaryDirectory() as t:
    pub=pathlib.Path(t)/"production.pub"; pub.write_bytes(files[tools+"IntentShield_UPDATE_RC.pub"])
    subprocess.run(["openssl","dgst","-sha256","-verify",str(pub),"-signature",str(p/"IntentShield_UPDATE.sig"),str(p/"IntentShield_UPDATE.manifest")],check=True)
with zipfile.ZipFile(p/"DCPRO_IntentShield_1.2.3_Stable_OneClick.zip") as z:
    assert z.testzip() is None
    assert z.read(sh.name)==sh.read_bytes()
    assert z.read("README.md")== (p/"README.md").read_bytes()
print("PASS: signed OTA, fixed protected files, recovery logic, ZIP diagnostics, redaction, retention and no private key.")
