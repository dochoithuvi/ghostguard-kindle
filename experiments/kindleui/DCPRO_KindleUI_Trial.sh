#!/bin/sh
# DCPRO KindleUI 0.1.2 experimental UI-only swap for installed IntentShield 1.2.3.
# Run as root with KOReader and Auto Boot stopped. No firmware or input changes.
set -eu
ROOT=/mnt/us
SHA=4ea9325745a8a25d42a1e6e6a7e5e23ff42c24ddf5114e20bc08ec766c00a0a4
URL=https://github.com/hhoangg/kindleui.koplugin/releases/download/v0.1.2/kindleui.koplugin.zip
STATE="$ROOT/.dcpro_kindleui_trial_v012"
LOCK="$ROOT/.dcpro_kindleui_trial.lock"
case "${1:-$(basename "$0")}" in
    rollback|DCPRO_KindleUI_Rollback.sh) MODE=rollback;;
    install|DCPRO_KindleUI_Trial.sh) MODE=install;;
    *) echo 'Use install or rollback'; exit 2;;
esac
fail(){ printf 'FAIL: %s\n' "$*" >&2; exit 1; }
exists(){ [ -e "$1" ] || [ -L "$1" ]; }
real_dir(){ [ -d "$1" ] && [ ! -L "$1" ]; }
real_file(){ [ -f "$1" ] && [ ! -L "$1" ]; }
[ "$(id -u)" = 0 ] || fail 'Run using root SH Integration'
real_dir "$ROOT/documents" || fail 'Kindle documents missing'
LOG="$ROOT/documents/DCPRO_KindleUI_Trial.log"
if exists "$LOG"; then real_file "$LOG" || fail 'Unexpected log type'; fi
exec >>"$LOG" 2>&1
printf '\n--- %s : %s ---\n' "$MODE" "$(date)"
real_file "$ROOT/DISABLE_INTENTSHIELD_BOOT" || fail 'Disable Auto Boot first'
! exists "$ROOT/ENABLE_INTENTSHIELD_BOOT" || fail 'Auto Boot enable marker present'
for f in /proc/[0-9]*/cmdline; do
    [ -r "$f" ] || continue
    v=$(tr '\000' ' ' < "$f" 2>/dev/null || :)
    case "$v" in *luajit*reader.lua*) fail 'Exit KOReader completely first';; esac
done
KR=
for d in "$ROOT/koreader" "$ROOT/extensions/koreader"; do
    if real_dir "$d" && real_file "$d/koreader.sh" && real_dir "$d/plugins"; then
        [ -z "$KR" ] || fail 'Multiple KOReader installations'
        KR="$d"
    fi
done
[ -n "$KR" ] || fail 'KOReader not found'
P="$KR/plugins"
Z="$P/zenos.koplugin"
K="$P/kindleui.koplugin"
SAVED="$STATE/zenos.koplugin"
RETIRED="$STATE/kindleui.disabled"
COMMITTED=0
SWAPPING=0
OWN_LOCK=0
restore_zen(){
    real_dir "$STATE" && real_dir "$SAVED" || return 1
    ! exists "$Z" || return 1
    if exists "$K"; then
        real_dir "$K" && ! exists "$RETIRED" || return 1
        mv "$K" "$RETIRED" || return 1
    fi
    mv "$SAVED" "$Z" || return 1
    sync || return 1
}
finish(){
    rc=$?
    trap - EXIT HUP INT TERM
    if [ "$MODE" = install ] && [ "$COMMITTED" = 0 ] && [ "$SWAPPING" = 1 ] && [ "$OWN_LOCK" = 1 ] && real_dir "$SAVED" && ! exists "$Z"; then
        if restore_zen; then echo 'Recovery: ZenOS restored'; else echo 'Recovery incomplete: run rollback after inspecting state'; fi
    fi
    if [ "$OWN_LOCK" = 1 ]; then rmdir "$LOCK" || :; fi
    exit "$rc"
}
trap finish EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir "$LOCK" || fail 'Trial lock exists; do not remove while a trial script is running'
OWN_LOCK=1
if [ "$MODE" = rollback ]; then
    real_dir "$STATE" || fail 'No trial backup directory'
    if real_dir "$SAVED"; then
        restore_zen || fail 'Rollback incomplete; backup preserved; inspect log'
    elif real_dir "$Z" && ! exists "$K"; then
        echo 'ZenOS already present, KindleUI absent'
    else
        fail 'Unexpected rollback state; no overwrite attempted'
    fi
    echo 'PASS: ZenOS restored. Set Start with to the previous choice in KOReader.'
    echo 'Shield/boot markers unchanged; re-enable only after verifying UI.'
    exit 0
