# DCPRO IntentShield — KindleUI trial 0.1.2 (Experimental)

Reversible UI-only experiment for an **existing** IntentShield 1.2.3 (sequence 12310) installation on Kindle Basic 2022 with KOReader exactly 2026.07.1. No changes to stable releases, KPM, OTA, firmware, engine, license, existing patches or boot markers. KindleUI is the unmodified AGPL-3.0 upstream release; optional KindleUI patches are intentionally excluded.

Upstream: https://github.com/hhoangg/kindleui.koplugin/releases/tag/v0.1.2
ZIP: https://github.com/hhoangg/kindleui.koplugin/releases/download/v0.1.2/kindleui.koplugin.zip
Pinned SHA256: 4ea9325745a8a25d42a1e6e6a7e5e23ff42c24ddf5114e20bc08ec766c00a0a4

## Trial procedure

1. Back up KOReader, books, settings and IntentShield data to a computer. Record the current Start with setting. Use a KT5 with manageable touch or verified alternate input and USB recovery; never start on an inaccessible device.
2. Exit KOReader, disable Auto Boot, ensure empty DISABLE_INTENTSHIELD_BOOT and DISABLE_INTENTGATE files exist at USB root and ENABLE_INTENTSHIELD_BOOT does not exist. Record and move ENABLE_INTENTSHIELD_GLOBAL off the device if present so that Shield is manually enabled later.
3. Copy DCPRO_KindleUI_Trial.sh to documents. Duplicate it as DCPRO_KindleUI_Rollback.sh. The identical script selects the mode by filename, or via explicit install/rollback arguments. Optionally put the official upstream ZIP in documents/kindleui.koplugin.zip for offline installation.
4. Run Trial via root SH Integration. The log at documents/DCPRO_KindleUI_Trial.log must contain PASS: KindleUI staged and activated before opening KOReader manually. Do not unplug or suspend during installation.
5. Baseline with Shield OFF: enable CoverBrowser if necessary. From File Manager menu, select Start with > bookshelf. Verify Home, Library, reading, Aa, Page Browser, Quick Settings, sleep and wake.
6. Only after the baseline passes: close KOReader, remove DISABLE_INTENTGATE, keep Auto Boot disabled, open KOReader manually, then start Global Shield from its own menu. Test all accepted gestures and ensure physical taps do not trigger actions. Missing menu access, loss of protection, stuck contacts, crash or unresponsive UI is a FAIL. Restore rescue marker and roll back.
7. Persistence targets: 24h reading, 100 sleep/wake cycles, 1,000 page swipes, 100 open/close cycles. Compare battery and stability with ZenOS. Record sanitized diagnostics and reproducible failures. No OneClick or Smart Update during trial.

## Rollback

Exit KOReader and restore DISABLE_INTENTGATE; keep Auto Boot disabled. If possible, set Start with back to the prior option or File Manager. Run DCPRO_KindleUI_Rollback.sh via root SH Integration (or invoke the Trial script with argument rollback). Check PASS: ZenOS restored in the log, reopen manually and restore the prior Start with setting. Re-enable Shield/Auto Boot only after verifying normal UI.

If root SH Integration cannot be used, with KOReader stopped and Auto Boot disabled, use USB to move the active kindleui.koplugin directory outside plugins, then move .dcpro_kindleui_trial_v012/zenos.koplugin back into the actual KOReader plugins folder (koreader/plugins or extensions/koreader/plugins). Do not overwrite existing folders. If both are present, stop and inspect the state. Preserve the backup. If an interrupted process left .dcpro_kindleui_trial.lock, remove that empty lock only after verifying no script is running and KOReader has exited. Archive the old state directory after successful rollback before another trial. The original settings copy is for reference, not automatic overwrite.

## Verification and limits

- Shell syntax checked locally.
- python3 test_trial.py: 11/11 host-side mocked transaction tests passed (bad checksum/version, altered engine, boot enabled, absent rescue marker, conflicting plugin, second install refusal, failures during swap, rollback and interrupted-swap recovery).
- Regression fixed: an attempted second install previously triggered unintended rollback; automatic recovery now requires this invocation to have begun the swap.
- Reviewed the embedded IntentShield 1.2.3 payload: offline installer hard-requires ZenOS; gesture_profile.lua uses the ZenOS-related ShowPageBrowser parameter aa. This is why the trial uses an existing installation rather than changing the production installer. No gesture adapter yet.
- Upstream KindleUI registers its own touch zones and an InputEvent hook. Global Shield uses UIManager.handleInputEvent; actual coexistence and the swipe mappings need hardware testing.
- The upstream release SHA256 was read from GitHub, but the real ZIP was not downloaded into the development container (network unavailable). The tests use a fixture archive and mock USB tree, model, privilege and sync, not a running Kindle. No claim of runtime compatibility or device stability.
