#!/bin/sh
# KPM install/upgrade hook; use the exact released OneClick, never nested KPM.
set -eu
ROOT=/mnt/us
HERE=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
fail(){ printf 'DCPRO KPM: %s\n' "$*" >&2; exit 1; }
cd "$HERE"
[ -f DCPRO_IntentShield_OneClick_Install.sh ] && [ ! -L DCPRO_IntentShield_OneClick_Install.sh ] || fail 'missing installer'
sha256sum -c installer.sha256 || fail 'installer checksum mismatch'
seq=$(cat sequence.txt)
case "$seq" in ''|*[!0-9]*) fail 'invalid package sequence';; esac
[ "$seq" -gt 0 ] && [ "$seq" -le 999999999 ] || fail 'invalid package sequence'
KR=
for d in "$ROOT/koreader" "$ROOT/extensions/koreader"; do
    if [ -f "$d/koreader.sh" ] && [ -d "$d/plugins" ]; then
        [ -z "$KR" ] || fail 'multiple KOReader roots; resolve manually'
        KR="$d"
    fi
done
[ -n "$KR" ] || fail 'KOReader dependency missing on disk; install/repair koreader first'
cur="$KR/plugins/dcprointentgate.koplugin/update-version.txt"
if [ -e "$cur" ] || [ -L "$cur" ]; then
    [ -f "$cur" ] && [ ! -L "$cur" ] || fail 'invalid installed version marker'
    installed=$(cat "$cur")
    case "$installed" in ''|*[!0-9]*) fail 'invalid installed version';; esac
    [ "$installed" -le 999999999 ] || fail 'invalid installed version'
    [ "$installed" -le "$seq" ] || fail 'installed IntentShield is newer; refresh KPM index or use OTA'
fi
# OneClick itself checks root, supported model, active KOReader processes,
# compatibility, signatures/checksums, license preservation and rescue markers.
# KOReader exists, so its KPM dependency install branch is skipped.
printf 'DCPRO KPM: running release OneClick (sequence %s); see GhostGuard_Reports/IntentGate/IntentShield_OneClick.log\n' "$seq"
if sh "$HERE/DCPRO_IntentShield_OneClick_Install.sh"; then
    [ -f "$cur" ] && [ "$(cat "$cur")" = "$seq" ] || fail 'installed version verification failed'
    printf 'DCPRO KPM: installation verified; open KOReader manually.\n'
else
    fail 'OneClick failed; check installer log; no automatic reboot'
fi
