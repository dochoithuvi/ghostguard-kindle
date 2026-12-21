#!/usr/bin/env python3
"""Host-side mocked transaction tests; not a Kindle or a gesture test."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile

SOURCE = Path(__file__).with_name('DCPRO_KindleUI_Trial.sh').read_text()

class Trial(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name) / 'usb'
        self.root.mkdir()
        self.docs = self.root / 'documents'; self.docs.mkdir()
        self.kr = self.root / 'koreader'; self.kr.mkdir()
        self.p = self.kr / 'plugins'; self.p.mkdir()
        self.z = self.p / 'zenos.koplugin'; self.z.mkdir()
        (self.z / 'main.lua').write_text('-- stable ZenOS\n')
        (self.kr / 'koreader.sh').touch(); (self.kr / 'git-rev').write_text('v2026.07.1\n')
        (self.kr / 'settings.reader.lua').write_text('return { start_with = "filemanager" }\n')
        self.ig = self.p / 'dcprointentgate.koplugin'; self.ig.mkdir()
        (self.ig / 'update-version.txt').write_text('12310\n')
        (self.ig / 'main.lua').write_text('-- untouched engine\n')
        self.sumdir = self.root / 'GhostGuardIntentTrial'; self.sumdir.mkdir()
        files = ['update-version.txt','main.lua']
        (self.sumdir / 'SHA256SUMS').write_text(''.join(f'{hashlib.sha256((self.ig / f).read_bytes()).hexdigest()}  {f}\n' for f in files))
        for f in ['DISABLE_INTENTSHIELD_BOOT','DISABLE_INTENTGATE']:
            (self.root / f).touch()
        self.zip = self.docs / 'kindleui.koplugin.zip'
        with zipfile.ZipFile(self.zip,'w') as z:
            for f, s in {'main.lua':'-- test plugin','_meta.lua':'return { version = "0.1.2" }','kindleui_main.lua':'-- test plugin', 'LICENSE':'fixture'}.items():
                z.writestr('kindleui.koplugin/'+f,s)
        self.state = self.root / '.dcpro_kindleui_trial_v012'
        self.k = self.p / 'kindleui.koplugin'
        self.script = Path(self.tmp.name)/'script.sh'
        self.code = SOURCE.replace('ROOT=/mnt/us', f'ROOT={self.root}').replace('MODEL_CODE=$(cut -c4-6 /proc/usid 2>/dev/null || :)','MODEL_CODE=22D').replace('4ea9325745a8a25d42a1e6e6a7e5e23ff42c24ddf5114e20bc08ec766c00a0a4',hashlib.sha256(self.zip.read_bytes()).hexdigest())
        # Allow the fixture to run unprivileged; real installer requires root.
        self.code=self.code.replace('[ "$(id -u)" = 0 ] || fail \'Run using root SH Integration\'','true')
        # Mock the sync calls to avoid host-wide disk flushes; transaction behavior is tested separately.
        self.code=self.code.replace('set -eu\n','set -eu\nsync(){ return 0; }\n',1)
        self.script.write_text(self.code)
    def tearDown(self): self.tmp.cleanup()
    def run_trial(self,mode='install',success=True):
        p=subprocess.run(['sh',str(self.script),mode],capture_output=True,text=True,timeout=20)
        log=(self.docs/'DCPRO_KindleUI_Trial.log').read_text() if (self.docs/'DCPRO_KindleUI_Trial.log').exists() else p.stderr
        self.assertEqual(p.returncode==0,success,log)
        self.assertFalse((self.root/'.dcpro_kindleui_trial.lock').exists())
        return log
    def unchanged(self):
        self.assertTrue(self.z.is_dir()); self.assertFalse(self.k.exists())
        self.assertEqual((self.ig/'main.lua').read_text(),'-- untouched engine\n')
        self.assertEqual((self.kr/'settings.reader.lua').read_text(),'return { start_with = "filemanager" }\n')
        self.assertTrue((self.root/'DISABLE_INTENTGATE').is_file())
    def test_install_rollback(self):
        self.run_trial(); self.assertFalse(self.z.exists()); self.assertTrue(self.k.is_dir()); self.assertTrue((self.state/'zenos.koplugin/main.lua').exists())
        self.run_trial('rollback'); self.unchanged(); self.assertTrue((self.state/'kindleui.disabled').is_dir())
        self.run_trial('rollback'); self.unchanged()
    def test_corrupt_archive(self):
        self.zip.write_bytes(b'bad zip'); self.run_trial(success=False); self.unchanged()
    def test_bad_version(self):
        (self.kr/'git-rev').write_text('v2026.03\n'); self.run_trial(success=False); self.unchanged()
    def test_engine_modified(self):
        (self.ig/'main.lua').write_text('modified'); self.run_trial(success=False); self.assertTrue(self.z.is_dir()); self.assertFalse(self.k.exists())
    def test_autoboot_enabled(self):
        (self.root/'ENABLE_INTENTSHIELD_BOOT').touch(); self.run_trial(success=False); self.unchanged()
    def test_rescue_marker_missing(self):
        (self.root/'DISABLE_INTENTGATE').unlink(); self.run_trial(success=False); self.assertTrue(self.z.is_dir()); self.assertFalse(self.k.exists())
    def test_conflicting_plugin(self):
        (self.p/'bookshelf.koplugin').mkdir(); self.run_trial(success=False); self.unchanged()
    def test_second_install_refused(self):
        self.run_trial(); self.run_trial(success=False); self.assertTrue(self.k.is_dir()); self.assertTrue((self.state/'zenos.koplugin').is_dir()); self.run_trial('rollback'); self.unchanged()
    def test_failure_after_backup(self):
        self.script.write_text(self.code.replace('mv "$NEW" "$K" || fail', 'false || fail'))
        log=self.run_trial(success=False); self.assertIn('Recovery: ZenOS restored',log); self.unchanged()
    def test_failure_after_activation(self):
        self.script.write_text(self.code.replace('sync || fail \'Post-swap sync failed\'','false || fail \'Post-swap sync failed\''))
        log=self.run_trial(success=False); self.assertIn('Recovery: ZenOS restored',log); self.unchanged()
    def test_recover_interrupted_swap(self):
        self.state.mkdir(); self.z.rename(self.state/'zenos.koplugin'); self.run_trial('rollback'); self.unchanged()

if __name__ == '__main__': unittest.main(verbosity=2)
