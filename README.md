# DCPRO IntentShield™ 1.2.4 Stable — Installer Compatibility

**YOUR INTENT. YOUR CONTROL.** Developed by Dochoithuvi.

IntentShield filters unintended touchscreen contacts in KOReader + ZenOS on supported jailbroken Kindles. It does not repair touch hardware or protect the stock Kindle interface.

[Download OneClick](https://github.com/dochoithuvi/ghostguard-kindle/releases/latest/download/DCPRO_IntentShield_OneClick_Install.sh) · [All releases](https://github.com/dochoithuvi/ghostguard-kindle/releases)

**KPM distribution:** [Install or upgrade without USB (KPM)](packages/intentshield/kpm/README.md). Use the KPM v2 repository; Smart Update and OneClick remain available.

## What's new in 1.2.4

Fresh installation works again. The 1.2.3 installer only accepted ZenOS 4.3.2 and stopped on newer ZenOS releases, also through KPM.

- Installs the latest stable ZenOS with a verified SHA256, or a pinned ZenOS 4.4.2 when release metadata cannot be read securely. IntentShield and ZenFM are placed on the Navbar of a fresh ZenOS, including 4.4.2.
- ZenFM and Kindle Virtual Library are optional: a failed download no longer leaves the installation failed with Auto Shield off. The installer is kept so it can be run again.
- An older KOReader from KPM is accepted if it is 2026.03 or newer. Running the installer again accepts the ZenOS it installed.
- **Installer-only release.** The plugin and its signed update package are the unchanged 1.2.3 ones, so the plugin still shows 1.2.3 and Smart Update offers nothing new to devices already on 1.2.3. They do not need this release.
- Verified with the complete installer in a simulated Kindle. **1.2.4 has not yet been tested on a physical device.**

## Shield persistence (retained from 1.2.3)

- Global Shield no longer stops solely because diagnostic logs cannot be opened, written or flushed. The failure is recorded in KOReader diagnostics if available; log export may be incomplete.
- Explicit stop reasons in status and reports: USB rescue, invalid license, screen geometry, UI hook conflict, raw-hook replacement and unexpected faults. Hard faults stop protection and show a warning; user stop and rescue are always respected.
- Recover a replaced UI hook at most three times per session without resetting raw contacts or replaying queued actions. Old wrappers become inert. Do not re-register an unknown raw hook or forcibly replace a foreign native detector hook. Persistent conflicts require a KOReader restart. A replacement can briefly interrupt protection before the two-second monitor detects it.
- For Basic 2022 continuous Auto Resume sessions only, temporary incompatible geometry or a refused resume may retry at 5, 10 and 20 seconds, requiring a read-only verified idle Goodix snapshot, valid license, intact raw hook and supported screen. Active/unknown contact state is never reset. Repeated suspend cancels scheduled work but preserves the continuous wake intent. Trial protection never becomes continuous automatically.
- 14 mocked persistence scenarios and regression checks; physical device behavior of 1.2.3 has not yet been confirmed.

## Local Diagnostics (retained from 1.2.2)

- **Diagnostics & Reports > Export Diagnostic Report (ZIP)** creates a local, sanitized ZIP in `documents/DCPRO_Reports/`. A background subprocess runs only on request; there is no cloud upload, Wi-Fi requirement, or periodic collection task.
- Export includes the latest eight recognized session log tails (up to 128 KiB per file), contact decision counts, recovery/inhibition events, timing metrics and a categorized KOReader crash-log timeline (up to 128 KiB). No raw crash text, book names, license files, serial numbers, credentials or touch coordinates are included. Unknown records are omitted or categorized as OTHER; partial records are omitted. Reports contain timestamps and model, and are not exhaustive raw logs. Active logs may not yet be flushed.
- Standard uncompressed ZIP with CRC32, written to staging then renamed. Retains the latest ten generated archives after successful export (best effort if deletion fails); unrelated files and source logs are untouched. Review reports before sharing.
- Existing Touch Recovery V2, Native Gesture Isolation, filter, license, OTA trust anchor, ZenFM 1.2.2 and Kindle Virtual Library v0.0.11 remain unchanged. Auto Boot stays disabled in OneClick.

## Export and retrieve a report

1. Open IntentShield > Diagnostics & Reports > Export Diagnostic Report (ZIP).
2. Wait for the success message and filename. The archive is stored under `/mnt/us/documents/DCPRO_Reports/`.
3. Start ZenFM, connect your phone/computer to the same reachable network, and open the address shown by ZenFM. Open DCPRO_Reports and download the ZIP. If your ZenFM root was customized, choose the documents directory or use USB instead. Stop the server after transfer. Internet access is not required for local transfer.
4. Share the ZIP with your support contact if you choose. Nothing is sent automatically.

## Install and update

- From 1.2.0 Stable or later with the production Smart Update hook: connect Wi-Fi, choose IntentShield > Software Update > Check for Update, confirm Update now and restart KOReader when prompted. Version sequence 12310. The signed package keeps the fixed 23-file layout, original protected filter/license files and production RSA key. OTA updates IntentShield only; it does not install external plugins. No reboot or USB is needed for a compatible update.
- For older releases or a missing/incompatible updater hook: back up books/settings, stop ZenFM, disable Auto Boot and fully exit KOReader. Run the current OneClick SH from documents using root SH Integration. Open KOReader manually afterwards. Existing valid licenses and external plugin preferences are retained. Fresh installation requires Wi-Fi for missing dependencies; KPM if KOReader is absent. OneClick includes the existing ZenFM and Kindle Virtual Library installation paths and navigation setup.
- Basic 2022 (KindleBasic4) tested by owner on 1.2.1 RC1. Basic 2024 was tested with earlier versions; Basic 2019/Paperwhite 4 experimental. Native isolation and read-only Goodix Recovery V2 are Basic 2022 only. Requires compatible KOReader 2026.03+ and ZenOS 4.3+; fresh install uses the latest verified stable ZenOS. The owner confirmed Local Export and ZenFM retrieval on 1.2.2. The 1.2.3 persistence patch has not yet been tested on a physical device. Persistent physical ghost touch may still block gestures.

## Gesture guide

| Gesture | Action |
| --- | --- |
| Horizontal swipe in Reader | Page turn |
| Horizontal swipe ending on Home/Library item | Select |
| Vertical swipe in lists | Scroll |
| Long vertical swipe in reading area | Menu |
| Swipe up from bottom edge outside left quarter | Page Browser / Aa |
| Diagonal swipe ending on a word in supported regions | Dictionary |

Use the in-plugin Gesture Guide. Up-left lookup ends in the left half; downward diagonals end in the bottom quarter. Raw taps are blocked during protection; a supported document and dictionary are required.

## Recovery

If needed, create empty `DISABLE_INTENTGATE` and `DISABLE_INTENTSHIELD_BOOT` at USB storage root, remove `ENABLE_INTENTSHIELD_GLOBAL` and `ENABLE_INTENTSHIELD_BOOT`, and restart. Sleep/Wake remains a fallback. The updater retains a backup but does not automatically roll back runtime regressions; use a trusted previous OneClick with KOReader closed if needed. Never share license data or raw device identifiers publicly. Do not suspend or disconnect while staging an OTA. See [1.2.1 release](https://github.com/dochoithuvi/ghostguard-kindle/releases/tag/intentshield-v1.2.1) for prior behavior and compatibility.

Third-party [Kindle Virtual Library](https://github.com/kaikozlov/kindle.koplugin) (MIT), ZenOS, ZenFM and KOReader retain their own licenses. See [LICENSE](https://github.com/dochoithuvi/ghostguard-kindle/blob/main/LICENSE) for DCPRO terms.
