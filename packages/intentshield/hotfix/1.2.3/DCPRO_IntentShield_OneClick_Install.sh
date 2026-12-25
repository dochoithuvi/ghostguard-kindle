#!/bin/sh
# DCPRO IntentShield 1.2.3 Stable - network OneClick.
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
line 2 '1.2.3 Stable - Hotfix 2'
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
FRESH_KO=0
if [ -z "$KR" ]; then
    FRESH_KO=1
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
# Release metadata decides which hash is trusted, so it is read with curl only: curl
# validates certificates, some BusyBox wget builds do not. Never disable TLS checks.
fetch_official(){
    fo_url="$1"; fo_out="$2"; fo_limit="$3"; fo_accept="$4"
    command -v curl >/dev/null 2>&1 || return 1
    rm -f "$fo_out.part"
    if run_busy "$fo_out.part" curl -fLSs --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time "$fo_limit" --retry 2 --retry-delay 2 -A 'DCPRO-IntentShield/1.2.3' -H "Accept: $fo_accept" "$fo_url" -o "$fo_out.part" && [ -s "$fo_out.part" ]; then
        mv "$fo_out.part" "$fo_out"; return $?
    fi
    echo "WARN: curl failed: $fo_url"
    rm -f "$fo_out.part"
    return 1
}
sha_ok(){ printf '%s  %s\n' "$2" "$1" | sha256sum -c -; }
# Archives are accepted only with an already trusted SHA256, so wget is a safe second try.
fetch_archive(){
    fa_url="$1"; fa_out="$2"; fa_limit="$3"; fa_sha="$4"
    if fetch_official "$fa_url" "$fa_out" "$fa_limit" application/octet-stream && sha_ok "$fa_out" "$fa_sha"; then return 0; fi
    rm -f "$fa_out"
    if command -v wget >/dev/null 2>&1; then
        echo "WARN: trying wget: $fa_url"
        if run_busy "$fa_out" wget -T 30 -O "$fa_out" "$fa_url" && sha_ok "$fa_out" "$fa_sha"; then return 0; fi
    fi
    rm -f "$fa_out"
    return 1
}
# Structural JSON reader; reject ambiguous tags, assets, hashes and nonstable releases.
parse_release(){
    awk -v kind="$2" '
      { doc=doc $0 "\n" }
      function err(){ bad=1; exit 1 }
      function token(   a){
        sub(/^[[:space:]]+/,"",doc)
        if(doc==""){tok="";return}
        if(match(doc,/^"([^"\\]|\\.)*"/)){tok=substr(doc,1,RLENGTH);doc=substr(doc,RLENGTH+1);return}
        a=substr(doc,1,1)
        if(index("{}[]:,",a)>0){tok=a;doc=substr(doc,2);return}
        if(match(doc,/^(true|false|null|-?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?)/)){tok=substr(doc,1,RLENGTH);doc=substr(doc,RLENGTH+1);return}
        err()
      }
      function val(path,depth,   key,n,p){
        if(depth>40)err()
        if(tok=="{"){
          token(); if(tok=="}"){token();return}
          while(1){
            if(substr(tok,1,1)!="\"")err(); key=substr(tok,2,length(tok)-2)
            p=path "/" key; if(seen[p]++)err()
            token();if(tok!=":")err();token();val(p,depth+1)
            if(tok=="}"){token();return} if(tok!=",")err();token()
          }
        }else if(tok=="["){
          n=0;token();if(tok=="]"){token();return}
          while(1){val(path "/" ++n,depth+1);if(tok=="]"){if(path=="/assets")assets=n;token();return}if(tok!=",")err();token()}
        }else{
          if(tok=="" || (length(tok)==1 && index("{}[]:,",tok)>0))err()
          v[path]=tok;token()
        }
      }
      function str(x){if(substr(x,1,1)!="\"")return "";return substr(x,2,length(x)-2)}
      END{
        if(bad)exit 1;token();if(tok!="{")err();val("",0);if(tok!="")err()
        tag=str(v["/tag_name"])
        if(v["/draft"]!="false" || v["/prerelease"]!="false")err()
        if(kind=="ko"){if(tag!~/^v[0-9]+\.[0-9]+(\.[0-9]+)?$/)err();print tag;exit}
        if(tag!~/^v[0-9]+\.[0-9]+\.[0-9]+$/)err()
        for(i=1;i<=assets;i++){p="/assets/" i;if(str(v[p "/name"])=="zenos.koplugin.zip"){nmatch++;sha=str(v[p "/digest"]);url=str(v[p "/browser_download_url"])}}
        if(nmatch!=1 || substr(sha,1,7)!="sha256:" || length(sha)!=71)err()
        sha=substr(sha,8);if(sha!~/^[0-9a-f]+$/)err()
        if(url!="https://github.com/xZenLabs/zen-os/releases/download/" tag "/zenos.koplugin.zip")err()
        print tag;print sha;print url
      }
    ' "$1"
}
ko_not_older(){
    awk -v have="$1" -v want="$2" 'BEGIN{
        sub(/^v/,"",have);sub(/^v/,"",want);sub(/-0-g[0-9a-f]+$/,"",have)
        nh=split(have,h,".");nw=split(want,w,".")
        if(nh<2||nw<2||nh>3||nw>3)exit 1
        for(i=1;i<=3;i++)if((i<=nh&&h[i]!~/^[0-9]+$/)||(i<=nw&&w[i]!~/^[0-9]+$/))exit 1
        for(i=1;i<=3;i++){if(h[i]+0>w[i]+0)exit 0;if(h[i]+0<w[i]+0)exit 1}exit 0
    }'
}
zen_version(){
    awk 'BEGIN {n=0} /^[[:space:]]*version[[:space:]]*=[[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+",?[[:space:]]*$/ {v=$0; sub(/^[^"]*"/,"",v); sub(/".*/,"",v); n++} END {if(n!=1) exit 1; print v}' "$1/_meta.lua"
}
KO_VERSION=$(head -n 1 "$KR/git-rev" 2>/dev/null) || fail "KOReader git-rev missing"
version_at_least "$KO_VERSION" 2026 3 || fail "ZenOS requires KOReader 2026.03 or newer"
echo "Actual KOReader version: $KO_VERSION"
# KPM may package a KOReader release later than GitHub. 2026.03+ is what is required
# (checked above), so an older KPM build is reported, never a reason to abort.
if [ "$FRESH_KO" -eq 1 ]; then
    if fetch_official https://api.github.com/repos/koreader/koreader/releases/latest "$T/ko-release.json" 90 application/vnd.github+json && KO_LATEST=$(parse_release "$T/ko-release.json" ko); then
        echo "KOReader latest stable: $KO_LATEST; installed: $KO_VERSION"
        ko_not_older "$KO_VERSION" "$KO_LATEST" || echo 'WARN: KPM KOReader is not the latest stable; supported, update later from KOReader'
    else
        echo 'WARN: KOReader latest stable could not be checked'
    fi
