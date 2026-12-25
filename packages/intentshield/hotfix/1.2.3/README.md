# IntentShield 1.2.3 installer hotfix.2

Installer-only pre-release. The IntentShield 1.2.3 plugin, its signed OTA package and existing user settings are unchanged. Replaces hotfix.1.

## Fixed since hotfix.1

- **IntentShield tab missing on fresh installs with ZenOS 4.4.2.** 4.4.2 changed its default Navbar, so hotfix.1 left IntentShield and ZenFM off it. The installer now keeps the upstream tab order and appends both tabs. Font and Navbar defaults are applied independently.
- **Installation aborted when KPM ships an older KOReader than GitHub.** KOReader 2026.03 or newer is still required; anything older than the latest stable is now only logged.
- **Installation reported as failed, and Auto Shield not enabled, when ZenFM or Kindle Library could not be downloaded.** Both are optional: IntentShield is now completed, and the installer is kept so it can be run again for the missing add-ons.
- **Running the installer again could refuse a ZenOS that the installer itself had installed.**
- **Untrusted release metadata.** If curl failed, including on an invalid certificate, hotfix.1 read the expected ZenOS SHA256 through wget, and some BusyBox wget builds do not validate certificates. Metadata is now read with curl only; otherwise the pinned ZenOS 4.4.2 SHA256 is used. wget may still download archives, which must match a trusted SHA256.

## Tested

The complete installer runs in a simulated Kindle (BusyBox, KOReader 2026.07.2 sources, real ZenOS 4.4.1 / 4.4.2, ZenFM and Kindle Library archives; simulated network and KPM): `scripts/test_intentshield_installer.py`. **Not yet tested on a physical Kindle.**

## Install

Back up settings, exit KOReader, enable Wi-Fi, then run the SH from `documents` through root SH Integration. An existing ZenOS is never upgraded or reconfigured; add missing tabs in Zen Settings.
