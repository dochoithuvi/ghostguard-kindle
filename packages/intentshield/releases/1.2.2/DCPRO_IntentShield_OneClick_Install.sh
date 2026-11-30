#!/bin/sh
# DCPRO IntentShield 1.2.2 Stable - network OneClick.
# Install KOReader through KPM; install verified ZenOS release; install local embedded IntentShield.
set -eu
ROOT=/mnt/us
LOG="$ROOT/GhostGuard_Reports/IntentGate/IntentShield_OneClick.log"
mkdir -p "$ROOT/documents" "$(dirname "$LOG")"
exec >>"$LOG" 2>&1
# Progress UI: stage count (not a guessed download percentage).
# FBInk is preferred; Kindle eips is a fallback. Neither is required to install.
FBINK=$(command -v fbink 2>/dev/null || :)
if [ -z "$FBINK" ]; then
    for b in /var/local/kmc/bin/fbink /var/local/kmc/kindlehf/bin/fbink /var/local/kmc/kindlepw2/bin/fbink /mnt/us/koreader/fbink /mnt/us/extensions/koreader/fbink; do
        if [ -x "$b" ]; then FBINK="$b"; break; fi
    done
fi
EIPS=$(command -v eips 2>/dev/null || :)
SCREEN_MODE=none
if [ -n "$FBINK" ] && "$FBINK" -c -S 2 -x 1 -y 1 -r 'DCPRO IntentShield' </dev/null >/dev/null 2>&1; then
    SCREEN_MODE=fbink
elif [ -n "$EIPS" ]; then
    "$EIPS" -c </dev/null >/dev/null 2>&1 || :
    SCREEN_MODE=eips
fi
line(){
    case "$SCREEN_MODE" in
        fbink) "$FBINK" -S 2 -x 1 -y "$1" -r "$2" </dev/null >/dev/null 2>&1 || :;;
        eips) "$EIPS" 1 "$1" "$(printf '%-44s' "$2")" </dev/null >/dev/null 2>&1 || :;;
    esac
    return 0
}
line 1 'DCPRO IntentShield'
line 2 '1.2.2 Stable + Kindle Library'
# KOReader v2026.07.1 Kindle serial code mapping (positions 4-6).
model_from_code(){
    case "$1" in
        0PP|0T1|0T2|0T3|0T4|0T5|0T6|0T7|0TJ|0TK|0TL|0TM|0TN|102|103|16Q|16R|16S|16T|16U|16V) echo 'Kindle Paperwhite 4 (2018)';;
        10L|0WF|0WG|0WH|0WJ|0VB) echo 'Kindle Basic 2019 (10th gen)';;
        22D|25T|23A|2AQ|2AP|1XH|22C) echo 'Kindle Basic 2022';;
        A89|3L2|3L3|3L4|3L5|3L6|3KM) echo 'Kindle Basic 2024';;
        *) return 1;;
    esac
}
SERIAL=$(tr -d '\r\n' </proc/usid 2>/dev/null || :)
MODEL='Unsupported Kindle'
case "$SERIAL" in
    G???????????????)
        CODE=$(printf '%s' "$SERIAL" | cut -c4-6)
        MODEL=$(model_from_code "$CODE") || MODEL='Unsupported Kindle';;
esac
unset SERIAL
line 3 "$MODEL"
printf 'DETECTED MODEL: %s\n' "$MODEL"
line 4 '--------------------------------'
STEP=0
LABEL='Starting installer'
DONE=0
OWN_TMP=0
ERROR_MSG=''
KPM_WORKER=''
cleanup(){
    rc=$?
    trap - EXIT HUP INT TERM
    if [ -n "$KPM_WORKER" ]; then kpm_index_stop; fi
    if [ "$DONE" -ne 1 ]; then
        [ "$rc" -ne 0 ] || rc=1
        line 13 'INSTALL FAILED'
        line 14 "Step $STEP: $LABEL"
        line 15 "${ERROR_MSG:-See installer log for details}"
        line 16 'GhostGuard_Reports/IntentGate/'
        printf 'FAIL: step %s (%s), exit %s\n' "$STEP" "$LABEL" "$rc"
        [ "$SCREEN_MODE" = none ] || sleep 6
    fi
    if [ "$OWN_TMP" -eq 1 ] && [ -d "$T" ]; then rm -rf "$T"; fi
    exit "$rc"
}
trap cleanup EXIT
trap 'ERROR_MSG="Installation interrupted"; exit 130' HUP INT TERM
fail(){ ERROR_MSG="$*"; echo "FAIL: $*"; exit 1; }
stage(){
    STEP="$1"; LABEL="$2"
    bar=''; i=1
    while [ "$i" -le 9 ]; do
        if [ "$i" -lt "$STEP" ]; then bar="${bar}#"; elif [ "$i" -eq "$STEP" ]; then bar="${bar}>"; else bar="${bar}-"; fi
        i=$((i+1))
    done
    line 5 "[$bar] Step $STEP / 9"
    line 7 "$LABEL"
    line 9 'Working...'
    line 11 'Please keep Kindle powered on.'
    printf 'STEP %s/9: %s\n' "$STEP" "$LABEL"
}
# Poll the actual worker from the foreground. No heartbeat subprocess to kill/wait.
# A slow final sync is explicitly reported; do not pretend it completed or interrupt it.
run_busy(){
    download_file="$1"; shift
    "$@" &
    worker=$!
    elapsed=0
    while kill -0 "$worker" 2>/dev/null; do
        sleep 1
        elapsed=$((elapsed+1))
        if [ "$((elapsed % 5))" -eq 0 ]; then
            if [ -n "$download_file" ] && [ -f "$download_file" ]; then
                bytes=$(wc -c < "$download_file" 2>/dev/null || echo 0)
                kb=$((bytes/1024))
                line 9 "Working: ${elapsed}s | ${kb:-0} KB"
            else
                line 9 "Working: ${elapsed}s"
            fi
        fi
        if [ "$STEP" -eq 9 ] && [ "$elapsed" -eq 90 ] && [ "$download_file" = "" ]; then
            printf 'PENDING: sync still running after 90s (PID %s); do not reboot or unplug.\n' "$worker"
            line 7 'Storage still busy - not finished'
            line 11 'Do not reboot or disconnect.'
            line 13 'See log if this persists.'
        fi
    done
    status=0
    wait "$worker" || status=$?
    printf 'Worker exit: step %s, rc=%s, elapsed=%ss\n' "$STEP" "$status" "$elapsed"
    return "$status"
}
# Bounded metadata operations; never interrupt package installation or sync.
kpm_index_stop(){
    [ -n "$KPM_WORKER" ] || return 0
    if [ -f "$T/kpm-group.ready" ] && [ "$(cat "$T/kpm-group.ready")" = "$KPM_WORKER" ]; then
        kill -TERM "-$KPM_WORKER" 2>/dev/null || :
        sleep 3
        kill -KILL "-$KPM_WORKER" 2>/dev/null || :
    else
        kill -TERM "$KPM_WORKER" 2>/dev/null || :
        sleep 1
        kill -KILL "$KPM_WORKER" 2>/dev/null || :
    fi
    wait "$KPM_WORKER" 2>/dev/null || :
    KPM_WORKER=''
}
kpm_index_run(){
    limit="$1"; shift
    command -v setsid >/dev/null 2>&1 || { echo 'KPM timeout requires setsid'; return 125; }
    rm -f "$T/kpm-group.ready"
    setsid /bin/sh -c '
        ready=$1; shift
        ids=$(sed "s/^.*) //" /proc/$$/stat | awk "{print \$3,\$4}")
        [ "$ids" = "$$ $$" ] || exit 125
        printf "%s\n" "$$" > "$ready" || exit 125
        exec "$@"
    ' sh "$T/kpm-group.ready" "$@" &
    KPM_WORKER=$!
    elapsed=0
    while kill -0 "$KPM_WORKER" 2>/dev/null; do
        sleep 1
        elapsed=$((elapsed+1))
        if [ "$((elapsed % 5))" -eq 0 ]; then line 9 "Working: $elapsed / $limit sec"; fi
        if [ "$elapsed" -ge "$limit" ] && kill -0 "$KPM_WORKER" 2>/dev/null; then
            printf 'TIMEOUT: KPM metadata operation after %ss\n' "$elapsed"
            line 7 'KPM timeout - stopping'
            kpm_index_stop
            return 124
        fi
    done
    status=0
    wait "$KPM_WORKER" || status=$?
    KPM_WORKER=''
    rm -f "$T/kpm-group.ready"
    printf 'KPM metadata exit: rc=%s, elapsed=%ss\n' "$status" "$elapsed"
    return "$status"
}

stage 1 'Checking Kindle and tools'
[ "$MODEL" != 'Unsupported Kindle' ] || fail 'Unsupported Kindle model; no installation performed'
[ "$(id -u)" = 0 ] || fail "Run through root SH Integration"
for f in /proc/[0-9]*/cmdline; do
    [ -r "$f" ] || continue
    v=$(tr '\000' ' ' < "$f" 2>/dev/null || :)
    case "$v" in *luajit*reader.lua*) fail "Exit KOReader first";; esac
done
command -v sha256sum >/dev/null || fail "sha256sum missing"
command -v unzip >/dev/null || fail "unzip missing"
command -v base64 >/dev/null || fail "base64 missing"
T="$ROOT/.intentshield-oneclick-$$"
mkdir "$T"
OWN_TMP=1
detect_ko(){
    KR=
    for d in "$ROOT/koreader" "$ROOT/extensions/koreader"; do
        if [ -f "$d/koreader.sh" ] && [ -d "$d/plugins" ]; then
            [ -z "$KR" ] || fail "Multiple KOReader roots"
            KR="$d"
        fi
    done
}
detect_ko
stage 2 'Checking KOReader and KPM'
if [ -z "$KR" ]; then
    KPM=
    for k in /var/local/kmc/bin/kpm /var/local/kmc/kindlehf/bin/kpm /var/local/kmc/kindlepw2/bin/kpm; do
        if [ -x "$k" ]; then KPM="$k"; break; fi
    done
    [ -n "$KPM" ] || fail "Install KPM first (;kpm)"
    if kpm_index_run 30 "$KPM" -y list-repo > "$T/kpm-repos.log" 2>&1; then cat "$T/kpm-repos.log"; else cat "$T/kpm-repos.log"; fail 'KPM list-repo failed'; fi
    repos=$(cat "$T/kpm-repos.log")
    case "$repos" in *kindlemodding*) ;; *) kpm_index_run 60 "$KPM" -y add-repo https://repo.kindlemodding.org/manifest.v2.json || fail 'KPM repository failed';; esac
    stage 3 'Updating KPM package index'
    if kpm_index_run 120 "$KPM" -y update; then :; else
        rc=$?
        case "$rc" in 124|125|126|127|1[3-9][0-9]|2[0-5][0-9]) fail 'KPM timeout/error; check Wi-Fi and KPM';;
        *) line 7 'KPM update failed - retrying once'; sleep 3; kpm_index_run 120 "$KPM" -y update || fail 'KPM update failed';; esac
    fi
    stage 4 'Downloading / installing KOReader'
    run_busy '' "$KPM" -y install koreader || fail "KOReader install"
    detect_ko
    [ -n "$KR" ] || fail "KOReader root not found"