fi
stage 5 'Checking KOReader stability guards'
apply_guards
stage 6 'Checking / downloading ZenOS' 
P="$KR/plugins"
[ ! -d "$P/zen_ui.koplugin" ] || fail "Migrate old Zen UI using official Zen UI update before continuing"
[ ! -d "$P/projecttitle.koplugin" ] || fail "Disable Project: Title before continuing"
[ ! -d "$P/simpleui.koplugin" ] || fail "Disable legacy SimpleUI before continuing"
if [ ! -d "$P/zenos.koplugin" ]; then
    API=https://api.github.com/repos/xZenLabs/zen-os/releases/latest
    if fetch_official "$API" "$T/zen-release.json" 90 application/vnd.github+json && parse_release "$T/zen-release.json" zen > "$T/zen-release.txt"; then
        ZTAG=$(sed -n '1p' "$T/zen-release.txt"); ZSHA=$(sed -n '2p' "$T/zen-release.txt"); URL=$(sed -n '3p' "$T/zen-release.txt")
    else
        ZTAG=v4.4.2
        ZSHA=a1977c2df40ab3e9e783ced36da465dbe25c9f48a2f7438d22a9ced41a615320
        URL=https://github.com/xZenLabs/zen-os/releases/download/v4.4.2/zenos.koplugin.zip
        echo 'WARN: ZenOS latest metadata unavailable or invalid; using pinned stable 4.4.2 (2026-12-25)'
        line 7 'ZenOS pinned version: 4.4.2'
    fi
    version_at_least "$ZTAG" 4 3 || fail 'ZenOS stable release below 4.3'
    echo "Selected ZenOS stable: $ZTAG"
    fetch_archive "$URL" "$T/zen.zip" 900 "$ZSHA" || fail 'ZenOS download / checksum; check Wi-Fi'
    stage 7 'Verifying / installing ZenOS'
    run_busy '' unzip -q "$T/zen.zip" -d "$T/zen" || fail "ZenOS extraction"
    Z="$T/zen/zenos.koplugin"
    [ -f "$Z/main.lua" ] && [ -f "$Z/config/defaults.lua" ] && lua_check "$Z/main.lua" && lua_check "$Z/config/defaults.lua" || fail 'ZenOS core invalid; existing files not replaced'
    ZVER=$(zen_version "$Z") || fail 'ZenOS _meta version missing'
    [ "v$ZVER" = "$ZTAG" ] || fail 'ZenOS version differs from release tag'
    D="$Z/config/defaults.lua"
    # Fresh-install defaults only; existing user preferences are never touched. Font and
    # Navbar are independent, so an upstream change to one does not lose the other.
    commit_defaults(){ lua_check "$D.dcpro" && mv "$D.dcpro" "$D"; }
    customize_zen_font(){
        [ -f "$Z/fonts/readerly/Readerly_R-Regular.ttf" ] || return 1
        for anchor in 'local library_font_default = FontLanguage.supportsBundledFonts()' '    and LibraryFontPath.BUNDLED_DEFAULT or "default"' '        font_face = library_font_default,'; do unique "$D" "$anchor" || return 1; done
        awk '$0=="    and LibraryFontPath.BUNDLED_DEFAULT or \"default\"" {print "    and \"fonts/readerly/Readerly_R-Regular.ttf\" or \"default\""; next} {print}' "$D" > "$D.dcpro" || return 1
        commit_defaults
    }
    customize_zen_navbar(){
        for file in icons/settings_lightning_bolt.svg icons/zenfm.svg modules/menu/app_launcher/plugin_scan.lua; do [ -f "$Z/$file" ] || return 1; done
        grep -Fq '__menu_submenu' "$Z/modules/menu/app_launcher/plugin_scan.lua" || return 1
        unique "$D" '    navbar = {' || return 1
        if grep -Fq 'custom_tabs =' "$D"; then return 1; fi
        # Keep the upstream tab order (4.4.2 replaced Continue/Favorites with Search),
        # drop the library sub-tabs and append IntentShield and ZenFM (seven tabs at most).
        awk '
          function finish_order(   parts,count,i,kept,out){
            count=split(order,parts,"\"")
            for(i=2;i<=count;i+=2) if(parts[i]!~/^(authors|series|languages|continue|favorites)$/ && kept<5) {out=out "\"" parts[i] "\", "; kept++}
            if(!kept) exit 1
            print "            " out "\"ct_1\", \"ct_2\","; print "        },"
            collecting=0; orders++
          }
          collecting {if($0~/^        \},$/) finish_order(); else if($0~/^            "[a-z_]+"(, "[a-z_]+")*,?$/) order=order $0; else exit 1; next}
          $0=="    navbar = {" {nav=1; print; print "        custom_tabs = {{id = \"ct_1\", type = \"plugin\", label = \"DCPRO IntentShield™\", plugin_title = \"DCPRO IntentShield™\", icon = \"settings_lightning_bolt\", plugin = {key = \"dcprointentgate\", method = \"__menu_submenu\"}}, {id = \"ct_2\", type = \"plugin\", label = \"ZenFM\", plugin_title = \"ZenFM\", icon = \"zenfm\", plugin = {key = \"zenfm\", method = \"__menu_submenu\"}}},"; print "        next_custom_id = 2,"; next}
          nav && /^        show_tabs = \{$/ {print; print "            ct_1 = true,"; print "            ct_2 = true,"; shows++; next}
          nav && /^        tab_order = \{$/ {print; collecting=1; next}
          nav && /^            (continue|favorites|authors|series) = true,$/ {sub(/true/,"false"); print; next}
          nav && /^    \},$/ {nav=0}
          {print}
          END {if(collecting || shows!=1 || orders!=1) exit 1}
        ' "$D" > "$D.dcpro" || return 1
        commit_defaults
    }
    if customize_zen_font; then echo 'PASS: Readerly default font'; else echo 'WARN: ZenOS font schema changed; upstream font retained'; fi
    if customize_zen_navbar; then
        echo "PASS: IntentShield / ZenFM on fresh ZenOS $ZVER Navbar"
    else
        echo 'WARN: ZenOS Navbar schema changed; upstream tabs retained, add IntentShield / ZenFM in Zen Settings'
    fi
    rm -f "$D.dcpro"
    mv "$Z" "$P/zenos.koplugin" || fail "ZenOS install"
    DCPRO_FRESH_ZEN=1
    Z="$P/zenos.koplugin"
else
    Z="$P/zenos.koplugin"
    ZVER=$(zen_version "$Z") || fail 'Existing ZenOS version unknown'
    version_at_least "$ZVER" 4 3 || fail 'Existing ZenOS below 4.3; upgrade using upstream before retry'
    [ -f "$Z/main.lua" ] && [ -f "$Z/config/defaults.lua" ] || fail 'Existing ZenOS incomplete; not overwritten'
    echo "Existing ZenOS $ZVER preserved; configure Navbar/font through Zen Settings if desired"
