# DCPRO IntentShield — KPM channel

On a jailbroken supported Kindle with KPM v2 and Wi-Fi, exit KOReader completely. Register the DCPRO repository once:

```text
;kpm add-repo https://raw.githubusercontent.com/dochoithuvi/ghostguard-kindle/main/manifest.v2.json
```

If the search bar rejects the URL, install KTerm using `;kpm update` and `;kpm install kterm`, open KTerm, then run:
```sh
/var/local/kmc/bin/kpm add-repo https://raw.githubusercontent.com/dochoithuvi/ghostguard-kindle/main/manifest.v2.json
```
Use the installed KPM binary under `/var/local/kmc/kindlehf/bin/kpm` or `/var/local/kmc/kindlepw2/bin/kpm` if the common path does not exist. If DCPRO is already registered, skip add-repo. The three manifest aliases now use v2. The official KindleModding repository must also be indexed for the KOReader dependency.

From the native Kindle home search bar:
```text
;kpm update
;kpm install intentshield
```
Open KOReader manually after success. This is the full installer, not a replacement for IntentShield Smart Update. Keep existing licenses and recovery markers. If KOReader was installed manually rather than through KPM, KPM may install its declared dependency; back up settings and books first. The original OneClick validates actual KOReader version and supported Kindle model. Basic 2022 and Basic 2024 are supported; Basic 2019 and PW4 remain experimental. KPM ABI selection alone does not guarantee model support. An old index cannot downgrade a newer installed IntentShield sequence. No automatic boot, launch, or reboot is added. Uninstalling the KPM wrapper removes only package registration/cache; it deliberately leaves the installed ecosystem intact.

## Automatic synchronization

The Sync IntentShield KPM channel workflow checks GitHub Latest Stable, ignores prereleases, verifies release asset SHA-256 against both GitHub and the committed release files, verifies the existing production RSA-signed OTA manifest and checks the installer embeds the exact signed plugin. It packages the unchanged OneClick in a versioned gzip KPKG. The full installer is checksum-verified, not independently RSA-signed. Artifact and all indexes are committed atomically; old artifacts are retained. A stable tag or artifact cannot silently be overwritten. The workflow runs on published release events, twice hourly on schedule, and manually. Releases created using GITHUB_TOKEN may not emit another workflow event; the schedule provides eventual sync, or run this workflow manually after publishing for immediate sync. GitHub schedules can be delayed. No private key is required.

CI tests the wrapper using mock installers, not a real Kindle. A real KPM install/upgrade must still be tested.