else
    line 9 'KOReader already installed.'
    echo 'SKIP: KOReader already installed; KPM steps 3/4 skipped.'
fi
for f in /proc/[0-9]*/cmdline; do
    [ -r "$f" ] || continue
    v=$(tr '\000' ' ' < "$f" 2>/dev/null || :)
    case "$v" in *luajit*reader.lua*) fail "Exit KOReader first";; esac
done
# Compatibility checks use real installed versions, not the KPM package label.
version_at_least(){
    awk -v version="$1" -v major="$2" -v minor="$3" 'BEGIN {
        sub(/^v/,"",version); sub(/-[0-9]+-g[0-9a-f]+.*$/,"",version); n=split(version,v,".");
        if(n<2 || v[1]!~/^[0-9]+$/ || v[2]!~/^[0-9]+$/) exit 1;
        exit !((v[1]+0>major+0) || (v[1]+0==major+0 && v[2]+0>=minor+0))
    }'
}
lua_check(){
    check_file="$1"
    [ -x "$KR/luajit" ] || return 1
    (cd "$KR"; DCPRO_CHECK_FILE="$check_file" LD_LIBRARY_PATH="$KR/libs:$KR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$KR/luajit" -e 'assert(loadfile(os.getenv("DCPRO_CHECK_FILE")))')
}
# Each anchor must occur exactly once. Unknown layouts are never edited.
unique(){ [ "$(grep -Fxc "$2" "$1" || :)" = 1 ]; }
unique_fragment(){ [ "$(grep -Fc "$2" "$1" || :)" = 1 ]; }
prepare_gesture(){
    g="$1"; out="$2"
    [ -f "$g" ] || return 1
    if grep -Fq 'DCPRO_KOREADER_GESTURE_NIL_GUARD_V1' "$g"; then
        for mark in 'normalizeTouchCoordinates(self.current_tev, self.initial_tev)' 'DCPRO Gesture nil-guard dropped incomplete path frame' 'sane_touch_frame = normalizeTouchCoordinates'; do grep -Fq "$mark" "$g" || return 1; done
        cp "$g" "$out"; return
    fi
    [ "$(grep -c '^local Contact = {}' "$g" || :)" = 1 ] || return 1
    for anchor in 'function Contact:isTwoFingerTap(buddy_contact)' 'function Contact:getPath(simple, diagonal, initial_tev)' 'function Contact:isSwipe()' 'function GestureDetector:feedEvent(tevs)' '    initial_tev = initial_tev or self.initial_tev' '        local ges = contact.state(contact)'; do unique "$g" "$anchor" || return 1; done
    for anchor in 'local y_diff0 = math.abs(self.current_tev.y - self.initial_tev.y)' 'local y_diff = self.current_tev.y - initial_tev.y' 'function GestureDetector:dropContact(contact)'; do unique_fragment "$g" "$anchor" || return 1; done
    awk '
      /^local Contact = \{\}/ {
        print
        print "-- DCPRO_KOREADER_GESTURE_NIL_GUARD_V1"
        print "local function normalizeTouchCoordinates(current_tev, initial_tev)"
        print "    if not current_tev or not initial_tev then return false end"
        print "    if initial_tev.x == nil and current_tev.x ~= nil then initial_tev.x = current_tev.x end"
        print "    if initial_tev.y == nil and current_tev.y ~= nil then initial_tev.y = current_tev.y end"
        print "    if current_tev.x == nil and initial_tev.x ~= nil then current_tev.x = initial_tev.x end"
        print "    if current_tev.y == nil and initial_tev.y ~= nil then current_tev.y = initial_tev.y end"
        print "    return current_tev.x ~= nil and current_tev.y ~= nil and initial_tev.x ~= nil and initial_tev.y ~= nil"
        print "end"; next
      }
      /^function Contact:isTwoFingerTap\(buddy_contact\)$/ {
        print
        print "    if not buddy_contact or not normalizeTouchCoordinates(self.current_tev, self.initial_tev) or not normalizeTouchCoordinates(buddy_contact.current_tev, buddy_contact.initial_tev) or not self.current_tev.timev or not self.initial_tev.timev or not buddy_contact.current_tev.timev or not buddy_contact.initial_tev.timev then"
        print "        logger.warn(\"DCPRO Gesture nil-guard dropped incomplete two-finger tap frame\")"
        print "        return"
        print "    end"; next
      }
      /^function Contact:getPath\(simple, diagonal, initial_tev\)$/ { inpath=1; print; next }
      inpath && /^    initial_tev = initial_tev or self.initial_tev$/ {
        print
        print "    if not normalizeTouchCoordinates(self.current_tev, initial_tev) then"
        print "        logger.warn(\"DCPRO Gesture nil-guard dropped incomplete path frame\")"
        print "        return nil, 0"
        print "    end"; inpath=0; next
      }
      /^function Contact:isSwipe\(\)$/ {
        print
        print "    if not normalizeTouchCoordinates(self.current_tev, self.initial_tev) or not self.current_tev.timev or not self.initial_tev.timev then return end"; next
      }
      /^        local ges = contact.state\(contact\)$/ {
        print "        local sane_touch_frame = true"
        print "        if contact.initial_tev then sane_touch_frame = normalizeTouchCoordinates(contact.current_tev, contact.initial_tev) end"
        print "        local ges"
        print "        if sane_touch_frame then ges = contact.state(contact)"
        print "        elseif tev.id == -1 then self:dropContact(contact) end"; next
      }
      {print}
    ' "$g" > "$out" || return 1
    for mark in 'DCPRO_KOREADER_GESTURE_NIL_GUARD_V1' 'normalizeTouchCoordinates(self.current_tev, self.initial_tev)' 'DCPRO Gesture nil-guard dropped incomplete path frame' 'sane_touch_frame = normalizeTouchCoordinates'; do grep -Fq "$mark" "$out" || return 1; done
}
prepare_touchmenu(){
    g="$1"; out="$2"
    [ -f "$g" ] || return 1
    if grep -Fq 'DCPRO_KOREADER_TOUCHMENU_PAGE_GUARD_V1' "$g"; then
        [ "$(grep -Fc 'if self.page == nil or self.page_num == nil then' "$g" || :)" = 2 ] || return 1
        grep -Fq 'if nb == nil or self.page_num == nil then' "$g" || return 1
        cp "$g" "$out"; return
    fi
    for anchor in 'function TouchMenu:onNextPage()' 'function TouchMenu:onPrevPage()' 'function TouchMenu:onGotoPage(nb)'; do unique "$g" "$anchor" || return 1; done
    for anchor in 'return self:onGotoPage(self.page + 1)' 'return self:onGotoPage(self.page - 1)' 'if nb > self.page_num then'; do unique_fragment "$g" "$anchor" || return 1; done
    awk '
      /^function TouchMenu:onNextPage\(\)$/ { print "-- DCPRO_KOREADER_TOUCHMENU_PAGE_GUARD_V1"; print; print "    if self.page == nil or self.page_num == nil then return true end"; next }
      /^function TouchMenu:onPrevPage\(\)$/ { print; print "    if self.page == nil or self.page_num == nil then return true end"; next }
      /^function TouchMenu:onGotoPage\(nb\)$/ { print; print "    if nb == nil or self.page_num == nil then return true end"; next }
      {print}
    ' "$g" > "$out" || return 1
    [ "$(grep -Fc 'if self.page == nil or self.page_num == nil then' "$out" || :)" = 2 ] && grep -Fq 'if nb == nil or self.page_num == nil then' "$out"
}
apply_guards(){
    G="$KR/frontend/device/gesturedetector.lua"; M="$KR/frontend/ui/widget/touchmenu.lua"
    # Stage and syntax-check BOTH before modifying either. Back up actual bytes, including a previous version if necessary.
    prepare_gesture "$G" "$T/gesture.lua" || fail "GestureGuard: unrecognized KOReader source (not patched)"
    prepare_touchmenu "$M" "$T/touchmenu.lua" || fail "TouchMenuGuard: unrecognized KOReader source (not patched)"
    lua_check "$T/gesture.lua" && lua_check "$T/touchmenu.lua" || fail "KOReader LuaJIT syntax check failed (not patched)"
    if cmp -s "$G" "$T/gesture.lua" && cmp -s "$M" "$T/touchmenu.lua"; then echo 'PASS: KOReader guards already present'; return; fi
    GD="$ROOT/.dcpro_intentshield/core-backup-$(date +%Y%m%d-%H%M%S)-$$"
    mkdir -p "$GD" || fail 'Create core backup'
    cp "$G" "$GD/gesturedetector.lua" && cp "$M" "$GD/touchmenu.lua" && cmp -s "$G" "$GD/gesturedetector.lua" && cmp -s "$M" "$GD/touchmenu.lua" || fail 'Core backup verification'
    printf '%s\n' "$KR" > "$GD/koreader-root.txt"
    printf '%s\n' "$KO_VERSION" > "$GD/version.txt"
    if ! mv -f "$T/gesture.lua" "$G" || ! mv -f "$T/touchmenu.lua" "$M"; then
        cp "$GD/gesturedetector.lua" "$G" && cp "$GD/touchmenu.lua" "$M" || fail "Core restore failed: $GD"
        fail 'Core guard commit failed; restored originals'
    fi
    echo "PASS: GestureGuard and TouchMenuGuard; backups $GD"
}
# GitHub REST pretty-printed JSON: exact asset name, digest and URL; reject ambiguity.
parse_zen_release(){
    awk '
      /^  "tag_name": / {x=$0; sub(/^  "tag_name": "/,"",x); sub(/",?$/,"",x); tag=x; tags++}
      /^  "(draft|prerelease)": / {if ($0 !~ /: false,?$/) bad=1; flags++}
      /^      "name": / {active=($0 ~ /^      "name": "zenos\.koplugin\.zip",?$/); if(active) names++}
      active && /^      "digest": / {x=$0; sub(/^      "digest": "sha256:/,"",x); sub(/",?$/,"",x); digest=x; hashes++}
      active && /^      "browser_download_url": / {x=$0; sub(/^      "browser_download_url": "/,"",x); sub(/",?$/,"",x); url=x; urls++}
      END { if(bad || flags!=2 || tags!=1 || names!=1 || hashes!=1 || urls!=1 || length(digest)!=64 || digest!~/^[0-9a-f]+$/ || tag!~/^v[0-9]+\.[0-9]+\.[0-9]+$/ || url!="https://github.com/xZenLabs/zen-os/releases/download/"tag"/zenos.koplugin.zip") exit 1; print tag; print digest; print url }
    ' "$1"
}
zen_version(){
    awk 'BEGIN {n=0} /^[[:space:]]*version[[:space:]]*=[[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+",?[[:space:]]*$/ {v=$0; sub(/^[^"]*"/,"",v); sub(/".*/,"",v); n++} END {if(n!=1) exit 1; print v}' "$1/_meta.lua"
}
check_zen_capabilities(){
    z="$1"
    [ -f "$z/main.lua" ] && [ -f "$z/config/defaults.lua" ] && [ -f "$z/fonts/readerly/Readerly_R-Regular.ttf" ] && [ -f "$z/icons/settings_lightning_bolt.svg" ] && [ -f "$z/modules/menu/app_launcher/plugin_scan.lua" ] && grep -Fq '__menu_submenu' "$z/modules/menu/app_launcher/plugin_scan.lua"
}
KO_VERSION=$(head -n 1 "$KR/git-rev" 2>/dev/null) || fail "KOReader git-rev missing"
version_at_least "$KO_VERSION" 2026 3 || fail "ZenOS requires KOReader 2026.03 or newer"
echo "Actual KOReader version: $KO_VERSION"
stage 5 'Checking KOReader stability guards'
apply_guards
stage 6 'Checking / downloading ZenOS' 
P="$KR/plugins"
[ ! -d "$P/zen_ui.koplugin" ] || fail "Migrate old Zen UI using official Zen UI update before continuing"
[ ! -d "$P/projecttitle.koplugin" ] || fail "Disable Project: Title before continuing"
[ ! -d "$P/simpleui.koplugin" ] || fail "Disable legacy SimpleUI before continuing"
if [ ! -d "$P/zenos.koplugin" ]; then
    # Resolve latest stable at install time; no fixed version or fixed ZIP URL.
    API=https://api.github.com/repos/xZenLabs/zen-os/releases/latest
    if command -v curl >/dev/null; then
        run_busy '' curl -fLSs --connect-timeout 20 --max-time 120 -H 'Accept: application/vnd.github+json' "$API" -o "$T/zen-release.json" || fail 'ZenOS release metadata'
    else
        run_busy '' wget -O "$T/zen-release.json" "$API" || fail 'ZenOS release metadata'
    fi
    parse_zen_release "$T/zen-release.json" > "$T/zen-release.txt" || fail 'ZenOS release metadata / SHA256 unavailable'
    ZTAG=$(sed -n '1p' "$T/zen-release.txt"); ZSHA=$(sed -n '2p' "$T/zen-release.txt"); URL=$(sed -n '3p' "$T/zen-release.txt")
    version_at_least "$ZTAG" 4 3 || fail 'ZenOS stable release below 4.3'
    echo "Selected ZenOS stable: $ZTAG"
    if command -v curl >/dev/null; then
        run_busy "$T/zen.zip" curl -fLSs --connect-timeout 20 --max-time 900 "$URL" -o "$T/zen.zip" || fail "ZenOS download"
    else
        run_busy "$T/zen.zip" wget -O "$T/zen.zip" "$URL" || fail "ZenOS download"
    fi
    stage 7 'Verifying / installing ZenOS'
    printf '%s  %s\n' "$ZSHA" "$T/zen.zip" | sha256sum -c - || fail 'ZenOS checksum'
    run_busy '' unzip -q "$T/zen.zip" -d "$T/zen" || fail "ZenOS extraction"
    Z="$T/zen/zenos.koplugin"
    check_zen_capabilities "$Z" || fail 'ZenOS capability mismatch; existing files not replaced'
    ZVER=$(zen_version "$Z") || fail 'ZenOS _meta version missing'
    [ "v$ZVER" = "$ZTAG" ] || fail 'ZenOS version differs from release tag'
    [ "$ZVER" = 4.3.2 ] || fail "1.2.2 Stable requires ZenOS 4.3.2 for fresh installation"
    [ -f "$Z/icons/zenfm.svg" ] || fail "ZenFM icon missing"
    D="$Z/config/defaults.lua"
    # Exact old default schema only. Do not silently write partial settings on future schemas.
    for anchor in 'local library_font_default = FontLanguage.supportsBundledFonts()' '    and LibraryFontPath.BUNDLED_DEFAULT or "default"' '    navbar = {' '            "books", "authors", "series", "languages", "home", "continue", "favorites",' '    library_font = {' '        font_face = library_font_default,' '        font_size = 18,'; do unique "$D" "$anchor" || fail 'ZenOS defaults schema changed; not patched'; done
    if grep -Fq 'custom_tabs =' "$D"; then fail 'ZenOS custom tab defaults changed; not patched'; fi
    echo "Verified ZenOS $ZVER and Navbar schema"
    # Fresh-install defaults only; no modifications to existing user preferences.
    awk '
      /local library_font_default = FontLanguage.supportsBundledFonts\(\)/ {print "local library_font_default = FontLanguage.supportsBundledFonts()"; getline; print "    and \"fonts/readerly/Readerly_R-Regular.ttf\" or \"default\""; next}
      /^    navbar = \{/ {n=1; print; print "        custom_tabs = {{id = \"ct_1\", type = \"plugin\", label = \"DCPRO IntentShield™\", plugin_title = \"DCPRO IntentShield™\", icon = \"settings_lightning_bolt\", plugin = {key = \"dcprointentgate\", method = \"__menu_submenu\"}}, {id = \"ct_2\", type = \"plugin\", label = \"ZenFM\", plugin_title = \"ZenFM\", icon = \"zenfm\", plugin = {key = \"zenfm\", method = \"__menu_submenu\"}}},"; print "        next_custom_id = 2,"; next}
      n && /show_tabs = \{/ {print; print "            ct_1 = true,"; print "            ct_2 = true,"; next}
      n && /^( +)kindle = false,/ {sub(/false/,"true"); print; next}
      n && /^( +)(continue|favorites|authors|series) = true,/ {sub(/true/,"false"); print; next}
      n && /"books", "authors", "series", "languages", "home", "continue", "favorites",/ {print "            \"books\", \"home\", \"ct_1\", \"ct_2\", \"kindle\","; next}
      n && /^    \},/ {n=0}
      {print}
    ' "$Z/config/defaults.lua" > "$Z/config/defaults.lua.dcpro"
    grep -Fq 'key = "dcprointentgate"' "$Z/config/defaults.lua.dcpro" || fail "Navbar anchor"
    grep -Fq 'fonts/readerly/Readerly_R-Regular.ttf' "$Z/config/defaults.lua.dcpro" || fail "Font anchor"
    grep -Fq '"books", "home", "ct_1", "ct_2",' "$Z/config/defaults.lua.dcpro" || fail 'Navbar order anchor'
    lua_check "$Z/config/defaults.lua.dcpro" || fail 'ZenOS defaults syntax check'
    mv "$Z/config/defaults.lua.dcpro" "$Z/config/defaults.lua"
    mv "$Z" "$P/zenos.koplugin" || fail "ZenOS install"
    DCPRO_FRESH_ZEN=1
    Z="$P/zenos.koplugin"
else
    Z="$P/zenos.koplugin"
    ZVER=$(zen_version "$Z") || fail 'Existing ZenOS version unknown'
    version_at_least "$ZVER" 4 3 || fail 'Existing ZenOS below 4.3; upgrade using upstream before retry'
    check_zen_capabilities "$Z" || fail 'Existing ZenOS capability mismatch; not overwritten'
    echo "Existing ZenOS $ZVER preserved; configure Navbar/font through Zen Settings if desired"
fi
# ZenFM addon: pinned upstream bundle, no daemon startup; no modification of IntentShield.
install_zenfm(){
    ZF="$P/zenfm.koplugin"
    [ -f "$Z/icons/zenfm.svg" ] && [ -f "$Z/modules/menu/app_launcher/plugin_scan.lua" ] && grep -Fq '__menu_submenu' "$Z/modules/menu/app_launcher/plugin_scan.lua" || fail 'ZenOS navbar capability missing'
    [ ! -L "$ZF" ] || fail 'Unexpected ZenFM symlink'
    if [ -d "$ZF" ]; then
        [ -f "$ZF/main.lua" ] && [ -f "$ZF/_meta.lua" ] || fail 'Existing ZenFM incomplete; not overwritten'
        echo 'SKIP: existing ZenFM retained (including settings).'
    else
        [ ! -e "$ZF" ] || fail 'Unexpected ZenFM path'
        command -v curl >/dev/null 2>&1 || fail 'ZenFM download requires curl'
        mkdir "$T/zenfm"
        run_busy "$T/zenfm.zip" curl -fLSs --connect-timeout 20 --max-time 300 'https://github.com/xZenLabs/zen-fm/releases/download/v1.2.2/ZenFM-koreader-ereader-1.2.2.zip' -o "$T/zenfm.zip" || fail 'ZenFM download; check Wi-Fi'
        printf '%s  %s\n' '9e3add7810da6dacda1dc4b448872073060d7297a5e6a1a00332f72e67305bdd' "$T/zenfm.zip" | sha256sum -c - || fail 'ZenFM SHA256 mismatch'
        unzip -q "$T/zenfm.zip" -d "$T/zenfm" || fail 'ZenFM extraction'
        F="$T/zenfm/zenfm.koplugin"
        for file in main.lua _meta.lua zenfm_daemon.lua zenfm_settings.lua backend/zenfm-hf backend/zenfm-sf supervisor.sh LICENSE; do [ -f "$F/$file" ] || fail "ZenFM missing $file"; done
        grep -Eq 'version[[:space:]]*=[[:space:]]*"1\.2\.2"' "$F/_meta.lua" || fail 'ZenFM version mismatch'
        lua_check "$F/main.lua" && lua_check "$F/_meta.lua" || fail 'ZenFM Lua syntax'
        chmod +x "$F/backend/zenfm-hf" "$F/backend/zenfm-sf" "$F/supervisor.sh" "$F/log-prefix.sh" || fail 'ZenFM executable permissions'
        mv "$F" "$ZF" || fail 'ZenFM install'
        echo 'PASS: ZenFM 1.2.2 official archive verified and installed'
        # Only seed a new state file; never overwrite credentials or existing settings.
        S="$KR/settings/ZenFM"
        if [ ! -e "$S" ] && [ ! -L "$S" ]; then
            mkdir -p "$S" || fail 'ZenFM settings directory'
            (umask 077; set -C; cat > "$S/settings.lua" <<'EOF'
return { settings_version=4, port=54321, insecure_http=false, advanced_root=false,
 custom_root="/mnt/us/documents", auto_stop_minutes=5, auto_stop_last_minutes=5,
 show_qr_code=true, beta_updates=false }
EOF
            ) || fail 'ZenFM initial settings'
        else
            echo 'SKIP: existing ZenFM state preserved.'
        fi
    fi
}
pin_zenfm(){
    # Only edit the verified 4.3.2 settings schema. On unknown layout, leave preferences untouched.
    CFG="$KR/settings/ZenOS/config.lua"
    if [ "$ZVER" != 4.3.2 ]; then echo 'SKIP: unsupported ZenOS version for navbar; add manually'; return 0; fi
    if [ ! -f "$CFG" ]; then
        if [ "${DCPRO_FRESH_ZEN:-0}" = 1 ]; then echo 'PASS: ZenFM in fresh defaults'; return 0; fi
        echo 'SKIP: ZenOS config not initialized; add tab manually after first launch'; return 0
    fi
    if [ -L "$CFG" ]; then echo 'SKIP: config symlink; add tab manually'; return 0; fi
    cat > "$T/navbar.lua" <<'DCPRO_NAV_LUA'
-- Offline migration of ZenOS 4.3.2 persisted settings. No modules or global APIs in config chunk.
local src,dst=assert(arg[1]),assert(arg[2])
local f=assert(io.open(src,'rb')); local data=f:read('*a'); f:close()
assert(#data<4194304 and data:byte(1)~=27,'unexpected config')
local loader=loadstring or load
local chunk,err
if setfenv then chunk,err=loader(data,'@config'); assert(chunk,err); setfenv(chunk,{})
else chunk,err=load(data,'@config','t',{}); assert(chunk,err) end
local ticks=0
debug.sethook(function() ticks=ticks+1; if ticks>1000 then error('config instruction limit') end end,'',1000)
local ok,cfg=pcall(chunk); debug.sethook(); assert(ok and type(cfg)=='table','invalid config')
local n=cfg.navbar; assert(type(n)=='table' and type(n.tab_order)=='table' and type(n.show_tabs)=='table','unsupported navbar schema')
assert(n.layout_version==2,'legacy navbar: open ZenOS once first')
if cfg.features and cfg.features.navbar==false then print('SKIP: navbar disabled'); return end
n.custom_tabs=n.custom_tabs or {}; assert(type(n.custom_tabs)=='table')
local ids,order={},{}; local max=tonumber(n.next_custom_id) or 0
assert(max>=0 and max<1000000 and max%1==0)
local zen
for _,v in ipairs(n.custom_tabs) do
  assert(type(v)=='table' and type(v.id)=='string' and not ids[v.id],'invalid custom tab')
  ids[v.id]=true; max=math.max(max,tonumber(v.id:match('^ct_(%d+)$')) or 0)
  if v.type=='plugin' and type(v.plugin)=='table' and v.plugin.key=='zenfm' then zen=zen or v end
end
local enabled=0
for _,id in ipairs(n.tab_order) do
  assert(type(id)=='string' and not order[id],'invalid tab order'); order[id]=true
  if n.show_tabs[id]==true then enabled=enabled+1 end
end
local changed=false
if not (zen and order[zen.id] and n.show_tabs[zen.id]==true) and enabled<7 then
if not zen then
  repeat max=max+1 until not ids['ct_'..max] and not order['ct_'..max] and n.show_tabs['ct_'..max]==nil
  zen={id='ct_'..max,type='plugin',label='ZenFM',plugin_title='ZenFM',icon='zenfm',plugin={key='zenfm',method='__menu_submenu'}}
  n.custom_tabs[#n.custom_tabs+1]=zen; n.next_custom_id=max
end
if not order[zen.id] then n.tab_order[#n.tab_order+1]=zen.id end
n.show_tabs[zen.id]=true; changed=true; enabled=enabled+1
end
if n.show_tabs.kindle~=true and enabled<7 then
  if not order.kindle then n.tab_order[#n.tab_order+1]='kindle' end
  n.show_tabs.kindle=true; changed=true
elseif n.show_tabs.kindle==true and not order.kindle and enabled<7 then n.tab_order[#n.tab_order+1]='kindle'; changed=true end
if not changed then print('SKIP: tabs already configured or seven visible tabs'); return end
-- Serialize data only, not functions or metatables; keep every unrelated setting.
local seen={}
local function dump(v,depth)
  assert(depth<100,'config too deep')
  local t=type(v)
  if t=='string' then return string.format('%q',v) end
  if t=='boolean' then return tostring(v) end
  if t=='number' then assert(v==v and math.abs(v)<math.huge); return string.format('%.17g',v) end
  assert(t=='table' and not seen[v] and not getmetatable(v),'unsupported config value')
  seen[v]=true; local keys={}
  for k in pairs(v) do assert(type(k)=='string' or type(k)=='number' or type(k)=='boolean'); keys[#keys+1]=k end
  table.sort(keys,function(a,b) if type(a)==type(b) and type(a)~='boolean' then return a<b end; return type(a)..tostring(a)<type(b)..tostring(b) end)
  local parts={'{\n'}
  for _,k in ipairs(keys) do parts[#parts+1]=string.rep(' ',depth+1)..'['..dump(k,depth+1)..']='..dump(v[k],depth+1)..',\n' end
  parts[#parts+1]=string.rep(' ',depth)..'}'; seen[v]=nil; return table.concat(parts)
end
local serialized='-- ZenOS settings: DCPRO ZenFM navbar migration\nreturn '..dump(cfg,0)..'\n'
local out=assert(io.open(dst,'wb')); assert(out:write(serialized)); assert(out:close()); print('PASS: ZenFM navbar appended')
DCPRO_NAV_LUA
    if (cd "$KR"; LD_LIBRARY_PATH="$KR/libs:$KR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$KR/luajit" "$T/navbar.lua" "$CFG" "$T/navbar.new"); then
        if [ -f "$T/navbar.new" ]; then
            lua_check "$T/navbar.new" || fail 'ZenOS navbar syntax check'
            backup="$ROOT/.dcpro_intentshield/zenos-navbar-$(date +%Y%m%d-%H%M%S)-$$.lua.bak"
            mkdir -p "$ROOT/.dcpro_intentshield"
            (umask 077; cp "$CFG" "$backup") && cmp -s "$CFG" "$backup" || fail 'ZenOS settings backup'
            mv "$T/navbar.new" "$CFG" || fail 'ZenOS navbar commit'
            echo "PASS: navbar backup $backup"
        fi
    else
        echo 'WARN: navbar migration refused; existing settings untouched; add ZenFM manually'
    fi
}

for f in /proc/[0-9]*/cmdline; do
    [ -r "$f" ] || continue
    v=$(tr '\000' ' ' < "$f" 2>/dev/null || :)
    case "$v" in *luajit*reader.lua*) fail "Exit KOReader first";; esac
done
stage 8 'Installing DCPRO IntentShield'
if [ -d "$P/dcghostguardpro.koplugin" ]; then
    echo 'WARN: legacy GhostGuard present; disable it before enabling IntentShield Global Shield.'
fi
# Payload is appended by build_oneclick.py. No network download of IntentShield itself.
sed '1,/^__DCPRO_PAYLOAD_BELOW__$/d' "$0" | base64 -d > "$T/payload.zip"
unzip -q "$T/payload.zip" -d "$T/payload"
B="$T/payload/COPY_TO_KINDLE_ROOT"
TOOLS="$ROOT/.dcpro_intentshield/tools"
SRC_TOOLS="$B/.dcpro_intentshield/tools"
[ -f "$SRC_TOOLS/GhostGuard_IntentGate_INSTALL.tool" ] || fail "Invalid embedded payload"
# Store technical scripts outside the visible library, with a non-SH suffix.
mkdir -p "$ROOT/GhostGuardIntentTrial" "$TOOLS"
cp -R "$B/GhostGuardIntentTrial/." "$ROOT/GhostGuardIntentTrial/"
for f in "$SRC_TOOLS/"*.tool; do cp "$f" "$TOOLS/"; cmp "$f" "$TOOLS/$(basename "$f")"; done
run_busy '' /bin/sh "$TOOLS/GhostGuard_IntentGate_INSTALL.tool" || fail "IntentShield install"
# Archive only the eight known historical launcher filenames, after install succeeds.
ARCHIVE="$ROOT/.dcpro_intentshield/legacy-documents-$(date +%Y%m%d-%H%M%S)-$$"
for name in GhostGuard_IntentGate_INSTALL GhostGuard_IntentGate_REMOVE GhostGuard_IntentGate_ROLLBACK IntentShield_BOOT_PROBE IntentShield_DISABLE_AUTOBOOT IntentShield_ENABLE_AUTOBOOT IntentShield_REPLACE_LEGACY IntentShield_RESTORE_LEGACY; do
    old="$ROOT/documents/$name.sh"
    if [ -f "$old" ]; then
        mkdir -p "$ARCHIVE"
        mv "$old" "$ARCHIVE/$name.sh.bak" || fail "Archive old launcher: $name"
        echo "Archived old launcher: $name"
    fi
done
stage 9 'Verifying installed files'
(cd "$P/dcprointentgate.koplugin" && sha256sum -c "$ROOT/GhostGuardIntentTrial/SHA256SUMS") || fail "Installed plugin checksum mismatch"
echo 'PASS: installed plugin files verified'
line 7 'Preparing Smart Update'
# No unknown launcher modifications; preserve a backup. The update hook runs only before reader.lua.
cp "$SRC_TOOLS/IntentShield_UPDATE_RC.pub" "$TOOLS/IntentShield_UPDATE_RC.pub" || fail 'Update public key copy'
if grep -Fq 'DCPRO_SMART_UPDATE_HOOK_V1' "$KR/koreader.sh"; then
    echo 'Smart Update hook already present; retained'
elif [ "$(grep -Fxc '    ./reader.lua "$@" >>crash.log 2>&1' "$KR/koreader.sh" || :)" = 1 ]; then
    cp "$KR/koreader.sh" "$ROOT/.dcpro_intentshield/koreader.sh.pre-smart-update-$(date +%Y%m%d-%H%M%S)-$$" || fail 'Launcher backup'
    awk '
      $0 == "    ./reader.lua \"$@\" >>crash.log 2>&1" {
        print "    # DCPRO_SMART_UPDATE_HOOK_V1"
        print "    if [ -x /mnt/us/.dcpro_intentshield/tools/IntentShield_UPDATE.tool ]; then"
        print "        /bin/sh /mnt/us/.dcpro_intentshield/tools/IntentShield_UPDATE.tool apply \"$(pwd -P)\" || :"
        print "    fi"
      } {print}
    ' "$KR/koreader.sh" > "$T/koreader.new"
    grep -Fq 'DCPRO_SMART_UPDATE_HOOK_V1' "$T/koreader.new" && sh -n "$T/koreader.new" || fail 'Launcher hook verification'
    chmod +x "$T/koreader.new"; mv "$T/koreader.new" "$KR/koreader.sh" || fail 'Launcher hook install'
else
    echo 'WARN: unknown launcher; Smart Update unavailable until compatible OneClick install'
fi
chmod +x "$TOOLS/IntentShield_UPDATE.tool" || fail 'Update tool permissions'
line 7 'Installing / checking ZenFM' 
install_zenfm
install_kindle_library(){
    KVL="$P/kindle.koplugin"
    [ ! -L "$KVL" ] || fail 'Unexpected Kindle Library symlink'
    if [ -d "$KVL" ]; then
        [ -f "$KVL/main.lua" ] && [ -f "$KVL/_meta.lua" ] || fail 'Existing Kindle Library incomplete; not overwritten'
        echo 'SKIP: existing Kindle Library preserved'; return 0
    fi
    [ ! -e "$KVL" ] || fail 'Unexpected Kindle Library path'
    command -v curl >/dev/null 2>&1 || fail 'Kindle Library requires curl'
    mkdir "$T/kindle-library"
    run_busy "$T/kindle-library.zip" curl -fLSs --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time 300 'https://github.com/kaikozlov/kindle.koplugin/releases/download/v0.0.11/kindle-koplugin-armv7.zip' -o "$T/kindle-library.zip" || fail 'Kindle Library download'
    printf '%s  %s\n' 'fbbda29e0d46a54ab9d3d8ddf9b606f02341ef789f45bd3463bcda05d853b330' "$T/kindle-library.zip" | sha256sum -c - || fail 'Kindle Library SHA256 mismatch'
    unzip -q "$T/kindle-library.zip" -d "$T/kindle-library" || fail 'Kindle Library extraction'
    K="$T/kindle-library/kindle.koplugin"
    for file in main.lua _meta.lua; do [ -f "$K/$file" ] || fail "Kindle Library missing $file"; done
    grep -Eq 'version[[:space:]]*=[[:space:]]*"v0\.0\.11"' "$K/_meta.lua" || fail 'Kindle Library version mismatch'
    lua_check "$K/main.lua" && lua_check "$K/_meta.lua" || fail 'Kindle Library Lua syntax'
    mv "$K" "$KVL" || fail 'Kindle Library install'
    echo 'PASS: Kindle Virtual Library v0.0.11 official archive verified and installed'
}
line 7 'Installing Kindle Virtual Library'
install_kindle_library
line 7 'Pinning ZenFM / Kindle Library'
pin_zenfm
BOOT_STATUS='Auto Boot: off'
# Do not alter the Global Shield rescue marker. Disable only system Auto Boot.
if [ -L "$ROOT/DISABLE_INTENTSHIELD_BOOT" ] || [ -L "$ROOT/ENABLE_INTENTSHIELD_BOOT" ]; then fail 'Unexpected boot marker type'; fi
if [ -e "$ROOT/DISABLE_INTENTSHIELD_BOOT" ] && [ ! -f "$ROOT/DISABLE_INTENTSHIELD_BOOT" ]; then fail 'Unexpected boot marker type'; fi
if [ -e "$ROOT/ENABLE_INTENTSHIELD_BOOT" ] && [ ! -f "$ROOT/ENABLE_INTENTSHIELD_BOOT" ]; then fail 'Unexpected boot marker type'; fi
touch "$ROOT/DISABLE_INTENTSHIELD_BOOT" || fail 'Disable Auto Boot'
rm -f "$ROOT/ENABLE_INTENTSHIELD_BOOT" || fail 'Disable Auto Boot marker'
# Delete only our temporary installer staging directory before the final flush.
# Existing plugin backups and recovery markers remain untouched.
[ "$OWN_TMP" -eq 1 ] && [ -d "$T" ] || fail "Temporary installer path missing"
rm -rf "$T"
OWN_TMP=0
line 7 'Saving changes to storage'
echo "START final sync: $(date)"
run_busy '' sync || fail "Saving changes"
echo "END final sync: $(date)"
# Finalization is parsed as one function before it unlinks the running script.
# Do not source this installer. Only delete the exact running SH in documents.
remove_running_installer(){
    original=$1
    dir=$(CDPATH='' cd -P "$(dirname "$original")" && pwd -P) || return 1
    docs=$(CDPATH='' cd -P "$ROOT/documents" && pwd -P) || return 1
    name=$(basename "$original")
    [ "$dir" = "$docs" ] || return 1
    case "$name" in *.sh) ;; *) return 1;; esac
    path="$dir/$name"
    [ -f "$path" ] && [ ! -L "$path" ] || return 1
    grep -Fq '# DCPRO IntentShield 1.2.2 Stable - network OneClick.' "$path" || return 1
    grep -Fxq '__DCPRO_PAYLOAD_BELOW__' "$path" || return 1
    rm -f "$path" && [ ! -e "$path" ] || return 1
    printf 'Removed completed installer: %s\n' "$path"
}
launch_koreader(){
    # Independent session where available; no restart, framework-stop or respawn.
    # Wait briefly for the SH Integration UI to finish before starting KOReader.
    launch_log="$ROOT/GhostGuard_Reports/IntentGate/launch.log"
    launcher='sleep 4
        kr=$1
        printf "START KOReader: %s\n" "$(date)"
        cd "$kr" || exit 1
        for f in /proc/[0-9]*/comm; do
            [ -r "$f" ] || continue
            IFS= read -r comm < "$f" || continue
            case "$comm" in luajit*)
                cmd=$(tr "\000" " " < "${f%/comm}/cmdline" 2>/dev/null || :)
                case "$cmd" in *reader.lua*) echo "SKIP: KOReader already running"; exit 0;; esac;;
            esac
        done
        unset KOREADER_DIR
        rc=0
        /bin/sh "$kr/koreader.sh" || rc=$?
        printf "END KOReader launcher: rc=%s (%s)\n" "$rc" "$(date)"
        exit "$rc"'
    if command -v setsid >/dev/null 2>&1; then
        setsid /bin/sh -c "$launcher" dcpro-launch "$KR" </dev/null >>"$launch_log" 2>&1 &
    elif command -v nohup >/dev/null 2>&1; then
        nohup /bin/sh -c "$launcher" dcpro-launch "$KR" </dev/null >>"$launch_log" 2>&1 &
    else
        (trap '' HUP; exec /bin/sh -c "$launcher" dcpro-launch "$KR") </dev/null >>"$launch_log" 2>&1 &
    fi
    printf 'KOReader launch scheduled: PID %s; see launch.log\n' "$!"
}
# Opt in to the existing licensed Global Shield startup path, not system Auto Boot.
# The plugin checks the RSA v4 license, device, orientation and API compatibility
# at actual startup. A USB rescue marker or legacy installation takes precedence.
configure_auto_shield(){
    AUTO_STATUS='Auto Shield: check / sync online'
    marker="$ROOT/ENABLE_INTENTSHIELD_GLOBAL"
    if [ -e "$ROOT/DISABLE_INTENTGATE" ]; then
        echo 'AUTO SHIELD: skipped; USB recovery marker present; left all markers unchanged.'
        AUTO_STATUS='Auto Shield: USB recovery'
        return 0
    fi
    if [ -d "$KR/plugins/dcghostguardpro.koplugin" ] || [ -e "$ROOT/ENABLE_GHOSTGUARD_ZEN_BOOT" ]; then
        echo 'AUTO SHIELD: skipped new opt-in; legacy GhostGuard present; existing markers unchanged.'
        AUTO_STATUS='Auto Shield: legacy detected'
        return 0
    fi
    if [ -L "$marker" ] || { [ -e "$marker" ] && [ ! -f "$marker" ]; }; then
        echo 'AUTO SHIELD: refused unexpected marker type.'
        AUTO_STATUS='Auto Shield: marker error'
        return 0
    fi
    if [ ! -f "$marker" ]; then
        if ! (umask 077; set -C; : > "$marker"); then
            echo 'AUTO SHIELD: marker creation failed; use IntentShield menu.'
            AUTO_STATUS='Auto Shield: enable manually'
            return 0
        fi
    fi
    echo 'AUTO SHIELD: enabled request; runtime license/device validation required; Auto Boot unchanged.'
    return 0
}
finish_install(){
    # This stage is reached only after plugin checksum verification and successful sync.
    DONE=1
    echo 'SUCCESS: installation verified; Auto Boot disabled.'
    line 5 '[#########] 9 / 9 COMPLETE'
    line 7 'INSTALL SUCCESSFUL'
    if [ ! -r "$KR/koreader.sh" ] || [ ! -f "$KR/plugins/zenos.koplugin/main.lua" ]; then
        echo 'WARN: launch preflight failed; installer kept.'
        line 9 'Open KOReader manually.'
        line 11 'Installer kept; see log.'
        [ "$SCREEN_MODE" = none ] || sleep 5
        return 0
    fi
    configure_auto_shield
    if remove_running_installer "$0"; then
        line 9 'Installer removed.'
    else
        echo 'WARN: installer not removed (not a regular SH in documents, or deletion failed).'
        line 9 'Remove installer manually.'
    fi
    line 11 'Open KOReader manually.'
    line 13 "$AUTO_STATUS"
    line 15 "$BOOT_STATUS"
    echo "SKIP: automatic KOReader launch disabled in 1.2.2 Stable."
    return 0
}
finish_install
exit 0

__DCPRO_PAYLOAD_BELOW__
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
T9gYuN0Du+WyjK2R/UTHNKyZVUUeZSwQw2m53oiqaAyRr4QECDiOLCqu6f0kMta76nQ910951rF7
+xrrmnNAKwIulPpViLfmyIaXSZA3gjtSnysookQwQA0qN2QKu5zrF6BrPIGfRkK6u6vL/nXKlWle
CJUbqDDVGU+Z4DdxAzoNDxx9FmMfinKQnnCQOjtVKZTMR1/7NQI3TZyVAMpDNC6YG7q3zW/NtMm8
5m3zU3N56TUaFIs8w48Hlrmqq0uLakEbmJASvOazai+gpVBdIxzjnOuvyHJZ+Q5nwOurDhzWQ47z
kWYJx+rh5ZCD5o6X6bkHVXAoRARflgFYBVyWzW3d98t0WsT8kDH5A1BLAwQUAAAACAD7FX5dEdrZ
1ncAAACUAAAASgAAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29s
cy9JbnRlbnRTaGllbGRfQk9PVF9QUk9CRS50b29sLc1LDsIwDATQfU5h1DX1MSo2LBAXcBujREqc
YjuquD3hs56ZN9MJ1yxoKUxwbaCtOTxyYXuZc4VDs7PNcGOKsHVVlk+u9SBlIIlQqMuWWGFXVn72
bN9F+LOAVRy74ZKa+dJJ40V8KHfNVHAdf+cfMY/yrm3l8AZQSwMEFAAAAAgA+xV+XaW3n29tAQAA
owIAAFAAAABDT1BZX1RPX0tJTkRMRV9ST09ULy5kY3Byb19pbnRlbnRzaGllbGQvdG9vbHMvSW50
ZW50U2hpZWxkX0RJU0FCTEVfQVVUT0JPT1QudG9vbI1S32vCMBB+z19xy4ZuDzXbHicKiqWriIJ2
MBhDYnOuwTYpSeom+McvVfwBk21HXvLdl+++u8v1FVtIxWxGLDoIsCLTySTpsEI5VllSrIQ0EJRA
b2qcRZm2Lqq4EfMplto4y2LlULmIO6QEvzCFbvc/ZLbQ2gVSWcfzvJXrDwqP3cYDcbpKs0O5QTzr
9UfhPB4n4TiZPcfhaDDv+wy9zIh6SUiJKSBYHgjh+A+FS4RoNOn3RpQMOwxdyqrSuzSOibQ02nuu
e7CZxFwEdRetVKslkUt485q3UkBQ3VHowD28Q6Ph0Z2bId1f06KEwO6BH4Pazycxkue/VqM7JV0U
XPlya/DrMj4HXSZwzVSV521wGSoCPryzQ958nuF1OMNLaB7T+kxhtw/YbuGpCeFrnBzfHOY7pO2T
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
fvMBAABxAgAASAAAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29s
cy9JbnRlbnRTaGllbGRfVVBEQVRFX1JDLnB1YmWSuXKjQAAFc77COeVCAkmIYIMBBhhOiRsyDoMw
x3Aj+Pq1N92OXvVL+/PzBx7KyPx4eLyOhA8NRr/ukzAQ4vE3MPmyHl51JXPbiQdPKAFgCSC6g9+/
KrWfDUFjrB4esY10x10U1/NGpiASSx3TAQ8ydVVi0BR1Retq9eQVrPVSH7tQMSPfqZPscc9nEe2Y
fH2XQWqisBInuFOEcONirEwB08q67T6cTko2yPKbsyV3iabSot6FdKP9zVEtuV8W3xkBXm4c295n
5muTiDykt+RcFzE6ik577TbcVOyfSr8Sa9WFUn/ss3Z95V5WV+PlER/4Le63pEErmQm1tRABzGNx
CVuTPYm0AJAZ9epqHYdR24JRvu3HexSyG9viiOuCfiTPW3OWvut5ZlREhuFIcIfMbp3Wt2/9Yl7z
ZCRnFTL52nW3yaP8QnryBmzDcolMPXppZ11eOWWvrNT7YtV3vBH7GriOdb8ZJD3lQBMn0qYPfS4K
Hj0xPS7CeYDKMvAoldyGM665vQRsk04rh4y8bTqCO2XDBZp+cHCXNGfjq6umelEUg3ae96n5cuse
F2ltnFKbHsONRp3EUlEanE9XXRKlmPBWlOE5upT5XjZM9ZK0IxatucnEXVsbz3qQ90mSqehCaQwo
DR4A+If4lxA0xf+q+gtQSwMEFAAAAAgA+xV+XaZwVQuEAAAAsAAAADkAAABDT1BZX1RPX0tJTkRM
RV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9CT09UX1NIQTI1NlNVTVMVzdsNgzAMAMD/TsEC
ID9jMk5wbIGEoCp0/9IF7oS0dqCaVoqReTdl6FKtNMTOEe5Ksih4i1oRwQRBgiqmFNNlGJbzvMe9
fQ9fp2t9EbRZ4VEJI7oJM2amZZhzLTM50gxp2llDoEhYjXzYAsxFuQ1D9/fnHLfjjuO+1i32Pv6P
yc8jXz9QSwMEFAAAAAgA+xV+XTk+WBJRBAAAfwcAADQAAABDT1BZX1RPX0tJTkRMRV9ST09UL0do
b3N0R3VhcmRJbnRlbnRUcmlhbC9TSEEyNTZTVU1TZZXrbmJJDIT/5ynOC0ymL267/TTI7XYzaAlE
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
7JiTJpXD+QCq8h+EHshyBL8drA/UbH1SN+9lSXlil6EEnQxF8igJ2NM6rPZ5HWN5NuL34pSDppmR
GTSZPTbGYf9/AKXKljU46xKP5xYKlAkLVbwWJ4X1eVUVIpT/AFBLAwQUAAAACAD7FX5dF3siHvgA
AACvAQAARgAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJv
LWludGVudHNoaWVsZC1ib290LmNvbmaVkMFuwjAQRO/5immKEKgKhiNFPbUV6omq9FTEwcSb2qpj
R/aGpBIfX5P0B/DFsx77zcj3eO0bCqYmx9I+4px09QtZcistIsvAbQM6JxveIc3fxKhMqDsZaJEp
imUwDZtk5i/P7x87vDlOt/fakFXpDRVRe8YXud0eVrau1BTybEBfkYMghSrImjoffrKRmCEt87Qc
9k4bSzggn5gchWWslzhiOk1HdygqiNqxaKPYah9528qgxhafwUgrTt5zMUYvosZxA+UH7Bgxmc3M
w2o+3yBaogarwVOp+iAOtwfgcgH1hjG2p55KiJNxIpk3ka5jRk7h/0/+AFBLAwQUAAAACAD7FX5d
85JhzIUAAACyAAAATAAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFs
L2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9fbWV0YS5sdWE1jMEKwjAQRO/9iqVnKdi7JwviSbFf
sElWsxA3Id0URPx3YyVzmMPMvMmkJQu8O6gSfBIcoHc25ciiJPpApX63tfcSQltMx+vtAudtMnum
4GA/jMMIs6IJjXC02MxJOcoPOoVoMADaLVj+GIoDFkeJqolCJnSUW2teMEXrI6svK9fbT/cFUEsD
BBQAAAAIAPsVfl2NMTcJOQQAAHQNAABVAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJk
SW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2RldmljZV9wcm9maWxlLmx1YZ1W
bW/bNhD+7l/BL0MlTDbk2pmLpByQrsNaDO6GLUM/BEHASCebq0IaJOUsMJzfvqNESaQtJ9kcQBHf
nnvu7rmjxmPyEbY8A8LKUj6UXBvCRE4yKTSoLTN8C+RPIR/GRo6vHjcw/kBYzjYG1IR8kQS2OWwJ
F39DZrgUk1EpM1aSJd3tR8vJvcyh1HT3Kxd5CR+Y5tmM7n5I0+Rdmu4Tb3pOd9N08TaZzufvgoWz
gYXf2QbU1zU3EBzbj4pK1DTIcrJlJc+jvPYtHhH8Ncxy2tK6bhab0c2FW9fUTetMAYj6pAJTKUHy
OjK6eZ6vwPwhDbPmlogQxZSm/dJXnpu1ncuvpzf99Cfgq7Vp5t/ejEDkPmcBD78wA5F9JA2NpGDa
hPyZxsyYaNiNuPVjRS2KhYwshcTa88B4QfxzT/SNn6M3RCoipGn3cLGpzNDcRKM0bjdKGpnJkpg1
iDZaK2K9s7bG41pBpNKgiVEs+8bFinz+iJHURJfSNCH9cPXl9uq3v376dJ7ahYILdENBCUzDpAW6
UkzoEj0jUpSPRN5ZlUKtV8Myoy+IgC0oVGSBT0a0YcqQQsl73CJVjqAG9MQL6CXdZVIBXSU8R6nu
EwH/GMuKpolG65mBnApeJo4KLVipMT1cZ0zlbiSkumelG9go09XE/kvu0Mg3cNv2tdku4ZfnCjQY
G5uoyYr9oc1iYhk1qxFmtJ5q2LlBz9FN+EzdVMDXzQWsa5NtkjxWBUAemcQ8bpIMxZFgKfX0UDgN
g9rjJuNNIGVlaE9+CMSRaGPSbW5nLlrtIFRHzBlFoLbALB6ls8Z2gGhUBR3Ibn+IUe8tmWtx5n0/
/m9Q3TlqjuDd+aAUjpnU3sw8b84W9QCjROl4Wp/u9jvpX6K0H1DUmgkgG3yU58Tl0+4n7P6OrypZ
6bYYEqIfuMnWpMDKLSqkAlgJ7L7Vv++OL8ULP8OHgehOvuTRfOFFtdXdCwmqQaZ+kmfpcSxwYx2n
1DPQit0aINgVod3UoPl7TtAKuHhd/7TLAWitqD4GkUvrzHZN9z733hfxa2icUMqJiLxPrQF8+W76
FATnNdH3fcJWc40wN9R2k2NrQRtwjejH2fR/GOyKqbMYgB42u2D0/fQICotkie0EiTDsIVgl3mWD
N0I9tVk/4g2H7coVCVkpWW0I1339TF72dvpaEYUd3TXFWTJfJIHfbc2Fu84WYe891GAH3nX/APTi
OcvtkR7dVc1LIo4H5RdgPnW6Ic9fCIE3vn2/0aenDfoVfTJpXo8UA73ueXXa1nmb2JxbAW0YVzpq
gxyTXJ4KMR44mdPxNB609cw1muLfa27QQe0N+otmXtbVEIXBbvhKVmFLbQHc7OXh57CRVbb+eQvC
uO/4Tjyxfy7yFBO1kukEO4tjO4iOZY0XVC/r0326d9jC+B/N9PCjubsDDq6wuPbM0V2O/gVQSwME
FAAAAAgA+xV+XUnHXHN6BAAAiggAAFQAAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJ
bnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vZ2VzdHVyZV9ndWlkZS5sdWGFVc9v
2zYUvueveFAvcurIdVoMmzMVSJqgNRakw+KuA7LAoCVa4iKRrkQ5KQIDA3LYqcCC7lLssATBMGRF
0GHdZfZhBwX9P7S/ZI+kZCtbi/kgi3y/vu/j49PKCnye0JRySSQTHASPnneA0zFNgPFvqCcB37lM
QSTghYQHFEaJkGhQ7imGUWcpEh6J4EnXTeizjCXUtjLWylhMOAloYjVKh006Zh5dOPl6PTdvZFIK
vslIJIIbmQ6ZH1DZGmi7r+3zoG6MJZ5qh/fFMGU27/OQRAjp+nSQBQ5uMz4Udrtp7VoNJxVZ4tFO
mg3s1UYnJtILbct2lluNefDDjPnUPZ6UyxGmT93jJTi2tovplQSZoEZWE6wvs2J2KoEHuMbd/JzB
9WkxO4HUbOgnK6Z/jdZgbHxHYTG9qNyeZeQ5RMUU42y188Irs+h449pwrElT1V4nMM7PIKY8q9X2
8zMGspi9hji/HIH/7rdi9iODKP+Vg80Doczt1j2Tt1HWjYvZT7BOmurlZw8R4LMJAyEOYpIc6DJB
yLAX8ilwhJ+BJAOMzS9goBRwoKquMWsMAStmb0hJulZG4a0o9BJisF6fovcJr/HAWpcCkmL2kgFH
4ghLamGUvwPbio/mgJ1bzK6IWZQGo1QHgf9ZFn/hOfCIMAi1Hrh5pMrwoKPF8NSCGawOPCimv2Cb
5+deCOPrE644XnCtQh2s4e8h14rOgxALcSPif9pBhd8got1aPJ8iWV3R0+H/0tIopwC+4uATHhpg
DnwW5n9gWgyansfo9u6cwwEe0m7IaOSX51LpXEzfSE1DwLiYfafB5WcCulziRS9D7sMm0sOcC0fc
+wrLaeBXfFE0/50DXgKZJRRkKPJzbIEdxYQHiPQlV+Bf65ZleB5rsJ5JAV/QNIspBr/FGMVKYzT9
rlSfXWaA+6/gye5GBza7u+sb21v97k5va6f3cL23pSW8ub37qLu1vdnfePy4p7lOloYZN2NKX1on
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
C4cvpzDppGZpyno1juLe1CSztCNvkdk8fUbkLHHSrbeDNElk0H9hlilo+d4C6bBvr4KPSuLAHCkt
nZ6n0Go4qliRsKHNSWP9/Xpotstu3fs6Wz6Kc5GvDZ6RfHl0Kv1F3CJ3+k14rQELLfEKSE1R7VWZ
LIb3MBlX3qkp96BHz7/3lzuAMT+NWxczozxNQmi3WCFELYd4uIwJ+d4b3qDHHXVb0PunI6uw1Mr2
sHFUCNEf5l9CyNX/q+ovUEsDBBQAAAAIAPsVfl3tqwE+0wAAAF0BAABTAAAAQ09QWV9UT19LSU5E
TEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2tl
eXMva2V5cmluZy5sdWF1j09LxEAMxe/9FI+enWVZRATxJMseFkXWPxfx0E7T2WA7M2SmhSJ+d1Pd
4kE2p5CX93uJMdgdQ8q7oZIG4yXiUHdsMZJwy7bKHDw+aBL2blUYg0fhscqExM7rbNYS7l+envGw
fd0eUKuUg1ADNeYjYc++6QhBFrRQDIl1ZzoBQzPYJQecEIVaEkXc4HC3DIVyxf4H201oFdezk9/7
bOijdjV3nBWqq4N4fBbQeivd/J+b/zNRs8xmvbky6+vyHbc4J64i9eXFf4DYs/Y/6WT+Kr4BUEsD
BBQAAAAIAPsVfl3OnyeoLQEAACkEAABVAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJk
SW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2xpY2Vuc2VfY29uZmlnLmx1YbWT
3WrDMAyF7/sUIddd3P0yCoO9iXFtkXh1pCLLHWXs3adu3daMNFBGfSXwOUefhcUghbF6m1V6ghNn
Q+TqqapNj2JKNk3wGybbdpSlLY5DPf/UpugBM1gG34Ff2wyeMGS13i6GCp9I75lSWjkthBKwQw8D
y8FDmCKC/bYCulWCoArhAqMShjZm4Z0tnPbcncgmL41h99q0UbqyKhlYGwmgNJ56E8h3tL/ZRvP7
rKt1xJDA9C6iOYTnn6J5yYT1KECOLTodIlyYQPvU0xPoIzPxXwwfUOkDpLjlBkG04zTA8z9GcGGE
kzPwTn+h3RNO/l0ztE296StRG54XeJIw79DbLE7gnMAj23hsy26wSQ+Lu8cTy6QSBC9WYg9URMX3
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
BCihsYHm/KT9Cu15UaG5s6jX37zcOZy43sX+pPYPUEsDBBQAAAAIAPsVfl0K/sfK1wEAAAMEAABT
AAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRn
YXRlLmtvcGx1Z2luL2xpY2Vuc2VfZ2F0ZS5sdWGVUsGO0zAQvfcrLJ+clesC4kKkHEIViYp2V0rE
HkBQuc4kter1RI4DqhD/jtu43e2ull1ycjzvvXnPM9Mpqby0tTRogRitwPZAZC07Dy4l6HSrrTSk
rHLy8z0JSNLr1kJNHLS6925POgy0vZgYVAHoEH1Ww2ZoRQte2wbZW04rmogeB6cg7YcNe5ekd9Kr
LaNMXM0SmkTyKvv9Jx7vpJUtuPjXDFZ5jZYETZZMSPh0c8IQvwUb/PjB2fMd2PoIi/xMo8AOLKOz
zqGaDb2uKaduQ89qFj1pRi1wDh2jVVEu8uX6y3V+my+W+cdlQZNHwj04LU3GmtSBrBm9kgGCjlCa
pEPXgWNJ2h4i028/8unXN9MP30Pb2LRJlcEe7gNFtYzS//Wh0Da6zWpstAF2GIIQNI5zPRaFGWRs
HL17dOGtniHF6shKLfxio8yoEJ/5GW6sPuHyKMoPeD6mHfUupzc5hDvPfCXUFtSONRj252EA3HHJ
N1kXzoad4Cw5iR13JX3AzTLvBjg+3cXUcXexQo00PXC6XMyL66pYzz8V88/roixvypRQITyGtde2
ZfJ+CJEpxw588zhAv7eKPbXOFa9fsH9g3lijbViT1xn/l7+x5dFdvFpN/gJQSwMEFAAAAAgA+xV+
Xb78fy0lDgAAbi8AAFYAAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlh
bC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vbGljZW5zZV9tYW5hZ2VyLmx1YdUaTW/byPXuXzFg
Y0BKaEV23O3GiQMoEmMLliVXH2m9tpegxZFMmCIFkrKjXeyip94LLFD0uO25twIFmmP6R9Jf0vfm
g5zhh+zdRQ9NAJmcefPmvTfve+iHU8cnPW9Kg5ieOoEzpxE5JN9+t6WPNWzbC1z6Aeb0ia0tn6EY
Wr+ddIdWBxdvEfhn+BzOnoXRwkkMkxgxjTzHx6fpKk7CBY3w2YvjFXVtDkI/LL2IGiZHMaNOsopo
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
lbJ5IK5pYoi63PVk8Y0yxBI9yG2u0WQL7hyMMUbz9XEi+5Rejo/XsTEcPA4f6+hSps1ufdTnkpOQ
LmegD9oUGql1/fmAp0Zq2g2eWdm7HB27Hl/YBU5lYgJpLC7vXeqBoCbC6P8qsldadxfME1ppQDP+
IG7l8VIL1LTmvhmFsTf0YK4NCobpJN7io2hFVca6O8WocrQ8wHRxhZkvzlPoZMxc0+7K35vi95J/
aOGxfxQH99CVlC1GDbJ9H28uw3Q7ZRuHFMX5gG0qyxYOoyYUFgB9nM+mF1eri//hlxCU8mbMCI2T
jWehE8Sfu1B9Fa6Z/wVQSwECFAMUAAAACAD7FX5dEzbSxpsFAACFDAAAUAAAAAAAAAAAAAAAgAEA
AAAAQ09QWV9UT19LSU5ETEVfUk9PVC8uZGNwcm9faW50ZW50c2hpZWxkL3Rvb2xzL0dob3N0R3Vh
cmRfSW50ZW50R2F0ZV9JTlNUQUxMLnRvb2xQSwECFAMUAAAACAD7FX5dcikUMSUCAADWAwAATwAA
AAAAAAAAAAAAgAEJBgAAQ09QWV9UT19LSU5ETEVfUk9PVC8uZGNwcm9faW50ZW50c2hpZWxkL3Rv
b2xzL0dob3N0R3VhcmRfSW50ZW50R2F0ZV9SRU1PVkUudG9vbFBLAQIUAxQAAAAIAPsVfl1/rBfj
sgIAAAkFAABRAAAAAAAAAAAAAACAAZsIAABDT1BZX1RPX0tJTkRMRV9ST09ULy5kY3Byb19pbnRl
bnRzaGllbGQvdG9vbHMvR2hvc3RHdWFyZF9JbnRlbnRHYXRlX1JPTExCQUNLLnRvb2xQSwECFAMU
AAAACAD7FX5dEdrZ1ncAAACUAAAASgAAAAAAAAAAAAAAgAG8CwAAQ09QWV9UT19LSU5ETEVfUk9P
VC8uZGNwcm9faW50ZW50c2hpZWxkL3Rvb2xzL0ludGVudFNoaWVsZF9CT09UX1BST0JFLnRvb2xQ
SwECFAMUAAAACAD7FX5dpbefb20BAACjAgAAUAAAAAAAAAAAAAAAgAGbDAAAQ09QWV9UT19LSU5E
TEVfUk9PVC8uZGNwcm9faW50ZW50c2hpZWxkL3Rvb2xzL0ludGVudFNoaWVsZF9ESVNBQkxFX0FV
VE9CT09ULnRvb2xQSwECFAMUAAAACAD7FX5dSxpajTkFAACoCwAATwAAAAAAAAAAAAAAgAF2DgAA
Q09QWV9UT19LSU5ETEVfUk9PVC8uZGNwcm9faW50ZW50c2hpZWxkL3Rvb2xzL0ludGVudFNoaWVs
ZF9FTkFCTEVfQVVUT0JPT1QudG9vbFBLAQIUAxQAAAAIAPsVfl3Pb6dZ6gIAAF8FAABOAAAAAAAA
AAAAAACAARwUAABDT1BZX1RPX0tJTkRMRV9ST09ULy5kY3Byb19pbnRlbnRzaGllbGQvdG9vbHMv
SW50ZW50U2hpZWxkX1JFUExBQ0VfTEVHQUNZLnRvb2xQSwECFAMUAAAACAD7FX5dWwgzrRgCAADe
AwAATgAAAAAAAAAAAAAAgAFyFwAAQ09QWV9UT19LSU5ETEVfUk9PVC8uZGNwcm9faW50ZW50c2hp
ZWxkL3Rvb2xzL0ludGVudFNoaWVsZF9SRVNUT1JFX0xFR0FDWS50b29sUEsBAhQDFAAAAAgA+xV+
XbMzNDvFDAAAfiEAAEYAAAAAAAAAAAAAAIAB9hkAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJv
X2ludGVudHNoaWVsZC90b29scy9JbnRlbnRTaGllbGRfVVBEQVRFLnRvb2xQSwECFAMUAAAACAD7
FX5dCMeQfvMBAABxAgAASAAAAAAAAAAAAAAAgAEfJwAAQ09QWV9UT19LSU5ETEVfUk9PVC8uZGNw
cm9faW50ZW50c2hpZWxkL3Rvb2xzL0ludGVudFNoaWVsZF9VUERBVEVfUkMucHViUEsBAhQDFAAA
AAgA+xV+XaZwVQuEAAAAsAAAADkAAAAAAAAAAAAAAIABeCkAAENPUFlfVE9fS0lORExFX1JPT1Qv
R2hvc3RHdWFyZEludGVudFRyaWFsL0JPT1RfU0hBMjU2U1VNU1BLAQIUAxQAAAAIAPsVfl05PlgS
UQQAAH8HAAA0AAAAAAAAAAAAAACAAVMqAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJ
bnRlbnRUcmlhbC9TSEEyNTZTVU1TUEsBAhQDFAAAAAgA+xV+XeaG3JMSCgAAxhgAADgAAAAAAAAA
AAAAAIAB9i4AAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2Jvb3Qt
bGF1bmNoLnNoUEsBAhQDFAAAAAgA+xV+XRd7Ih74AAAArwEAAEYAAAAAAAAAAAAAAIABXjkAAENP
UFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvLWludGVudHNoaWVs
ZC1ib290LmNvbmZQSwECFAMUAAAACAD7FX5d85JhzIUAAACyAAAATAAAAAAAAAAAAAAAgAG6OgAA
Q09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRl
LmtvcGx1Z2luL19tZXRhLmx1YVBLAQIUAxQAAAAIAPsVfl2NMTcJOQQAAHQNAABVAAAAAAAAAAAA
AACAAak7AABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2lu
dGVudGdhdGUua29wbHVnaW4vZGV2aWNlX3Byb2ZpbGUubHVhUEsBAhQDFAAAAAgA+xV+XUnHXHN6
BAAAiggAAFQAAAAAAAAAAAAAAIABVUAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZElu
dGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9nZXN0dXJlX2d1aWRlLmx1YVBLAQIU
AxQAAAAIAPsVfl3Tf7wrsgQAAPsLAABWAAAAAAAAAAAAAACAAUFFAABDT1BZX1RPX0tJTkRMRV9S
T09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vZ2VzdHVy
ZV9wcm9maWxlLmx1YVBLAQIUAxQAAAAIAPsVfl2YyWZLvB4AAE5oAABUAAAAAAAAAAAAAACAAWdK
AABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdh
dGUua29wbHVnaW4vZ2xvYmFsX3NoaWVsZC5sdWFQSwECFAMUAAAACAD7FX5dy2Dh/fMKAADpDAAA
TgAAAAAAAAAAAAAAgAGVaQAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJp
YWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2d1aWRlLzEucG5nUEsBAhQDFAAAAAgA+xV+Xcgi
KnmECgAAAAwAAE4AAAAAAAAAAAAAAIAB9HQAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFy
ZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9ndWlkZS8yLnBuZ1BLAQIUAxQA
AAAIAPsVfl3lmY907BAAAMoSAABOAAAAAAAAAAAAAACAAeR/AABDT1BZX1RPX0tJTkRMRV9ST09U
L0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vZ3VpZGUvMy5w
bmdQSwECFAMUAAAACAD7FX5de+AoqrQSAAC+FAAATgAAAAAAAAAAAAAAgAE8kQAAQ09QWV9UT19L
SU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2lu
L2d1aWRlLzQucG5nUEsBAhQDFAAAAAgA+xV+Xa+R7k06GAAAzBoAAE4AAAAAAAAAAAAAAIABXKQA
AENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0
ZS5rb3BsdWdpbi9ndWlkZS81LnBuZ1BLAQIUAxQAAAAIAPsVfl3uG4ddcgkAAMQaAABSAAAAAAAA
AAAAAACAAQK9AABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3By
b2ludGVudGdhdGUua29wbHVnaW4vaW50ZW50X2dhdGUubHVhUEsBAhQDFAAAAAgA+xV+XXTutNXz
AQAAcQIAAGMAAAAAAAAAAAAAAIAB5MYAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZElu
dGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9rZXlzL2dob3N0Z3VhcmQtcHJvZC0y
MDI2LTA4LnBlbVBLAQIUAxQAAAAIAPsVfl0NQWlU8wEAAHECAABhAAAAAAAAAAAAAACAAVjJAABD
T1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUu
a29wbHVnaW4va2V5cy9naG9zdGd1YXJkLXJjLTIwMjYtMDgucGVtUEsBAhQDFAAAAAgA+xV+Xe2r
AT7TAAAAXQEAAFMAAAAAAAAAAAAAAIAByssAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFy
ZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9rZXlzL2tleXJpbmcubHVhUEsB
AhQDFAAAAAgA+xV+Xc6fJ6gtAQAAKQQAAFUAAAAAAAAAAAAAAIABDs0AAENPUFlfVE9fS0lORExF
X1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9saWNl
bnNlX2NvbmZpZy5sdWFQSwECFAMUAAAACAD7FX5d8Tp8Ur0GAAAYEwAAVQAAAAAAAAAAAAAAgAGu
zgAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRn
YXRlLmtvcGx1Z2luL2xpY2Vuc2VfY3J5cHRvLmx1YVBLAQIUAxQAAAAIAPsVfl0K/sfK1wEAAAME
AABTAAAAAAAAAAAAAACAAd7VAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRU
cmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vbGljZW5zZV9nYXRlLmx1YVBLAQIUAxQAAAAI
APsVfl2+/H8tJQ4AAG4vAABWAAAAAAAAAAAAAACAASbYAABDT1BZX1RPX0tJTkRMRV9ST09UL0do
b3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vbGljZW5zZV9tYW5h
Z2VyLmx1YVBLAQIUAxQAAAAIAPsVfl3cJC070woAAMYpAABWAAAAAAAAAAAAAACAAb/mAABDT1BZ
X1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29w
bHVnaW4vbGljZW5zZV9zdG9yYWdlLmx1YVBLAQIUAxQAAAAIAPsVfl152Szj6BkAAFBVAABLAAAA
AAAAAAAAAACAAQbyAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9k
Y3Byb2ludGVudGdhdGUua29wbHVnaW4vbWFpbi5sdWFQSwECFAMUAAAACAD7FX5dOShYQhMNAAD0
LQAAVQAAAAAAAAAAAAAAgAFXDAEAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50
VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL29ubGluZV9saWNlbnNlLmx1YVBLAQIUAxQA
AAAIAPsVfl1KpHx/hxYAAEA6AABTAAAAAAAAAAAAAACAAd0ZAQBDT1BZX1RPX0tJTkRMRV9ST09U
L0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vc21hcnRfdXBk
YXRlLmx1YVBLAQIUAxQAAAAIAPsVfl0t/h3lCAAAAAYAAABVAAAAAAAAAAAAAACAAdUwAQBDT1BZ
X1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29w
bHVnaW4vdXBkYXRlLXZlcnNpb24udHh0UEsBAhQDFAAAAAgA+xV+XUXD5Q73CAAA/hIAAA0AAAAA
AAAAAAAAAIABUDEBAFJFQURNRV9WSS50eHRQSwUGAAAAACYAJgBOEgAAcjoBAAAA