fi
# ZenFM addon: pinned upstream bundle, no daemon startup; no modification of IntentShield.
install_zenfm(){
    ZF="$P/zenfm.koplugin"
    [ ! -L "$ZF" ] || fail 'Unexpected ZenFM symlink'
    if [ -d "$ZF" ]; then
        [ -f "$ZF/main.lua" ] && [ -f "$ZF/_meta.lua" ] || fail 'Existing ZenFM incomplete; not overwritten'
        echo 'SKIP: existing ZenFM retained (including settings).'
    else
        [ ! -e "$ZF" ] || fail 'Unexpected ZenFM path'
        mkdir "$T/zenfm"
        fetch_archive https://github.com/xZenLabs/zen-fm/releases/download/v1.2.2/ZenFM-koreader-ereader-1.2.2.zip "$T/zenfm.zip" 300 9e3add7810da6dacda1dc4b448872073060d7297a5e6a1a00332f72e67305bdd || fail 'ZenFM download / checksum; check Wi-Fi'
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
    if [ "$ZVER" != 4.3.2 ]; then echo 'SKIP: persisted Navbar schema not verified; preserve settings, add ZenFM manually if needed'; return 0; fi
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
-- Kindle Library discovery is left to ZenOS; never force visibility or order.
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
# IntentShield is already installed and verified here. ZenFM and Kindle Library are
# optional: run each in a subshell so its failure is reported without failing the install.
ADDONS_MISSING=''
if (install_zenfm); then :; else ADDONS_MISSING='ZenFM'; echo 'WARN: ZenFM not installed; continuing'; fi
install_kindle_library(){
    KVL="$P/kindle.koplugin"
    [ ! -L "$KVL" ] || fail 'Unexpected Kindle Library symlink'
    if [ -d "$KVL" ]; then
        [ -f "$KVL/main.lua" ] && [ -f "$KVL/_meta.lua" ] || fail 'Existing Kindle Library incomplete; not overwritten'
        echo 'SKIP: existing Kindle Library preserved'; return 0
    fi
    [ ! -e "$KVL" ] || fail 'Unexpected Kindle Library path'
    mkdir "$T/kindle-library"
    fetch_archive https://github.com/kaikozlov/kindle.koplugin/releases/download/v0.0.11/kindle-koplugin-armv7.zip "$T/kindle-library.zip" 300 fbbda29e0d46a54ab9d3d8ddf9b606f02341ef789f45bd3463bcda05d853b330 || fail 'Kindle Library download / checksum'
    unzip -q "$T/kindle-library.zip" -d "$T/kindle-library" || fail 'Kindle Library extraction'
    K="$T/kindle-library/kindle.koplugin"
    for file in main.lua _meta.lua; do [ -f "$K/$file" ] || fail "Kindle Library missing $file"; done
    grep -Eq 'version[[:space:]]*=[[:space:]]*"v0\.0\.11"' "$K/_meta.lua" || fail 'Kindle Library version mismatch'
    lua_check "$K/main.lua" && lua_check "$K/_meta.lua" || fail 'Kindle Library Lua syntax'
    mv "$K" "$KVL" || fail 'Kindle Library install'
    echo 'PASS: Kindle Virtual Library v0.0.11 official archive verified and installed'
}
line 7 'Installing Kindle Virtual Library'
if (install_kindle_library); then :; else ADDONS_MISSING="${ADDONS_MISSING:+$ADDONS_MISSING, }Kindle Library"; echo 'WARN: Kindle Library not installed; continuing'; fi
line 7 'Pinning ZenFM'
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
    grep -Fq '# DCPRO IntentShield 1.2.3 Stable - network OneClick.' "$path" || return 1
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
    if [ -n "$ADDONS_MISSING" ]; then
        echo "WARN: optional add-ons missing: $ADDONS_MISSING; installer kept, run it again on Wi-Fi."
        line 9 'Installer kept: run again for add-ons'
        line 10 "Missing: $ADDONS_MISSING"
    elif remove_running_installer "$0"; then
        line 9 'Installer removed.'
    else
        echo 'WARN: installer not removed (not a regular SH in documents, or deletion failed).'
        line 9 'Remove installer manually.'
    fi
    line 11 'Open KOReader manually.'
    line 13 "$AUTO_STATUS"
    line 15 "$BOOT_STATUS"
    echo "SKIP: automatic KOReader launch disabled in 1.2.3 Stable."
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
kWYJx+rh5ZCD5o6X6bkHVXAoRARflgFYBVyWzW3d98t0WsT8kDH5A1BLAwQUAAAACABTOn5dEdrZ
1ncAAACUAAAASgAAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29s
cy9JbnRlbnRTaGllbGRfQk9PVF9QUk9CRS50b29sLc1LDsIwDATQfU5h1DX1MSo2LBAXcBujREqc
YjuquD3hs56ZN9MJ1yxoKUxwbaCtOTxyYXuZc4VDs7PNcGOKsHVVlk+u9SBlIIlQqMuWWGFXVn72
bN9F+LOAVRy74ZKa+dJJ40V8KHfNVHAdf+cfMY/yrm3l8AZQSwMEFAAAAAgAUzp+XaW3n29tAQAA
owIAAFAAAABDT1BZX1RPX0tJTkRMRV9ST09ULy5kY3Byb19pbnRlbnRzaGllbGQvdG9vbHMvSW50
ZW50U2hpZWxkX0RJU0FCTEVfQVVUT0JPT1QudG9vbI1S32vCMBB+z19xy4ZuDzXbHicKiqWriIJ2
MBhDYnOuwTYpSeom+McvVfwBk21HXvLdl+++u8v1FVtIxWxGLDoIsCLTySTpsEI5VllSrIQ0EJRA
b2qcRZm2Lqq4EfMplto4y2LlULmIO6QEvzCFbvc/ZLbQ2gVSWcfzvJXrDwqP3cYDcbpKs0O5QTzr
9UfhPB4n4TiZPcfhaDDv+wy9zIh6SUiJKSBYHgjh+A+FS4RoNOn3RpQMOwxdyqrSuzSOibQ02nuu
e7CZxFwEdRetVKslkUt485q3UkBQ3VHowD28Q6Ph0Z2bId1f06KEwO6BH4Pazycxkue/VqM7JV0U
XPlya/DrMj4HXSZwzVSV521wGSoCPryzQ958nuF1OMNLaB7T+kxhtw/YbuGpCeFrnBzfHOY7pO2T
sG7vtYITdymJP3ajUoJppqE5kJYvchSwlhxeZn0ouFmhsW0wWLfm76ry32FTW1aIAkWrSb4BUEsD
BBQAAAAIAFM6fl1LGlqNOQUAAKgLAABPAAAAQ09QWV9UT19LSU5ETEVfUk9PVC8uZGNwcm9faW50
ZW50c2hpZWxkL3Rvb2xzL0ludGVudFNoaWVsZF9FTkFCTEVfQVVUT0JPT1QudG9vbJVWf3PaOBD9
359iS7kQOoMNuf64w0M6kFCSlkAnkLmb5joZIQusiy0xlkzKtf3ut5LsYNJL22MywcjSavfte096
+iRYcBGo2HsK7zO2JhkDIoALlmlgn7jSXKxgIaWGv+UCojwzvzPzmwulSZIQzaUIce464ZRrkGvd
4gKYIIuEKUhJdssy5cNEQsZMIN9TTEOL5d7ldDrvBanQQa5CGPRqdTMSjGKp9CgnWXQuNBN6nnGS
1EIYT0ffTrm5ZGuZaRW4uSOiWWB2aRXp+Ylc1bz0NuIZtNZQqx/ikyApw0cMWGvWTO6MwvGxG4Cj
44OOtyQ8OWx+BkZjCbU3/fNxF+rP7FyssRPCV+9iejrs1T93ui1X61ePEmXCmhc1hAfWDtAv7n0T
whCeNcGEhgYXG5LwCFIZsQa+YIpQ7xqeIDBQFDmc9Afj4c3obDqbj676l6c3H4aTmwG+qsFH+PKl
iBRxZcKDTCLY4QIfmHB9W/JM6YZ3SCMMPKjBwQGomBy9eKnyFFoUTMCb2VkfR2ZXF7PmLrJdvibb
RJIIaMzorVmScpUSTePGg3RPz2c23/PJfDiZj/rz4V6aGUvlhsG3s5AiIsdObYEsNcuQJRQnZtuG
N5++G0569cOCoiZ919uE5ILGvopriLFcsJaWt0xUMn/Ds/QOoQ8MvEnw7v1F4NZgfOzKMuGrWONO
y1yxKATFmMXKkAUOB0RxCkfto6MA/z2H4x688Du/+S9D6LR1DCtE1g50ICge9h79TrNRcsGWYMmw
Oeq+fv26e91u/f7xmb/39d/M2OVpq6uQpBVBwDQN8jVSHHVaQfmqGMoF2eCAIUbDe9urTg8iiqCh
PoxeVMxZErVs8VSK5a6nb4vu0XQNLeUGTAO+t7pWZeVyyTKcY32DJBkj0dY5imp4fAl7G4WgYyY8
wM+10SiW38qbNehBu1rdoPQhYYjp1IXty1iWC5gKdoIWdAu5uveo2RkYX1hl1qUA/wggt/iSswgi
tuEU4TG7UpkiDXHXDaAf2bXHAU4IRJ4kuwTKd3vwmvWle5qd01xpEAz3AUIpjxAER2+q+Qb9CXMw
1sRKq3QW6ds4FpjSQnpljYgBqvb6W29wKpqdnQ/Hp/fOYKc+rsz92RXkzceVObPpOdsq0utCIWC0
vwVbSkxqfV9xP9cSTHMcGEtuv0qwsruKCzhHwpNhqzRLbSPvMq53SOqMrHEeWtPSkMMX7M6v19F5
78PJamuMW5vw3QYM/zyfV0I4p/613YCzq/eAtcN8eHnhur3+CSpXNneLYjQTePn8+X5aRh//P1i6
qQ5ZFexjJneYUZmjtRukTAtyYb5J1JIi2VYga9n692vFRjxGqErf7RnXmF2dnAxns+7usN8J7P4i
UDDWKKW06fKEB2OvRKxY5LusLP5tk8NTmFg1OGvCfW14nqYs4qiHZBsaVlnZLBhWw1crtI4IFluU
0SftrNlDzhV7GTv9jg5G4+mgP679WCo/lEcIkSxMCfU0xgUugUJln3c6241j264dd+/H8Law62aO
Ja0Z1VhfUY3erpH7kRTM0zKn8U/UhpD+gapBK8l1LDP+j/O3Qpg0YU6XBuoHffKLXuBCWVxcyltd
0W/fO8xTom6h/eqVORrxrnYS4kuk9hIav6i/RGN3sB2XyfqO//Z4tueV5XXlSKZEGAojB1al89lz
4InRgsXrO3F+1ErHZihd4/FI4YNsmGNXmVBovGsvyuPk8NRWUO+BeByiERiyWu66O2+I8jVjlEXl
LRhOWcKwg4/VhKc+FFc7FNS/UEsDBBQAAAAIAFM6fl3Pb6dZ6gIAAF8FAABOAAAAQ09QWV9UT19L
SU5ETEVfUk9PVC8uZGNwcm9faW50ZW50c2hpZWxkL3Rvb2xzL0ludGVudFNoaWVsZF9SRVBMQUNF
X0xFR0FDWS50b29shVRdU9swEHz3r7iahAAd2ylvbZrMkJIJDJR0DH0otJNRrHOsRpE8khygH/+9
J9uBQjtt/BLrVre3e3feeZEshEpsEexAWinQSt7DrXAFnM1SZBwNZFJb5AOQuGTZPZSyWgoFC5at
qhKEBV05Kzi2ARsHFh1EWAXpbHY1TNbKJZUdwPjocjIMO/4wmRbaumnFDD9VDpW7MoLJcADp5MMs
vfoTNU+x1MbZpIFPmcMwWK+4MBCVQPD6HiXAO8xgNNqeJFSPY1LGUi9DOBztvgpybSAHEpCURmfJ
TT96/eUgydZcCoUD4DoA+t1AZChvHsIX+PEDMq2cUBXWsc2ws+cM9D73+/0e+OdtAz0cJRw3iaqk
9Jfe7NfwjFmk+Cb0pAeyYl+FOzC1tTG9HewDZoWG3jtv82+u63Up0SG1IxfGup4XJxy8GtAfy7KA
a4XBWTqsFa188ta2lW6yh9sDvCPTrNDKPsYelIrci80Ju3qIxrbwwnd3fYjXoba5dDwAV6DykW8U
OUtbi9rigCrqrAZUc1MgwdQDrEmY1+/bjAnPqBGi7uuS+hqvdBNJllIvmJzbQqDk3qqW6Xtr2GnT
W2hm4rKGPfcKfgaz8+PhM8KlH6ylHyyifiAMg1Yt3XhGdf5k9Jn0Nt0DW1gi3pL1PdmYqPygJ82y
RI9MUWePkzx42f3UXXd51D3pvu9e7kedjud9QQtDzOMnZgbrzbYaHwpKQzbl0Ovaz6rXoEew5WPW
RS1ps5qxu3MhbfWxsGwh0XcNNDmkS0ejwCRcUxcXWrt65wdQGrRoNgjeUw+kNaahX1pgigPVzuKg
GRbcDtbk4mh8PplPT2aXV9OPR+nx/HpyMR9T6HFOag3/RZOKf8RjyzbIw3qqdqBthmJOULW2YFzf
gi9dZOi/R745UaOJt9otlsyweplIAkcrDPI4qJsbPm3uWhMVOA2dcQznlFJZ9J+KXFAeg47RZ4LH
cPFX9ko5XWUFAcLA3qss+AVQSwMEFAAAAAgAUzp+XVsIM60YAgAA3gMAAE4AAABDT1BZX1RPX0tJ
TkRMRV9ST09ULy5kY3Byb19pbnRlbnRzaGllbGQvdG9vbHMvSW50ZW50U2hpZWxkX1JFU1RPUkVf
TEVHQUNZLnRvb2yNU1Fv2jAQfvevuKZVWZGC2d62jElkjRgCFQl466rKOIZ4MXZlO5RO/fE7xylV
tWpa8pDkvu/uvnznOz+jG6mpq4gTHlLRkOVisR7Rvfa0cRnk41UxSi5CkE4q4/ykYbacai+0X1vJ
VELOodCusQK0eISJMhum6MYYD5xpjQ/nmfWwEVuDHCucN1bqHSixY/xpQLxpeAVdi+vpapzPi/vp
zbq4Wa9+TIv59X2OSPI+YzJeFwmxe0i3L4Ti5u8Kk/kiH8+Tf1HaJgQ1whakBvpgDae3w/TzXZ/y
famkFhmUhgBet5BarLVN4A6en4Eb7aVuRIsdRhcfvIXez+Fw2INwf43UT99oKQ5UN0qFpC9XLZ0z
JxA/JKFpXzXsl/R9K1gp7AC/+lcgeGWg910ZJM4WyxaCrbTO9zIQR+nhY4YvjnFSGi1IjgI481g0
zI4q5nwavU43jNfNw8Af/XtyOil5KyVmJ7TL3IXR78LoU5SE/YKwN71v4whyumdSB+mdOZFFZstR
a24di7djqE380dNcxBGPlZNGu1fsZLrcQtejPqEDV4U2l5cBKlvoQTU7qR2GM/CV0AH5jchs+UZQ
Bqjoos7QyWgb0vSJ1hY8w3VoIy81aclffcDzMahNRN7+6v4QXfy/VBLnO2997tZDlBnEFVtVUqgS
w8FVB6V0bKNEOYAFRtsl2zNb44EIi2ZFKnTEe8Q9aU7+AFBLAwQUAAAACABTOn5dszM0O8UMAAB+
IQAARgAAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29scy9JbnRl
bnRTaGllbGRfVVBEQVRFLnRvb2zVWetz2zYS/86/AmHk0HJLUbKTXmue0nFkJvZYiVRJ7l0uaTU0
CUk881WClO3Y/t9vFw8+JNm9x6fzZCYUgAX2+dtd4OUL6yqILbbSXpJp5GY5uUx9N6ckzRK/8PIg
ifEzT7wk7JBPCaG31Cty9yqkJKNRAiuDmOVuGNLMJkkc3hGXsGAZU5+kYbEMgNz1rt0l7WiM5sSk
hTYZjWZ9K4pzq2Dau5Op09dbOGZ1fA/OmgdxTuOcrQIa+ro2nZ3McAUutArOnAkH5lTXLpzPaiJP
kpBZ55xyyinnl+NToJxPBp20uNK1945z2jdWeZ6yY8taBvmquOp4SWT5ibdK8Oc6sJarhOXLws18
8zqI/ZBaGQ2pyyizQjiS5bD6Jg4T1ze0j6NTp9+67x2bjza5mMDnIf90/j52BjP4eQQ/teFocDLs
dzUPNiF6C4l0UBnxVtS7noeJ54YPaUZTN6PiVxtUHOTk0LYJZa6nCC8mnExq6jrJqOvTTH+QA/QW
JGdgLVbNtQnscbC53xdi+nw/S9iH6eQ38uoVgfGFGFcbdNgK5x4e5A7auF+ns7i1hLGWoJzOdSJm
dG08cX5trhWmNaX9QOB1kBSMW/eD89xSMPUSTP0Sfe8mya6Jm5M4ySI3JDCV5UVKijikjJF8RTPw
RgYOmGduDLJy780TsgjigK06WrAAKZUN+sRNU3BXKfwLcE2Y495mofx3+sYUCgVjNh4UC5V0bdhb
i679ICNmqsh1WxANy4GGFifOeDSZKZ//gB73AT1uPqFpkuXKiz+gi9uktrkg1DUMQfL2rRqQQdEJ
k6VODt++6qHPXfSVLOBU16i/E4jXqyTJSeTeEfDpNQVF4SS5oivwdRvmvWRNMxHFNxARsMAPFgtQ
a5yTa5rFNCR8i/PTjvYOo7i174E9LLCXZ7E78D2+yAL1+xBZuHYe+MCU5dO1FRdhiHo4bqMlXkjR
9Bayqwu1agT+RsPTeW13sYBvpu/YCim4YU2MDqSrHBpH1G7lqFr0ot+crXGAf1kkAqI6HDQU1TjG
3RoilDY+4pvQEAJX/OZuAv/SDMJlQYw99jU2SkbeNk7RZh/HpfHQ4zutVukHegtm+UH3f86gXZ7+
CE43vRzO+oYzmYwmCuMzuigYBcszSknlRYaG+Fqw/fY92eT4QLALXECQsCLEQ6O1YKQ2WIskuehR
E1GIm2Zev/WzjVGaEhPw8nxGzi7H5PzTjMycyUebNAL1RRWpIDeOZ54OtqWkW0ajYJjHCMrJNXSM
Wre5mjLJnm7/G2YVpFx1/CjknbMqBOD8SuYNvqp31DUaAmgLNwhRUKl1XWgdlGdvKVQyLA/s4WGA
dRTjEJJqcgPodh1DziEJDnBgMrMijoN4SQRMY372AAApQ6y7QrOmoetRv6OJBXO5HjjijrmArRaY
TETcfumaP/12YEEqjGziJ2UAQPygUhYSvbwkzoO4oOX8+ftpn7OA65Ca/FUs37VYZjFcxvOYzDBh
4bbhOy+yGMDUJvD7n0F+0C7pOG3kAxTkGTG+drugagM1h2fdL/Y4248WLAmDmD6FD+pvU/lABuyS
JWiMmM4fxNj//cFqC96+InMtA6O8xiBPobiVn8RCOjnZ0x61uIjQ6lLWHhfUMB4OvrzgKn7oHpTC
9uRemCpa9y97j8SEiupHdOhHDYwfLO6Uud73Wz3+gaICsBJzTZIUsj0LSVNadDtijGBuOh2SwfCc
RAFjYHmbQJyTUUwHYeBdG5o0L8/3zud6ohtWQ+WGqiIsroAa8sCd2lZtpLf2bzxietwo7y1gMlhA
raS3dS5Vr3v4ugLfxlKsFCFyM8rX0j/I0Y+v60efx2s3hAyitqwIoMj8RgUDShn+kkGByVbu4Zsf
QElciUocsyJsntvkeKdCFROyFCQl8Yb84S75QaY3z0mE0Ri5eW0rQGTMXEYvNba26xPjdDCejExR
3Jo9o2GomBUp1hCwg4Dzxu5T55d+tf0hs35n9I+Cxh7tW9bWYZzkV2dSIzkCElArlplPUpydTM9q
JK/xFG6RJymm5/9wahRvgOLqDmrtJwkgzDC/OL/wFCx/wSa6cjHxA13vsPvTX3pvDncZoLSm1IFV
OdQmTIAWmjDxO8fM7752mv/vm5knvto/A3I8eaTU4e7DUIE7TnPNxW/3P7x+fG5f3lOwIjIAixY0
91YKQmQ+5b2I8MneVr3DICvLmhQ6oiLCFszizjYXADCfYQACrNUzBEIIw3zchJD6UCPkcULCgt46
asDMaLFADCfYZhGXYbcocQa7OxK62VLah4Nhqo7RW4f69i5iAy9J7wxbgq5IfsEmlnpFthtI+UQD
6l6Ss9lsPOUV8vdQChexT1H9UD5QL4fOA3bME+iGSR5E9HtoVLA7hoYZYGc2BLoUWxLWESzg9uZi
yKbENHmPTYw+708NNWDyrevDkXsrBhnAimlCno3hZBOPSwqoH7pyDQ6Qozfy1yKADgncW+gcQgp6
YbQkMZMN9UmsV10uVB/uGiaw37eFf5G/Beb7AMsR2eZL70OnU4FaVhrohGRHV94p4U+UjRUAY7L4
E1o4V5LVYBwSBycrYR/LPWAJtIzti+JIuuxY3STIUOzkt/mmD4/1JmyIW44SWSOau/DhNj1kcDkp
25adh7RtiViwUt8O5aA8pgSJR03eoGwVBFvpVLTQnW9BqnKPAsPtdM79AXiH9OCtNqGIkCYcbWwO
8CRAHcAGTze3dldQVDvhcfMOROOL2ioY0Ex2mRfruMWh3lzmSmuq6lfl9cmvJ+fDk3dDh+BSwvHa
Fv2XWgJ0EwfKc76BrVDAtjV59/IcFztZKHMNTmAnKa59GpqelLjsxkswKcRMDN1zTG/wskxEk7t0
A5kJnvZ40Ln0+LoRpG2F6YSLKL8XYDWG7otm0OiDtoi6cyH8RqV0Y1CxG0OYQxS7WDeUkY8iSKRS
PVP9cqTZSZThXJVZFafYVTSaRGwS1G6yYRAKGyRF6HMdcSYlj4ZdVdub2ZKrv+pIkTPekNYHdnHO
7mKovZV3TJyT088151HOwfvOtizz660UWl/ZmPdgsjUjct5W6vXpgoJP+aq+q2NLA2zE5VJjjN+N
NUM3prcp4H39cjVfMZWcJmCBBFSfhOU8mDdNwN1ImDBGEo97uA9dYn5DIYLQMfKbBKSL3YhKc4vb
FH/zyqtMvXxeXYpV0ci1Lij4eC0M+L3SHf8JqrB3OhQErLeCFDhxBiOwgXNaeayQBehkm//smtrF
nGK4wdmTN41XEEJFarb2ueG+2/u8F+355t7Z3se9adtstWoSjdWpgoZEIJ+Srl5lfNkWs3YV2G1i
Tpm51CViFdNi5D8AI5mB6ge35dH3T2hfSHYi/bjKQxDigUxOEjlUxWxgr1q6Nd3w2PLeRQzyheoS
S66THxa0lKz6tSwCnyoIc27zzPWgSwpueamxLKAO5PWMcH3gDeomlywA6lZE1GFJBsVZLK5QMm8V
rCnWSXmWcHk4mXD09+dDZ9o35pjKsdsHGAPEwo9lmFy54Vy8QfARcc895xfd+BvKxcCjc/AfZEYQ
QfgB8u0c40LxEeihoV2l1U5qAHhcBMvGEIYzPp3UxwBqYShrkmZ3aZ7wIShNofydyxk+hOpFHQN0
LquB2lMHvvWYh93DH8zuj52URlsLMq8xzYWxep0UgFB8H9a+j2rfr2vfb/g3w0emubpsBGa2aySj
mVta3EyNq6kixoxY3bhvpMWFSAnCneoJRv8oarWyOwYzHRNYUW9pWIO0Ql/didL8bjdpmZ++NILv
g7OzBBQxyoO1Bu5jGe5y6UZtVsvm0rYkiNKQYp/m8ocObD4y9wY5y8H1UX/5KmCK4fIVr6nd/9Kv
//+9mFclXpQKg9eKkk2fGYPiRM7lsCOLOW77WmEikqboLRTbwECVHnnDujGnzmsMApbX2Prz9aUD
DaVfYNNb5VqZil6SQRKlKADluXgIGuTyFDwgKry/GMmSBj0jg/yKzoSvQdhfitdfJMDKwUsA054K
VnUNuuDXoAfiqnffE2+PoDlxtTA4cwYXcyTq15U/PJ0Pz99NTiaf5+OT2Zl4IAyDK3YMH637jenj
745bG0OPMtWLC2XshYiBVwJZvo/VLUq+n7DOEqSL1/v6JjN6u9022pUPoLagZMzdW2F3dXlbuwV+
tjzkT5WgXIgOme/DuydqRKxMtapq0cvSpbTzO1F01OsN8Z62rqfWsf50XXZcpnsvD9YCPjYdpuTj
yer/3cng4nLc/19KKm2rPBOb7pA2iKEG+dbgtdERnH8CBodDqAmhfW20B/ICb9e71bOPVuIVD4tS
fXo5GDjTqbIYbmjL4g8cQvKsuoaDdlmui6cbSZWkNOP8G7CIPyT8C1BLAwQUAAAACABTOn5dCMeQ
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
DR4A+If4lxA0xf+q+gtQSwMEFAAAAAgAUzp+XaZwVQuEAAAAsAAAADkAAABDT1BZX1RPX0tJTkRM
RV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9CT09UX1NIQTI1NlNVTVMVzdsNgzAMAMD/TsEC
ID9jMk5wbIGEoCp0/9IF7oS0dqCaVoqReTdl6FKtNMTOEe5Ksih4i1oRwQRBgiqmFNNlGJbzvMe9
fQ9fp2t9EbRZ4VEJI7oJM2amZZhzLTM50gxp2llDoEhYjXzYAsxFuQ1D9/fnHLfjjuO+1i32Pv6P
yc8jXz9QSwMEFAAAAAgAUzp+XUgaO/pRBAAAfwcAADQAAABDT1BZX1RPX0tJTkRMRV9ST09UL0do
b3N0R3VhcmRJbnRlbnRUcmlhbC9TSEEyNTZTVU1TZZVdbls5DIXfswpvoKlEkSK5moCiyNSYxAkc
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
7JiTJpXD+QCq8h+EHshyBL8drA/UbH1SN+9lSXlil6EEnQxF8igJ2NM6rPZ5HWN5NuL34pSDppmR
GTSZPTbGYf9/AKXKljU46xKP5xYKlAkLVbwWJ4X1eVUVIpT/AFBLAwQUAAAACABTOn5dF3siHvgA
AACvAQAARgAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJv
LWludGVudHNoaWVsZC1ib290LmNvbmaVkMFuwjAQRO/5immKEKgKhiNFPbUV6omq9FTEwcSb2qpj
R/aGpBIfX5P0B/DFsx77zcj3eO0bCqYmx9I+4px09QtZcistIsvAbQM6JxveIc3fxKhMqDsZaJEp
imUwDZtk5i/P7x87vDlOt/fakFXpDRVRe8YXud0eVrau1BTybEBfkYMghSrImjoffrKRmCEt87Qc
9k4bSzggn5gchWWslzhiOk1HdygqiNqxaKPYah9528qgxhafwUgrTt5zMUYvosZxA+UH7Bgxmc3M
w2o+3yBaogarwVOp+iAOtwfgcgH1hjG2p55KiJNxIpk3ka5jRk7h/0/+AFBLAwQUAAAACABTOn5d
blT+uYUAAACyAAAATAAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFs
L2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9fbWV0YS5sdWE1jMEKwjAQRO/9iqVnKahnTxbEk9J+
wSZZzULchHQriPjvxkjmMIeZeZNJ1yzw7qBI8EFwgN7ZlCOLkugdlfpNbW9rCG0xHq/TBc51Mnum
4GA77IY9zIomNMLRYjMn5Sg/6BSiwQBoa7D8MRQHLI4SFROFTOgot9a8YIzWR1a/PrncfrovUEsD
BBQAAAAIAFM6fl2NMTcJOQQAAHQNAABVAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJk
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
FAAAAAgAUzp+XUnHXHN6BAAAiggAAFQAAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJ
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
xRZKyam/NX14lWxmTMd0D7163IdxJHr1GLJFXXt//j67G/4n4Jg++v9QSwMEFAAAAAgAUzp+Xctg
4f3zCgAA6QwAAE4AAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9k
Y3Byb2ludGVudGdhdGUua29wbHVnaW4vZ3VpZGUvMS5wbme9l3s4E/ofx9VJF5LTcUuK88uimsuv
cknCUaFVUkmKRhcxMZPNxIxaR/2QMCc7obklxMYYM2xON1rDJtNqmuWWMXPZmsuYHZ1L55xf5/T8
/vp9//o83+/3/fk8n/fzfF7P95t49Iibhtp6NRUVFQ3Qgf3HVVSWslVUlrxbubihUkpUDVdRWV0J
2u984gpPzI8v7xo81zLJol6d160M3+wFX/U4UI8MzXnEnun/JnOBhCT5HofYOyd/t5a7OWyr1Yuj
9raFFwjDB8215rdHhoV0Pk1km2w6jjv78tTxB9lS3rUi2lIg9apnyfVqp7oEeKr5pufU6TkF3U/5
nxX0Hmlsri0LPUYbmuSMXJNA4OpfW61cv0wD48r+FrIOstz7XJpnq/QYeNDoPIEY6K7u046tvfmq
GnU+wSZSNxhIxgNRQbzWrAJVaPvbjc7X88ydx1LzZGf49gHMa3nmTmPpec7siZ4fpG6C8ZlQ3sUH
wAjvh6S9IuqOqPy2w9t82O877v1SMGXx3reQj+Fikl9DzPLfwm3nwl1aFIdJ+LDi4wT25hFqOMub
LT9KXjx89hbL269efxgtnA3wkjVsUCPt/S/5L818DNdaaed6Coq82nCx9jLoLYwN13Ur5GuyuOiY
Gu+M90zy3mL67+LfFH8V31kUD3Io+JRj7Pe8LaoamFqa1UFn7yvEe/KTVich/9jFjU2XRxq+bozt
VgM/wANjML7sQfG+jkV/vTqG9dV9OvCwJbtkKTq/VjKG/Mn+31Lml+TILczHZYSgC9pkqs3BxdRQ
y5TjbB18yOImpPwffVum4dLHiQq2+7PSt5aWE6xlLvymTdaK1RZzKAUZHGxAIH8oDIjYynm71BlX
GQRWrz8jqi4Q5x+q4Vcm6iISYzLhstoNDjXLDT7c0uEh+xVGe8HsYkioA8hELMSXDC2xwvh0ZUyB
b78Xu9LeGZeskiOgBDClv1oM9cXqheXYRIx6CYbRlXO8ySeWqG2gNRWNkFMtOM2UXMR8gaxp+tFa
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
aNGbdapQ4uIL51tI96FCbUTCEA+FBq4HfvYy+oSxfem7ZGCfI3+nLIW5XEj4jFmf0Lvlm2K6+iMm
hcC+OEItMK1TBfc4aptDloF17uFJeTriWd2rnoIvgvdF6f8d9n+0EXP1x/NZZXBTXmshXhVqwk9Y
cqmS+vTPRflqYJPah1EMtY92OWbXuy0e+RYAY2/yWnH4j6xeRrXH2ASNpeTpgPn2nmW4mPc5J0p5
/h9s4MVBQLKLTzvmFTlLVWPqr/Ytv6Vc0fQuGM6FJKI+/mFALkf2E/eexfwMUEsDBBQAAAAIAFM6
fl3IIip5hAoAAAAMAABOAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJp
YWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2d1aWRlLzIucG5nvZZrPNtpFsf1Ysa4Z5VWEUQv
Wo3WpRQNzYiqdlBVdclktLQSdRtEQiKyTQcZ11FDqCZCW60ibQZVQUynxRoqEURRYoomGtcSKUo2
xszudGc/u/tq353P83/O85xz/r/ne863Zz1c1ZR3KysoKKi5nYKdU1DYylVQ2DKqJF9QKGcofq2g
oNLmBoOejx+cHo4IR8QZ/DgvCBWfrIPWZSAvd1okKkVq7lQU7qrcYqLRUQbCX8uAXtyqxzZin9DS
OrL77FaA4rjb52ajGSRT8BfuAZZuCl6Pw0dJmGOv9cMvH7lscYULDKxBNPAwdcMReI5dMSc9egjP
64ldF6xJZ58VF93Zsuw1oWOE0rRW2r09kw7lng29mvZ1TnVmLOXxh8CgGw/8e0j51XeqSiRTtIIS
NarboGqV8KeRwoO3y1BQPSusK9cI5f3dqgkKslOq7h9jhOrJxu+Rn6bq6UhcXCshug9loKEzpy1C
5BvemJ/XdXNRGTzG0iJ9Ar1OB2zcqSY3vU8cjXzqdwoEalxJpcd+HwsDhZ7J0pc0Cky2U9do2mCU
JrrFgyu/cNPn4BdexEc8+xDk1XLBbFUONT7n3AtuXneshVMgVPgkOx8KNAvgDvTGzEFMRIlgN3Cp
IvWe4+KXD0qTKME55i+4f8h2w/w1lg1zu1ohsh8byQnoDGQ/Fg8dVR70azgt/wY+jLhLz4y71mxa
I4YHh3zsneHKnXY7t4Drf2bnxhufuSHRtZ+MNwWBvkpsD1PIvU7PlvkFw2DWe1SG4TFHnAPf8VbI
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
tfq54+rPly2+IYIPRp3LoaxxBAtHcMgp7O3Zo/mnrvt9+H84mIxS6OzISdIcT+zmtZHP4bFSVsr6
u2iaOuatVAHLU9Dc0XGL/h8kj3DmzAIRIzPPNj6sMEeQwU53HjAV0Zrcg9MAv9KaAD6Va7d9ULhp
oS4XsmIdrwjDa5lOaOtyZKfOP3Whc+sWF8B+oC/wtXz99p9UMHPbM2WmV6L/A1BLAwQUAAAACABT
On5de+AoqrQSAAC+FAAATgAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRy
aWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9ndWlkZS80LnBuZ8VYZzic69aWkEQJUohOsjPY
SogeZIhulEgkIUSdCINRogxRE4JEPUbvoyeIOtqMshGGMIwxiJFh63XURB++SfbZ+5yzz9nn+r5f
36/3fdfzrPtZz/Wuda/y9t5dHWZGbkYaGhpmkK6mMQ3NaRwNzalf6akCmvflZ9xpaNjCQJpqD32J
ZJK/BeFZHmZznfWC5lzeaW7w36LsMWzYbjxB2nnbLiMb6MhxsWly/K65lTG62P5h8vvcNE5YVW1K
8aPNzBtyNYQ6tlp0ZTwe4Uv7nF0rlUKbmHaKji21d337WHhBYSAau324t9F383z4o5cLG2DGOzga
NVo65guy9NxXIb8M76VOqWl7ZusX+B9ryJYRDIboDPsBWP707LTLJpC7fFGyYrLADJh90y1nNkNc
pox9BOJUiD0DOIg+PRurrAFVvIMTV+27+B2REO0QtIL+Yjrk1Y8E2Xfyfle0v9J0K+G7oo59CFXx
LD3395P/bsL3z6uQl9/lv1n0XR6KOOUz87QdA01drDLHwjyaF9PO9TKSJ4o/G5Qm26ZCY3byHFgn
PTjpDAeouP90lZf/wC9xrIzvA1xARnXLQaEGMpdKAnvFn74EOA4tWxnNSsXTka8xCjMbMWdib19A
OtPXmX8wcS6o/mBS+m0t/Yt0O8oEfmW2lbiY1emfBgqBXa+qMPEbTqR9hfpmITz/BmH5AGbxJnj1
LIgI6UsEcHUNyjgAQOMxJ6JcXlmTm0z+i+Rg16Vx0akceKI9IJHETUdm9EAV8ortzU9IQln2V4jb
rLpw10YYSQp0cFDsn5Fk1fh1JI6VwxyODjId+6CG60/kRgmqero/z8PmasdjgpwebGH22ncFRcw2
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
MCMehnS2kbQR8wo99i4nKZwdhl6ggu7Aot+xCjA06NknDBs3J9WvRdIWOI7UnGp973Zlro3+DrOD
mZR6YjhxY/QkP6bjnZmDzd8ZiHoCxV83gizp6DvlciOREb6F7jINuHoujfFXEv8U6juVpcgaOsZN
oZ5nM2zWsSNfZjIibAekIrblZAmykWwpeLHlqoMFUWJhf9bwTymq0pFppBvXz733sZMKQCz68Rnh
wI9+/Rt8XPR+Q3c+8oKDKcipjqcDre63T0Xbqehr9ObAztGWXfdxZoY/1PwXUEsDBBQAAAAIAFM6
fl107rTV8wEAAHECAABjAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJp
YWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2tleXMvZ2hvc3RndWFyZC1wcm9kLTIwMjYtMDgu
cGVtZZK5lqJAAEVzvqJzTx82AQkmKLAQlNViKclYhIISERARv366J50bvXNfer+/f9DgwXK//Eiz
Lf3rBC+/7ptxLEvrW+BqNR0IbQ7qwmkggAYAng4uO/D7N/XpZ0PAp837cz3uFrWs4gRNbxH4DA37
B7nPgjWZanzJ9G46DFcdbKuq45dsLeWp0+VCpE2cJGY45+IqWGWIxIa8roBIHuOKm4CC8rWp2GOv
XLj3/dnBEtVNz8Kt68j7Je1b3Hzm2z0iwIf9OC3iLApe/7ALdkmYaRBypTNbHrN3aZV24aBVdTvJ
FY2jg7HB6bIhU/ogpR+hVsf5540DeRrR5fQyptyzGQ70i5HKHHqi6wWQAUc8malMCXEQHnJ8UApr
WP1SePvDww6b2hZHsSplmUfmi3MRU6d8jdE7OYa4kc5Ot/Sq7sytyz2UkQ4chE3C0rSCgihfhw6a
RzuAagXnzAOChEnBRDerCXfJltqUTbJTLt38scuuaxlQNaVeWdKxLoLO8mv1hJ6zEu9v+pCVy96o
z5sdtzBZVRhicojE/Bh78ifB87ke01OXYntFsajfAbvlNSB5plQpWHWkpHgQ+6WyqYKtVOQZORis
p8qFuw45JBt3lZTxRntHn71L5bncBK/zumDT7ivFBLWjAQD/MP8Sgu7+v6r+AlBLAwQUAAAACABT
On5dDUFpVPMBAABxAgAAYQAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRy
aWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9rZXlzL2dob3N0Z3VhcmQtcmMtMjAyNi0wOC5w
ZW1lkrmWokAARXO+onNPH6CULZiggAILZCkWATNkp6SRRWz9+umedG70zn3p/fz8QUUmdj/8WD1h
7cNG2a/7ZByM1bGHrtrQqaWdqTw5FRJkQOhpMJPh79819s9GcNRd7pg9u+EAc7Es8q/uYDBRIi6e
d/eDVTP004kbWxqVxdUjU9tRwkl8hc/9cvMmyAUA1MN81Dr7vNi47t+aoR6ZoI85WfORzk3jwztP
mZafm/dlIeZLGW9L9cItV2k7B7ixsaqpX4xBX+98f7jKOhbpygQjngLVRDsKesf6GvLUsPNZbrOo
j+rsbvtKBcLWbAylFOG27YiOQ6c6PN/mwbrNLGDOa7J1phvjtGezCQuHcW/7N6FBUcpKgZUqz7hM
DDYlebbsCpblgVDs4hdbAGGmoOGYUL7xAM12NA+PC4cvpzDppGZpyno1juLe1CSztCNvkdk8fUbk
LHHSrbeDNElk0H9hlilo+d4C6bBvr4KPSuLAHCktnZ6n0Go4qliRsKHNSWP9/Xpotstu3fs6Wz6K
c5GvDZ6RfHl0Kv1F3CJ3+k14rQELLfEKSE1R7VWZLIb3MBlX3qkp96BHz7/3lzuAMT+NWxczozxN
Qmi3WCFELYd4uIwJ+d4b3qDHHXVb0PunI6uw1Mr2sHFUCNEf5l9CyNX/q+ovUEsDBBQAAAAIAFM6
fl3tqwE+0wAAAF0BAABTAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJp
YWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2tleXMva2V5cmluZy5sdWF1j09LxEAMxe/9FI+e
nWVZRATxJMseFkXWPxfx0E7T2WA7M2SmhSJ+d1Pd4kE2p5CX93uJMdgdQ8q7oZIG4yXiUHdsMZJw
y7bKHDw+aBL2blUYg0fhscqExM7rbNYS7l+envGwfd0eUKuUg1ADNeYjYc++6QhBFrRQDIl1ZzoB
QzPYJQecEIVaEkXc4HC3DIVyxf4H201oFdezk9/7bOijdjV3nBWqq4N4fBbQeivd/J+b/zNRs8xm
vbky6+vyHbc4J64i9eXFf4DYs/Y/6WT+Kr4BUEsDBBQAAAAIAFM6fl3OnyeoLQEAACkEAABVAAAA
Q09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRl
LmtvcGx1Z2luL2xpY2Vuc2VfY29uZmlnLmx1YbWT3WrDMAyF7/sUIddd3P0yCoO9iXFtkXh1pCLL
HWXs3adu3daMNFBGfSXwOUefhcUghbF6m1V6ghNnQ+TqqapNj2JKNk3wGybbdpSlLY5DPf/UpugB
M1gG34Ff2wyeMGS13i6GCp9I75lSWjkthBKwQw8Dy8FDmCKC/bYCulWCoArhAqMShjZm4Z0tnPbc
ncgmL41h99q0UbqyKhlYGwmgNJ56E8h3tL/ZRvP7rKt1xJDA9C6iOYTnn6J5yYT1KECOLTodIlyY
QPvU0xPoIzPxXwwfUOkDpLjlBkG04zTA8z9GcGGEkzPwTn+h3RNO/l0ztE296StRG54XeJIw79Db
LE7gnMAj23hsy26wSQ+Lu8cTy6QSBC9WYg9URMX3ozohcelIdX0zn73PPgBQSwMEFAAAAAgAUzp+
XfE6fFK9BgAAGBMAAFUAAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlh
bC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vbGljZW5zZV9jcnlwdG8ubHVhrVfrT+NGEP+ev2Jl
dJITTCDP63HiQwIBfCSBEqB3jSLLj3VwcWyfvc6Rq9q/vTPr9TMJPV2LhLOPmd+8dmZnXd/UXWLb
DjkjIf0aOyGVJZhK9VoAO64sFhWCq8eur1uuY8BuDaZN06L2fF5jm4DCiEQsjE1GDMfXIkaG6u3H
6hZdB1rwQje4P3q60+5uRl92Eq2slGRysY/AZK85kXb+8Hm/uAIpitxN7C0dj3Ky6ZU6HX2sgQWk
AR/No9+0FV1pRmzLpu8Bydp3LNKAuUIcjxGXevWPNRwhuR1SKnNmHVZToaRxN5poIdUtDT109ziE
xYTMCBSSkzVeFYFvGukoBiA+ykzgQnImNFMIS5xBGvkYDZCRvYgitjKclA18BWSJmcl6AhU96+1e
P4VBW3H1wlnSiD3R0LE3quewKpRScjoYF/DFMjxGQhFuJw1adIawqyzuMbB0RrdFFWNjKSRyvlON
EdNjexS+dDzd3QcTe5Gz9KhFzGc9JA2YZIgwziOeg5bOBmio5yr4sceUKuTKKiwhVAPJ33aOswpc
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
4ZcQlPJmzAiNk41noRPEn7tQfRWumf8FUEsBAhQDFAAAAAgAUzp+XVHM8e2bBQAAhQwAAFAAAAAA
AAAAAAAAAIABAAAAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29s
cy9HaG9zdEd1YXJkX0ludGVudEdhdGVfSU5TVEFMTC50b29sUEsBAhQDFAAAAAgAUzp+XXIpFDEl
AgAA1gMAAE8AAAAAAAAAAAAAAIABCQYAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVu
dHNoaWVsZC90b29scy9HaG9zdEd1YXJkX0ludGVudEdhdGVfUkVNT1ZFLnRvb2xQSwECFAMUAAAA
CABTOn5df6wX47ICAAAJBQAAUQAAAAAAAAAAAAAAgAGbCAAAQ09QWV9UT19LSU5ETEVfUk9PVC8u
ZGNwcm9faW50ZW50c2hpZWxkL3Rvb2xzL0dob3N0R3VhcmRfSW50ZW50R2F0ZV9ST0xMQkFDSy50
b29sUEsBAhQDFAAAAAgAUzp+XRHa2dZ3AAAAlAAAAEoAAAAAAAAAAAAAAIABvAsAAENPUFlfVE9f
S0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29scy9JbnRlbnRTaGllbGRfQk9PVF9Q
Uk9CRS50b29sUEsBAhQDFAAAAAgAUzp+XaW3n29tAQAAowIAAFAAAAAAAAAAAAAAAIABmwwAAENP
UFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29scy9JbnRlbnRTaGllbGRf
RElTQUJMRV9BVVRPQk9PVC50b29sUEsBAhQDFAAAAAgAUzp+XUsaWo05BQAAqAsAAE8AAAAAAAAA
AAAAAIABdg4AAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29scy9J
bnRlbnRTaGllbGRfRU5BQkxFX0FVVE9CT09ULnRvb2xQSwECFAMUAAAACABTOn5dz2+nWeoCAABf
BQAATgAAAAAAAAAAAAAAgAEcFAAAQ09QWV9UT19LSU5ETEVfUk9PVC8uZGNwcm9faW50ZW50c2hp
ZWxkL3Rvb2xzL0ludGVudFNoaWVsZF9SRVBMQUNFX0xFR0FDWS50b29sUEsBAhQDFAAAAAgAUzp+
XVsIM60YAgAA3gMAAE4AAAAAAAAAAAAAAIABchcAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJv
X2ludGVudHNoaWVsZC90b29scy9JbnRlbnRTaGllbGRfUkVTVE9SRV9MRUdBQ1kudG9vbFBLAQIU
AxQAAAAIAFM6fl2zMzQ7xQwAAH4hAABGAAAAAAAAAAAAAACAAfYZAABDT1BZX1RPX0tJTkRMRV9S
T09ULy5kY3Byb19pbnRlbnRzaGllbGQvdG9vbHMvSW50ZW50U2hpZWxkX1VQREFURS50b29sUEsB
AhQDFAAAAAgAUzp+XQjHkH7zAQAAcQIAAEgAAAAAAAAAAAAAAIABHycAAENPUFlfVE9fS0lORExF
X1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29scy9JbnRlbnRTaGllbGRfVVBEQVRFX1JDLnB1
YlBLAQIUAxQAAAAIAFM6fl2mcFULhAAAALAAAAA5AAAAAAAAAAAAAACAAXgpAABDT1BZX1RPX0tJ
TkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9CT09UX1NIQTI1NlNVTVNQSwECFAMUAAAA
CABTOn5dSBo7+lEEAAB/BwAANAAAAAAAAAAAAAAAgAFTKgAAQ09QWV9UT19LSU5ETEVfUk9PVC9H
aG9zdEd1YXJkSW50ZW50VHJpYWwvU0hBMjU2U1VNU1BLAQIUAxQAAAAIAFM6fl3mhtyTEgoAAMYY
AAA4AAAAAAAAAAAAAACAAfYuAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRU
cmlhbC9ib290LWxhdW5jaC5zaFBLAQIUAxQAAAAIAFM6fl0XeyIe+AAAAK8BAABGAAAAAAAAAAAA
AACAAV45AABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byby1p
bnRlbnRzaGllbGQtYm9vdC5jb25mUEsBAhQDFAAAAAgAUzp+XW5U/rmFAAAAsgAAAEwAAAAAAAAA
AAAAAIABujoAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJv
aW50ZW50Z2F0ZS5rb3BsdWdpbi9fbWV0YS5sdWFQSwECFAMUAAAACABTOn5djTE3CTkEAAB0DQAA
VQAAAAAAAAAAAAAAgAGpOwAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJp
YWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2RldmljZV9wcm9maWxlLmx1YVBLAQIUAxQAAAAI
AFM6fl1Jx1xzegQAAIoIAABUAAAAAAAAAAAAAACAAVVAAABDT1BZX1RPX0tJTkRMRV9ST09UL0do
b3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vZ2VzdHVyZV9ndWlk
ZS5sdWFQSwECFAMUAAAACABTOn5d03+8K7IEAAD7CwAAVgAAAAAAAAAAAAAAgAFBRQAAQ09QWV9U
T19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1
Z2luL2dlc3R1cmVfcHJvZmlsZS5sdWFQSwECFAMUAAAACABTOn5didUqvsAjAACQfwAAVAAAAAAA
AAAAAAAAgAFnSgAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNw
cm9pbnRlbnRnYXRlLmtvcGx1Z2luL2dsb2JhbF9zaGllbGQubHVhUEsBAhQDFAAAAAgAUzp+Xctg
4f3zCgAA6QwAAE4AAAAAAAAAAAAAAIABmW4AAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFy
ZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9ndWlkZS8xLnBuZ1BLAQIUAxQA
AAAIAFM6fl3IIip5hAoAAAAMAABOAAAAAAAAAAAAAACAAfh5AABDT1BZX1RPX0tJTkRMRV9ST09U
L0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vZ3VpZGUvMi5w
bmdQSwECFAMUAAAACABTOn5d5ZmPdOwQAADKEgAATgAAAAAAAAAAAAAAgAHohAAAQ09QWV9UT19L
SU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2lu
L2d1aWRlLzMucG5nUEsBAhQDFAAAAAgAUzp+XXvgKKq0EgAAvhQAAE4AAAAAAAAAAAAAAIABQJYA
AENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0
ZS5rb3BsdWdpbi9ndWlkZS80LnBuZ1BLAQIUAxQAAAAIAFM6fl2vke5NOhgAAMwaAABOAAAAAAAA
AAAAAACAAWCpAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3By
b2ludGVudGdhdGUua29wbHVnaW4vZ3VpZGUvNS5wbmdQSwECFAMUAAAACABTOn5d7huHXXIJAADE
GgAAUgAAAAAAAAAAAAAAgAEGwgAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50
VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2ludGVudF9nYXRlLmx1YVBLAQIUAxQAAAAI
AFM6fl107rTV8wEAAHECAABjAAAAAAAAAAAAAACAAejLAABDT1BZX1RPX0tJTkRMRV9ST09UL0do
b3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4va2V5cy9naG9zdGd1
YXJkLXByb2QtMjAyNi0wOC5wZW1QSwECFAMUAAAACABTOn5dDUFpVPMBAABxAgAAYQAAAAAAAAAA
AAAAgAFczgAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9p
bnRlbnRnYXRlLmtvcGx1Z2luL2tleXMvZ2hvc3RndWFyZC1yYy0yMDI2LTA4LnBlbVBLAQIUAxQA
AAAIAFM6fl3tqwE+0wAAAF0BAABTAAAAAAAAAAAAAACAAc7QAABDT1BZX1RPX0tJTkRMRV9ST09U
L0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4va2V5cy9rZXly
aW5nLmx1YVBLAQIUAxQAAAAIAFM6fl3OnyeoLQEAACkEAABVAAAAAAAAAAAAAACAARLSAABDT1BZ
X1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29w
bHVnaW4vbGljZW5zZV9jb25maWcubHVhUEsBAhQDFAAAAAgAUzp+XfE6fFK9BgAAGBMAAFUAAAAA
AAAAAAAAAIABstMAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2Rj
cHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9saWNlbnNlX2NyeXB0by5sdWFQSwECFAMUAAAACABTOn5d
Cv7HytcBAAADBAAAUwAAAAAAAAAAAAAAgAHi2gAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1
YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2xpY2Vuc2VfZ2F0ZS5sdWFQ
SwECFAMUAAAACABTOn5dvvx/LSUOAABuLwAAVgAAAAAAAAAAAAAAgAEq3QAAQ09QWV9UT19LSU5E
TEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2xp
Y2Vuc2VfbWFuYWdlci5sdWFQSwECFAMUAAAACABTOn5d3CQtO9MKAADGKQAAVgAAAAAAAAAAAAAA
gAHD6wAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRl
bnRnYXRlLmtvcGx1Z2luL2xpY2Vuc2Vfc3RvcmFnZS5sdWFQSwECFAMUAAAACABTOn5d/ig3kYMa
AABdVwAASwAAAAAAAAAAAAAAgAEK9wAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50
ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL21haW4ubHVhUEsBAhQDFAAAAAgAUzp+
XTkoWEITDQAA9C0AAFUAAAAAAAAAAAAAAIAB9hEBAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RH
dWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9vbmxpbmVfbGljZW5zZS5s
dWFQSwECFAMUAAAACABTOn5duxfoSy4XAADqOwAAUwAAAAAAAAAAAAAAgAF8HwEAQ09QWV9UT19L
SU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2lu
L3NtYXJ0X3VwZGF0ZS5sdWFQSwECFAMUAAAACABTOn5dSJmhXQgAAAAGAAAAVQAAAAAAAAAAAAAA
gAEbNwEAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRl
bnRnYXRlLmtvcGx1Z2luL3VwZGF0ZS12ZXJzaW9uLnR4dFBLAQIUAxQAAAAIAFM6fl1Fw+UO9wgA
AP4SAAANAAAAAAAAAAAAAACAAZY3AQBSRUFETUVfVkkudHh0UEsFBgAAAAAmACYAThIAALhAAQAA
AA==