fi
# Start with shield inhibited. This marker is never removed by this script.
real_file "$ROOT/DISABLE_INTENTGATE" || fail 'Create DISABLE_INTENTGATE at USB root before trial'
real_file "$KR/git-rev" || fail 'Missing KOReader git-rev'
KV=$(head -n 1 "$KR/git-rev")
case "$KV" in v2026.07.1|2026.07.1) ;; *) fail "Requires exact KOReader 2026.07.1, found $KV";; esac
MODEL_CODE=$(cut -c4-6 /proc/usid 2>/dev/null || :)
case "$MODEL_CODE" in 22D|25T|23A|2AQ|2AP|1XH|22C) ;; *) fail 'First trial restricted to Kindle Basic 2022';; esac
real_dir "$Z" && real_file "$Z/main.lua" || fail 'Installed ZenOS required'
for plugin in kindleui KindleUI bookshelf simpleui SimpleUI vertical_library_scroll dcghostguardpro; do
    ! exists "$P/$plugin.koplugin" || fail "Conflicting plugin: $plugin"
done
IG="$P/dcprointentgate.koplugin"
real_dir "$IG" && real_file "$IG/update-version.txt" || fail 'Installed IntentShield required'
[ "$(cat "$IG/update-version.txt")" = 12310 ] || fail 'Requires IntentShield 1.2.3 (12310)'
SUMS="$ROOT/GhostGuardIntentTrial/SHA256SUMS"
real_file "$SUMS" || fail 'Installed IntentShield checksum list missing'
for cmd in sha256sum unzip sync; do command -v "$cmd" >/dev/null || fail "$cmd missing"; done
(cd "$IG" && sha256sum -c "$SUMS") || fail 'IntentShield integrity check failed'
! exists "$STATE" || fail 'Prior trial state exists; archive it manually after rollback'
mkdir "$STATE" || fail 'Create trial state failed'
mkdir "$STATE/staged" || fail 'Create staging failed'
# Keep the existing settings for reference only. Never overwrite live settings on rollback.
if real_file "$KR/settings.reader.lua"; then cp "$KR/settings.reader.lua" "$STATE/settings.reader.lua.before" || fail 'Settings backup failed'; fi
ZIP="$STATE/upstream.zip"
LOCAL="$ROOT/documents/kindleui.koplugin.zip"
if exists "$LOCAL"; then
    real_file "$LOCAL" || fail 'Unexpected local archive type'
    cp "$LOCAL" "$ZIP" || fail 'Copy archive failed'
else
    command -v curl >/dev/null || fail 'curl unavailable; put official ZIP in documents'
    curl -fLsS --connect-timeout 20 --max-time 240 "$URL" -o "$ZIP" || fail 'Download failed; use official ZIP offline'
fi
printf '%s  %s\n' "$SHA" "$ZIP" | sha256sum -c - || fail 'KindleUI archive SHA256 mismatch'
unzip -q "$ZIP" -d "$STATE/staged" || fail 'Extract failed'
NEW="$STATE/staged/kindleui.koplugin"
real_dir "$NEW" && real_file "$NEW/main.lua" && real_file "$NEW/_meta.lua" && real_file "$NEW/kindleui_main.lua" && real_file "$NEW/LICENSE" || fail 'Unexpected archive layout'
grep -Eq 'version[[:space:]]*=[[:space:]]*"0\.1\.2"' "$NEW/_meta.lua" || fail 'KindleUI version mismatch'
# Intentionally skip optional patches, UI integrations and all IntentShield changes.
! exists "$K" && ! exists "$SAVED" || fail 'Destination already exists'
# Flush downloaded files before removing ZenOS from the active plugin directory.
sync || fail 'Pre-swap sync failed'
SWAPPING=1
mv "$Z" "$SAVED" || fail 'Backup ZenOS failed'
! exists "$K" || fail 'KindleUI destination appeared unexpectedly'
mv "$NEW" "$K" || fail 'Activate KindleUI failed'
sync || fail 'Post-swap sync failed'
COMMITTED=1
echo 'PASS: KindleUI staged and activated; ZenOS backup preserved.'
echo 'No shield, license, OTA, boot marker, firmware or optional patch modified.'
echo 'Open KOReader manually with shield OFF first; select Start with > bookshelf.'
echo 'Do not run production OneClick or Smart Update during trial. See test checklist.'
