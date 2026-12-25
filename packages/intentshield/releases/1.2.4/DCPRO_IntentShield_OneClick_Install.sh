#!/bin/sh
# DCPRO IntentShield 1.2.4 Stable - network OneClick.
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
line 2 '1.2.4 Stable'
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
    if run_busy "$fo_out.part" curl -fLSs --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time "$fo_limit" --retry 2 --retry-delay 2 -A 'DCPRO-IntentShield/1.2.4' -H "Accept: $fo_accept" "$fo_url" -o "$fo_out.part" && [ -s "$fo_out.part" ]; then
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
    grep -Fq '# DCPRO IntentShield 1.2.4 Stable - network OneClick.' "$path" || return 1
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
    echo "SKIP: automatic KOReader launch disabled in 1.2.4 Stable."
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
kWYJx+rh5ZCD5o6X6bkHVXAoRARflgFYBVyWzW3d98t0WsT8kDH5A1BLAwQUAAAACAAAAJldEdrZ
1ncAAACUAAAASgAAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29s
cy9JbnRlbnRTaGllbGRfQk9PVF9QUk9CRS50b29sLc1LDsIwDATQfU5h1DX1MSo2LBAXcBujREqc
YjuquD3hs56ZN9MJ1yxoKUxwbaCtOTxyYXuZc4VDs7PNcGOKsHVVlk+u9SBlIIlQqMuWWGFXVn72
bN9F+LOAVRy74ZKa+dJJ40V8KHfNVHAdf+cfMY/yrm3l8AZQSwMEFAAAAAgAAACZXaW3n29tAQAA
owIAAFAAAABDT1BZX1RPX0tJTkRMRV9ST09ULy5kY3Byb19pbnRlbnRzaGllbGQvdG9vbHMvSW50
ZW50U2hpZWxkX0RJU0FCTEVfQVVUT0JPT1QudG9vbI1S32vCMBB+z19xy4ZuDzXbHicKiqWriIJ2
MBhDYnOuwTYpSeom+McvVfwBk21HXvLdl+++u8v1FVtIxWxGLDoIsCLTySTpsEI5VllSrIQ0EJRA
b2qcRZm2Lqq4EfMplto4y2LlULmIO6QEvzCFbvc/ZLbQ2gVSWcfzvJXrDwqP3cYDcbpKs0O5QTzr
9UfhPB4n4TiZPcfhaDDv+wy9zIh6SUiJKSBYHgjh+A+FS4RoNOn3RpQMOwxdyqrSuzSOibQ02nuu
e7CZxFwEdRetVKslkUt485q3UkBQ3VHowD28Q6Ph0Z2bId1f06KEwO6BH4Pazycxkue/VqM7JV0U
XPlya/DrMj4HXSZwzVSV521wGSoCPryzQ958nuF1OMNLaB7T+kxhtw/YbuGpCeFrnBzfHOY7pO2T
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
x5B+8wEAAHECAABIAAAAQ09QWV9UT19LSU5ETEVfUk9PVC8uZGNwcm9faW50ZW50c2hpZWxkL3Rv
b2xzL0ludGVudFNoaWVsZF9VUERBVEVfUkMucHViZZK5cqNAAAVzvsI55UICSYhggwEGGE6JGzIO
gzDHcCP4+rU33Y5e9Uv78/MHHsrI/Hh4vI6EDw1Gv+6TMBDi8Tcw+bIeXnUlc9uJB08oAWAJILqD
378qtZ8NQWOsHh6xjXTHXRTX80amIBJLHdMBDzJ1VWLQFHVF62r15BWs9VIfu1AxI9+pk+xxz2cR
7Zh8fZdBaqKwEie4U4Rw42KsTAHTyrrtPpxOSjbI8puzJXeJptKi3oV0o/3NUS25XxbfGQFebhzb
3mfma5OIPKS35FwXMTqKTnvtNtxU7J9KvxJr1YVSf+yzdn3lXlZX4+URH/gt7rekQSuZCbW1EAHM
Y3EJW5M9ibQAkBn16modh1HbglG+7cd7FLIb2+KI64J+JM9bc5a+63lmVESG4Uhwh8xunda3b/1i
XvNkJGcVMvnadbfJo/xCevIGbMNyiUw9emlnXV45Za+s1Pti1Xe8EfsauI51vxkkPeVAEyfSpg99
LgoePTE9LsJ5gMoy8CiV3IYzrrm9BGyTTiuHjLxtOoI7ZcMFmn5wcJc0Z+Orq6Z6URSDdp73qfly
6x4XaW2cUpsew41GncRSURqcT1ddEqWY8FaU4Tm6lPleNkz1krQjFq25ycRdWxvPepD3SZKp6EJp
DCgNHgD4h/iXEDTF/6r6C1BLAwQUAAAACAAAAJldpnBVC4QAAACwAAAAOQAAAENPUFlfVE9fS0lO
RExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL0JPT1RfU0hBMjU2U1VNUxXN2w2DMAwAwP9O
wQIgP2MyTnBsgYSgKnT/0gXuhLR2oJpWipF5N2XoUq00xM4R7kqyKHiLWhHBBEGCKqYU02UYlvO8
x719D1+na30RtFnhUQkjugkzZqZlmHMtMznSDGnaWUOgSFiNfNgCzEW5DUP39+cct+OO477WLfY+
/o/JzyNfP1BLAwQUAAAACAAAAJldwPHH+E4EAAB/BwAANAAAAENPUFlfVE9fS0lORExFX1JPT1Qv
R2hvc3RHdWFyZEludGVudFRyaWFsL1NIQTI1NlNVTVNllVtuWzkQRP+9Cm0gDptkP7gao0l2O8LY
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
O+akSeVw3oOq/Aehe7IcwW976z01X5/U7L0sKU/sMpSgk6FIHiUBe1qH1Utex1iejfi9OOWgaWZk
Bm1mj8w47P8PoFTZsgbnXeLx3EKBMmGhitfipLA+r6pChPJvUEsDBBQAAAAIAAAAmV0XeyIe+AAA
AK8BAABGAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm8t
aW50ZW50c2hpZWxkLWJvb3QuY29uZpWQwW7CMBBE7/mKaYoQqAqGI0U9tRXqiar0VMTBxJvaqmNH
9oakEh9fk/QH8MWzHvvNyPd47RsKpibH0j7inHT1C1lyKy0iy8BtAzonG94hzd/EqEyoOxlokSmK
ZTANm2TmL8/vHzu8OU6399qQVekNFVF7xhe53R5Wtq7UFPJsQF+RgyCFKsiaOh9+spGYIS3ztBz2
ThtLOCCfmByFZayXOGI6TUd3KCqI2rFoo9hqH3nbyqDGFp/BSCtO3nMxRi+ixnED5QfsGDGZzczD
aj7fIFqiBqvBU6n6IA63B+ByAfWGMbannkqIk3EimTeRrmNGTuH/T/4AUEsDBBQAAAAIAAAAmV38
A1AqhQAAALIAAABMAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwv
ZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL19tZXRhLmx1YTWMwQrCMBBE7/2KpWcpKF49WRBPSvsF
m2Q1C3ET0q0g4r8bI5nDHGbmTSZds8C7gyLBB8EBemdTjixKondU6je1va0htMV4vE4XONfJ7JmC
g+2wG/YwK5rQCEeLzZyUo/ygU4gGA6CtwfLHUBywOEpUTBQyoaPcWvOCMVofWf365HL76b5QSwME
FAAAAAgAAACZXY0xNwk4BAAAdA0AAFUAAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJ
bnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vZGV2aWNlX3Byb2ZpbGUubHVhnVZt
b9s2EP7uX8EvQyVMNuTamYukHJCsw1oM7oYtQz8EQcBIJ5urQhok5SwwnN++o0RKlC032RxAEd+e
e+7uuaPGY/IBtjwDwspSPpZcG8JETjIpNKgtM3wL5E8hH8dGjq+fNjC+IixnGwNqQj5LAtsctoSL
vyEzXIrJqJQZK8mS7vaj5eRB5lBquvuVi7yEK6Z5NqO7H9I0eZem+ySYntPdNF28Tabz+bvewtnA
wu9sA+rLmhvoHduPikrUNMhysmUlz6O89i0eEfw1zHLqad00i83o9sKta+qmdaYARH1SgamUIHkd
Gd08z1dg/pCGWXNLRIhiStNu6QvPzdrO5TfT2276I/DV2jTzb29HIPKQs4DHX5iByD6ShkZSMG36
/JnGzJho2I3Y+7GiFsVCRpZCYu0FYLwg4bln+ibM0RsiFRHS+D1cbCozNDfRKI27jZJGZrIkZg3C
R2tFrHfW1nhcK4hUGjQximVfuViRTx8wkproUpompFfXn++uf/vrp4/nqV0ouEA3FJTANEw80LVi
QpfoGZGifCLy3qoUar0alhl9QQRsQaEiC3wyog1ThhRKPuAWqXIENaAnQUAv6S6TCugq4TlKdZ8I
+MdYVjRNNFrPDORU8DJxVGjBSo3p4TpjKncjIdUDK93ARpmuJvZfco9GvoLbtq/Ntgm/PFegwdjY
RE1W7A9tFhPLqFmNMKP1VMPODTqObiJk6qZ6fN1cj3Vt0icpYFUA5JFJzNMmyVAcCZZSRw+F0zCo
PW4y3gRSVoZ25IdAHAkfk3azn7nw2kGolpgzikC+wCwepbPGdg/RqApakN3+EKPeWzLX4sz7bvzf
oNpz1BzBu/O9UjhmUnszC7w5W9QDjBKl42l9ut3vpH+J0n5EUWsmgGzwUZ4Tl0+7n7CHe76qZKV9
MSREP3KTrUmBlVtUSAWwEtiD13/oTijFizDDh4FoT77k0XwRRNXr7oUE1SDTMMmz9DgWuLGOUxoY
8GK3Bgh2RfCbGrRwzwlaPS5B1z/tcg+0VlQXg8ildWa7pnufB++L+DU0TijlRETep9YAvnw3fe4F
5zXRD33CVnODMLfUdpNja+FW34h+nE3/h0Gvvs5iD/Sw2fVG30+PoLBIlthOkAjDHoJVElw2eCPU
U5v1E95w2K5ckZCVktWGcN3Vz+Rlb085e9rDsCnOkvki6fnta66/62zR772HGmzB2+7fAx3E9Jb9
kQ7dVc1LIo4H5dfDfG51c8ygdyH0vAnth41+uAMcVfTJpAU9Ugz0um+r07bOu8Tm3Apow7jSkQ9y
THJ5KsR44GROx9N40NY3rtEU/15zgw5qb9BfNPOyroYoDHbDV7Lqt1QP4GYvDz+Hjayy9c9bEMZ9
x7fiicNzUaCYyEumFewsju0gOpY1XlCdrE/36c5hCxN+NNPDj+b2Dji4wuLaM0d3OfoXUEsDBBQA
AAAIAAAAmV1Jx1xzegQAAIoIAABUAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50
ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2dlc3R1cmVfZ3VpZGUubHVhhVXPb9s2
FL7nr3hQL3LqyHVaDJszFUiaoDUWpMPirgOywKAlWuIika5EOSkCAwNy2KnAgu5S7LAEwTBkRdBh
3WX2YQcF/T+0v2SPpGQrW4v5IIt8v77v4+PTygp8ntCUckkkExwEj553gNMxTYDxb6gnAd+5TEEk
4IWEBxRGiZBoUO4phlFnKRIeieBJ103os4wl1LYy1spYTDgJaGI1SodNOmYeXTj5ej03b2RSCr7J
SCSCG5kOmR9Q2Rpou6/t86BujCWeaof3xTBlNu/zkEQI6fp0kAUObjM+FHa7ae1aDScVWeLRTpoN
7NVGJybSC23LdpZbjXnww4z51D2elMsRpk/d4yU4traL6ZUEmaBGVhOsL7NidiqBB7jG3fycwfVp
MTuB1GzoJyumf43WYGx8R2ExvajcnmXkOUTFFONstfPCK7PoeOPacKxJU9VeJzDOzyCmPKvV9vMz
BrKYvYY4vxyB/+63YvYjgyj/lYPNA6HM7dY9k7dR1o2L2U+wTprq5WcPEeCzCQMhDmKSHOgyQciw
F/IpcISfgSQDjM0vYKAUcKCqrjFrDAErZm9ISbpWRuGtKPQSYrBen6L3Ca/xwFqXApJi9pIBR+II
S2phlL8D24qP5oCdW8yuiFmUBqNUB4H/WRZ/4TnwiDAItR64eaTK8KCjxfDUghmsDjwopr9gm+fn
Xgjj6xOuOF5wrUIdrOHvIdeKzoMQC3Ej4n/aQYXfIKLdWjyfIlld0dPh/9LSKKcAvuLgEx4aYA58
FuZ/YFoMmp7H6PbunMMBHtJuyGjkl+dS6VxM30hNQ8C4mH2nweVnArpc4kUvQ+7DJtLDnAtH3PsK
y2ngV3xRNP+dA14CmSUUZCjyc2yBHcWEB4j0JVfgX+uWZXgea7CeSQFf0DSLKQa/xRjFSmM0/a5U
n11mgPuv4MnuRgc2u7vrG9tb/e5Ob2un93C9t6UlvLm9+6i7tb3Z33j8uKe5TpaGGTdjSl9aJw3F
oc24T48aS7C4vq6+w3vasL8GbAhcSG1BaJRDQpEaB8r9Kir1Ekq5a8aZY1aVDWeNDF0cHaEzjIRI
bGPu4KR5qkx2Y/mO89HHcwQhZUEo6wE6w/Jq6+4CJfPc2pzrcHp4PGQRTlKcZI5jBYpey3IczQE3
nJGaQQaKfjbLMuaviQT7Q+FlKRlgFplkdFLVMuO1Ws0VjMWY2pweyb4SBpHhtO94kUipbSLUlpKu
cjHaoZPa6THvwK5y2Y36eSxyKoUbRuaa1ok4VNNW5dbs7rfLUxGHe7fwcbu97x5LTOLiBNEXGq8b
BkYD4h24tZqagU6x0tZlJqbMexJdf5+/VQJ+MA1nkUmxwPXpLd1GHwanR/3/Qbt9A5pR1q1/F/XZ
Sybx2KyH5aXTakLt+FUrGDi4gL+//UEZ1XqvvY87X/NqubqPIwF/OmGfRCzgruXhFMCPtmmf/pB4
UiTuHeeTe02fpTFLTdMMSZRSE90nvk/9vvnK4scQ23XSNB9rXKEME9QJO0Gfd9UtimB5szT+pX8A
UEsDBBQAAAAIAAAAmV3Tf7wrsgQAAPsLAABWAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1
YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2dlc3R1cmVfcHJvZmlsZS5s
dWGFVlFv2zYQfs+vIAIMsgNZUZK6zdzIwJq0Q7BuMZYAA/Zi0NLZYiOTKklZFoL0t+9ImbYka6kf
DPHI+/gdv7sjRyPyN9AEJFmB0oUEkkuxZBlMiIQY2AYUETyrSCzWeQYaEp/QOIYcv8g918D1Y8og
S4jSUjyDCk4yEdOMzEhEXl5PlgWPNROczAJqPwYbn5Q+SYcnBH9sSbjQZBMYeKrZIgOiU+C4OZLh
hLPMP11RDXMJ3yDGTU8J8MT61vskWz+pojXVaUAXarAJku3Qbw6rYWO1wj+IyvOL8MOlI7AJqnAa
pWdhcP2eUJ6gYRtOSxxfjt34oj1OqptodBWGZxbPGpNqGl2dJVtL30Kb3y4Mb/bbX5+/etbs6I9G
ZCZBgdwA+QSakisngfpIaJKQIh9lsNRkKSQphUwUYdygE2tNabYMHNCdKHm92FIxI8lWKQ4ziepW
xv/ZuS+E1mJNvhdUapB7jIeWyk7Og9iLynoLBGYcjzLOqFJsyTB1KKYNZGhH+YLGaRf53NKIjCrT
6Nfmee0O0dnaXiYU69RY0ee1l+cmMvqMm3mBhzCvQ416Nz8yVRd1FnwYN1Nz4ILAyB0189nAHx6n
bMKweky6z4XE1F3h1yFxETnZnmMgYfB+bLHMaHoRjMd9SHQl8LznEstDtEA2AQd9c/HOhYFI1jS9
unSmHjilKY+hA5QUFp7fXGJWh2GP325Bxw+zhJrDwVCur4+93DQHpTqejZqzvCvU0IzDHhhIVnB0
iq607u5vnzxyYsyNZiNy4DPKIRtI29588nmDvWrosv1f4A+P5F1wFWwJbLGNYXnplCnCMUysyD8e
dm0RjBspmU4xTbCEmGaYXZouAhdLvUGg02K94JRlNp10lcOgOxMI/piKckZX8EmKEmt/GEWeY+11
W4dxnqSIloElP7D/Ew7lwOvgeL5HqTccdhuPlgW0us6B7xp4cUTVGHcs6/hvBcdGkKk3idqtGgiT
PoTBsEWk5fVWlOi/ZKs/EdbE15E5E+K5yPca493yO2BBOpXvd3ItsL9OiEahRwuqsJlJWGaipOa6
WSBEfcd9xIInWhRxep4KvNEY/1YXcdBsCLs4MaSM8ZVJ3oY1EXGxNgnTNm8YlN2VzEJTWbXyfUkz
Bf5pwVWR5wIbdDJ3mK0CaormFgQr0P/gRfFFivVMKGbwhz+auiGFpqOhFahYAvAnYbLpSVKu8L5Z
t9z2SnfcDyFgyny1Spjt21v2BEdzNl8zvDz4qnuba0cA3xm5UFGOxuzndP3GCt9kgEmfl21krga/
ikx38cso9NMofG09PBr79THdT89BSiFbChh3pNjnJgqtWALzHDl2IxTPvrnM25G9paDfWWPOxTd1
3QpEPPcRMTvNzXEf07dClju5tKmEQ3oYc+DmsIejUJ5L3/3cBB9ZcTrwfnn0hn17czE3y06bD55b
CXcuVLUQW4IN1z1R8HVSa4uPEPTDN4a2b8+jWm2+MBADVGQ5WTzTz172w1dLmmUNB3PqmFv4yCoy
3RGhP539o2l/fwZ+Hatl0ZKj3qbvWA4w/yNMTe1HZCT+CUACMfag5pu40fb907o54sX5vcCHJS6z
3XO3ZHbyH1BLAwQUAAAACAAAAJld97za2fwjAACQfwAAVAAAAENPUFlfVE9fS0lORExFX1JPT1Qv
R2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9nbG9iYWxfc2hp
ZWxkLmx1YbV9yXIcx5LgXV+Rh6ZllZRIAKQovQGYbAMJkIIJBGgoUDINHy0tqzKqkI2szFIuWJpN
Xvow5znOaaytj/MBY/Z07PkR/cm4eywZWxXAJz0aCVbF6uHh4eHhG7a2guOqY1U3uSxYmQe78U6w
KOtpVgbZrCvqKlhkHYuD0zpg1zm7DorqXxhVbC+abBp/VdYzaPvuOEiChv3aFw0bhX2x3RfLrMoW
rAnHoskhuy5mTG+WU4lqcHQNYFjDMCxTLV6zemk1WEAR65o71eaiWDKrTQdFqv7FoVU7LfJC1Zbz
Vq8ui2m7DT+u6oZlOWu2oH5oWy9gfUZzKlENmrrukpxN+0W8YF1RzevRbhROwnHc1n0zY3ttPx09
Hu8ts252OQpH8dfb42GtgPYkr+dFyUY4UByHBW1UShtS9pmF2dZqzbGbrhoqNTq85WVWhwVru77x
9ziBoarW7lHyUheiSfJxwapkJ0IaumbJPCtbFonmiRjskwT/eJKE28uq2+7bbfhy8OLkKD0+vTg6
vXh9cHEUimYH7y7OhnZHp1qzyQ/HRyeH6euTsxcHJ7L9+dHbs/OLocfry7rtXvdZk6fnbFU3XbvN
KR8xLTvN+4pTPbst2q4drcawu4CVCikjzrquKaZ9x7Dic1IVZcCq/KutreDHs3MiEDgeq75DXAQw
XNkGRMAH+b/0bfdDXV8FUzYHWgqKroWml8W06FgedHU/uwwusyovWRPboNCQx7LxaPxVAH8EVHzr
Y2oSQH+jIE6zaZuy61SMTBB/hRBbM8zqqoOdOluxaoR7yaco5kFVd3T+g+6SVXJO2kxauGhF21/k
LQFQsdtuJEvGRseu6Yd+gIYgjRALwSormnbEO80QO1BFYMRtWQOi4OvHT+Mgr3GyNp55B1UD61B+
JbbnRdYWs2+Duirv4gB3ags/Co72a8+agrX7APo17CCytSi4aQDZEQzWsg4BaFgN2FH7HLbBPI9x
6ItL2M161pVB1S+nrGmDHrBzUlT9bXBw/iZIj89eBmV2V8N+wNTIPIO+uqrqmyrgR3S7ypZsG5cq
29n701bZqr2su9d1nRe3I7U9YrOXdc7Kz0n4Y4HbzNcaGkiCfY/Cvmr7FRI+y1PqEiqc8fnqq2g+
L5IVUu5IMLUohKJwvC+pAUjYGRhapMuibYtqMQzJR4GqeJazefT+PXCvAHE4Ampru2B2mTXB16us
u8TlRwFWz8ts0UZBHMc4IRTMyrplI6rKRRHhWhRFgMm2WFRwhMq6WhAjBiYmRvjwYawtTiETGo2q
JprewTFWp3vn9i87/M83VPH1d0+fPvnum53bb59CUdVYmNIGy/IRwEZ1Qz0uKcG1V+xmFOJS3+8+
/suHcGgH6MT6lzFfD6wF4fougmbjCLuPn+0g3WGjFrhOtRhRKWzzgqhgq2udPVZQDpBkAxiAsyeP
0+79dx9wP3n11F99D5iAlp1vvv0+evztOMoQ0PvhWGa3EZJ40tX8nIyy948/jCPt684HTmbZ+90P
nxNaPfR6Jj88f7KLn3AQXoafnkPFA2avEmj3za5c9a276n/+EEbVN7sKMXfrm6ixbwHk5On3+8Ed
/3Av1nayaIQjfA14u9U2eGPDu00Nh32Y3rcPANQU4PycEKeBAacDnqewF5+Th+ES2Hry8dM+MfAC
rnjsxVnz7fviGxzyjv7HcXnJs61d37j7Q5/niYAdBn9ffBiIhFePDQavMfmPRFL4I0Kw4N8namKd
1rrXLh2EGUgpr611ISsCaQF48jbdnkL2jONCR6EtBkAnfsmpRho/BW7H8mieC5YqucZIsR2+p8QV
caSI2BCtdhzA3XKWnh+enZ788m9n6enZ6YuTs5c/GtMAPHwOunnnuUSj0WiAZwFous7KnikWnyF0
QPMOfBwwzn6hBUHkjIpXf83FDhpWbOGcI9y9J7LltFj0dd+mQvLnVECtEz6Cvsf6Ruqf7Yseu0d8
SgQlrK9CpL1Q3pppX2XXWVFm0xLkPCERHKCItwKJtOhwwK16vjVvgMEGgIitfhWsyh7kmYBEc2C+
QJglC65YU7FSXcdB0UrZn8bs6iCbAghwL2RB22XQY5U1LYh0wSmJFg1DUQegDLhcLAUvBDebzdiq
Q6RBs1kNze8Cgij+St02k70pWxTVuagfSUD41rSsnMeiL4CcoGS0z0uBSHIsgm3YN9rdpfI4m6Uk
nyRyfC44ii1Xq6f9Nbvx4ygakPTG+YQ4oYOwp9qQkAjswwHqPfb5AEdanX38p6Gia7LZlUJFFk2j
mRKMsgROAhLDNEmeDIBa6INFje2F0woGNNEOpP2Kv2CMwhwx5BY3rGRZy2SNIFJNWgbYdhVsT3bU
oZklkgmaM3MBFwbjbXadNgSIIwbzmZ7Imb793uQMnlWPZs8F1mbPkiccxtmjXQBrzD8jmUpCkMTg
DkPPIg9tcJIyHw9rgH1qAYsrf+7Bjlr5vg0LHlkczIXv8zr4iOac5h+SmcmE1EZsuTsh9/4fDZK4
QA00OqfjTtG5LgYLEPPEIDLc2dH9wPJXiyo3Fj08/pw1jIkmjEelBIPkOHNDVdE6svI+Q4WcV9+k
XTG7ahNUA8XwdXgsmWOumnrKYe7uVmxEzbs6XSKwocRjSA2GupEaf8sz2vjZ46c7G0D0dEnUgNoi
kDdGN5d3fIskpxwZ+MNSOo6EcPjCGSmiDr9wqnKxaB4rhbOkbmNUko3kO+9my9rFsl7g4Dvj58lT
H6VCPa6Fc8I9+DYKz49env10dP5L+tNjEFbn8CrOI5Cmulo8Z2CF4zgOpYpIr6LVDfQkl8fPCYrC
iNfx2CcR8me/zlsIUFQnJEJPhlI96nxG+CPihREfcn9oHfO7zEHhMObaSxUL9YvhQXet3iFn7V01
S0mdmFtDoQIhbfoq2RkgQTECMJXmTVaYIwkdk6jxapL8O4bLmBcsT0EeAgbB326wRy5CDH0Ucj6f
homVQMUsfwM3f5c13XAo8dv9x1A/VNpxHA75Fh/Wlg3X6LvaWcNYdfajT5fWxiCJFvmIfxv7unft
iOk8tUsYHR+5KFpKhyvgrxgT/u75Ltt9TGsG6fIynpd13UBz/swdCr7eZd+N9RtSSFziXR9Nh1cS
iFqMbucu7q5T+Ky9q7u41yvxi3hm89vWgC3DSb+ZGiIXCLaHRbao4HAWM5CJG2Sbs6Iss+ZuD0aZ
92W5rYnYsKd1ky2Y0G4Fy77tiGflRUv186Ls6JAYkm2u5niV9WWHj5O2rjTJFkg0ncMccCKIygb8
z8VlBnVSFEPttiazzvkqxTOHv2ui+YBdXsHV9/FN1lRRaFhFTs5ep68O3p1chJGEy7pv8QCVRcXM
6wbh0HetvoquxeNL1cdc1ai+RzgMMMa/VqbaDbk9fLrWxFkbZyENJbAUjtdJznh8m9yD4awF1kKl
Cf/PYhBcz45cXO97H/J4r7WYwx6Trl6tmAmS/Sa1rq3jal4nuh3npsgXrNtGM8uStS1QoKbHene8
B5fozQh77QH//4j8MjHg3Aumv//tP+vg+vff/kfw//7nf/1nkP/+2/8BOWik1gu7Mo6DH4vff/v3
JbC6DP79/rf/gCbd5X/9RxFc1r//7f/OgqvL33/73wUM8ftv/wvqSmhSKMUxXHjIKuq+S/7yaSwv
KgcpTXZzdlPZ2n7B0vFpWYpHv67vT8R1ld2kawwCljVC63AJX+VxP4NNu2ky2JGmBZZ0F0zxTdrB
DQKTTu9g2BposME3Mjyn4uAMden4cJ31TYM2PNE5mGXcfBgI01JrnHixkHfHCIohpNZNAQNnZfLu
OOa2i2MEnwyEBpOVDVEt6r8tfFKiAI9KxOdE0dkyYob6cxKLtzoicxLL9olcIxZ7wDQbELAMb4SO
tBBUyEQnGCysq9ccRQL6STwFWK+A16lPqL60XpMaaUhMDPAb8o/CqPwgGKVcjvh/37sUHV/2PY/G
FYA8YHN45yOPlxwJ1StQgor9nKGohIRRzwOQezsmruEOaYNUV8i+uAHMvhf4MJN+uYT7RjCIiNRu
ujyMBca+WxpAWjs22lug0TV8hNfJP4VRmE7evXlzcP5L3N12oXGpsyW8+rEfnPq4W65C48Ypaq62
w2ZReBMa0Mw3gAJXwI3UBwrWP4+IKlCMm2Xd6KPa29AyzT+Ovw0mnIKiodEbtOXsBboArRuGxlrT
oyqnhiDv5ygBh49+2Xq03HqUB49+2Hv0Zu/RJNSbnxO2zaEFi9ZbZTfczNmaLSVv4Q8HrcNLrvXy
NRcKsdbp84IfgqDK6DBKhuIZQhwXZ4TDol2hNg8ZJxGXr7OocTof9F0dnLO2XzJ8KLcttBr7+kM7
uEKxXUJiij7ICTyiWNPUjaejJt04/V7WPSAXtWRIXEvYAFh6sEB7tjAdZzNgvdnsDm6XIAw/RSQ8
6NRMEk8ezRJbBJJkCwIGHsQbrumh1kLpY2tiSBxp4UZEexSnfzomwtZLVUt4HlDVIGKh4sRbKbjI
qbGxQdHWZcbN37ByVhYgywLFwkUD2AW8zbjdnK6dDkrgGxk+g8c7jx8DP1kW5Z2yzzaSQgO85jhH
vmSKZ6L3Cl1TABtccrwO7zTupoFcC5BW3wyUY95jBCrjC/g7jLMmf+A3uX5rS5PUIk+Ga53f59Jl
I2fIU+vGsNvTEaCbZ5HHc8Zy4ubmVam1yJt6JU+mvxGfc1ayrLngMkzrXryGhpGLjacHF8c/HUW6
/TlbkVGZY8BjsgHZxLFJLPI9HUZSViBEewZEI81YYdmsHYiwY9WvUqGeGCCyoZG3p45IuS3weIcL
FMd+qIghdysipVcbobVaP2E0oi528ALO+lJHAuHHTm/Cx01GnkLO2TRZ4uOnjeLEWlgN8UJMIRsD
nvaNinXih7UkHWs6qgfxxNlCcfhg79xXDj5EzWOpDpIPauXOwjmfAUDiAdck94eQq36q11Ots3of
Ju/fg0EtZW+CUyPxL9UlGhYBhyspdV0xthKXm6Y6Ml6T3PDGX3OhrXrtmjtOrPAaA2aAV3FfstFQ
O1hj4Euim5/FSdYgMLSQ0Dyd4S2Z7Fh6P1Yl8gMSvbrkr5mhJ3N1eaQxHL7CkrRv7LbodP3CJthI
FnB8pvigsPvNWpRQrUQJfbFRQjXLuiq6ev0wol4OJL56h7rJrtjacbBSDoKf/SPc9yoyWomp3GbG
m8XcUY1W9623jdwQQZbu8XfVMgM/OTo9jDxyLmqoQXwYVJ/ZDRZJOVWVywKsFBJoKoVU1UhUSK03
CBKqSnwfOxgdYLX1RvOyby8HvZEy4w8tuJCntzC0Y85cDflFpsNjShvQeIfRmEKhE9ldh1OsiuzZ
hJIpCfuCNA9weKt5CUJdyH3tRK1UTKQzoJAFcBSjVlBySo9Ht6OnOBdPAG8XYiLeCjzBvppplqcw
k1kofWKLivTIoUZnHk2XLgGTGkU5JSBBFRV6SwT640O8Pdrg1x6Gn9+RZzbCXsDdns07PHvogdig
GnYV4bjvJi9QaJ71LAoEdAFJPFkZoWi8RUIx7FaZzdiSnunko9BXAAwjQfukz/gbPTZvWEDZBBXv
jpUNWb1QWGpsUJn22r4llcBg/1uCIJaVaT33v51hZO2e4LxeGqSerGG3+8b9JDaY3V5mfdtxYc/Z
FV8jCxLnxlkD1ze7usShXUO6GkHiMuvwPdRpSk7zHtSlQxjisxrMhz8vku2d8CFZTCBcnw+PJ+ON
mNXm1HxNFL77dpoKlb8Pj9rNKfzBY7huZlcjbon7IzPbR9C7055G6yHkwyud7B8BzuFpfjr0tNoA
nrJn4VbbVr6BINCouCpyjSXpR9g7A7pKCS8menln+HxTjGaRraQHVIuavRpPb4bmHuXaBBwXuBWV
QuvY0uKjbTfRX8qJ/VImbwOf/7O+fr81/AuWqXRzYoW6kYaK+I23E+GO0g/zxcaVChI9+sQ68xEy
Sa4ZJoQ/ifNMJbnbuJTGfvIyRnJX67jaaIzFY1uRHJyYDPKXdXzCeqYLBub6iW84EZ4lOtCi3UZI
ocfVaPTxabS7Ez3e+TR+b3PdD9FQ4rwFV8DO2au6mdBB0Qzf8vzayrvByaWFHazyVjqUbaLVQfjk
S+PHEjjMrF6C3FGQ3lab1b40zaeDu43WooTV33ja4jMFcLZg3UW9WoIs+1PR4rw/k3HM9CGBto6P
pi6nCYehZJXNrrIFi8s6g8vkfQjyd7vN46HEf30RfoBjlXC5v+EmqmrGaVNKNqhVK1GjwfsQp+pa
uG2QSzRsAZcOg7OBJgQQyGU0hnCLRHeDMrtrYyVBiqnyetaTzIJfR7j8hIbmn2I+mBWGAnLR4NCv
FXqev1JiHF1H1I1Aj64KS8OkPSvXiS9rubLhomE7PxVkXDQeKpMfj99GNFqqIog814MkK/Gy9Y4i
6lL++NgwCFqGuZ9v3AnfJyx69pRCJrxjo7Y2LYtl0a1Vq3X1FchFyiFGvsGpeN8jOcmyX3vWA4u2
XLyA7JH/XxQoQzyAs0lMi2k/83kNWWnDjioGomkO3NuENY2jx1SthpbAS7K7ZPCR4Qs0W/6jSSjN
ulRS+xppQ4BB0BI10Kfnu+tIgFygBXFFtKZ0SS9e6vdFcyS77hxvj85fucPi4xrPJxbQOXWGV25v
EVfbWoxUg0KXhCVdGKKWTzaEYo9K47Op+aC+N0hzJLg0nxPBFX14lO5dm2VBRZF4MhM8qJq6C1UN
+hfxOtH78QkPXl4cn51GAnmITPiIg4mPSj9yHd/ujt3Cu92xj8KnbNFX9onVME07loRvD14fWWYE
66QkLw7jeVmsDkHkpKUcz98UaFNj+bvjEwqfAyhyDBuiYIAbELl4OAA8uIEVwSS8CGspoGhr15mL
ayjQW+O6YNwkpn2H4wbHqkXP14zYJ0h4cufyZCt3dgX/8P57nCyIIkb0c49CjF7XXf0TDH3OyjDK
LQwKEVGg6M3R6TtlP9o05uSyvnnDqj7cONzbg9OjkzUoF2HCZOh+m1WMR4zA/ccNSRtGPTx+ebFx
HzHUkOI2hN6EM0k5YQkvn17dttcRxn274ScD0eJ06fnR5N3JBZLjSNr4LF0ekQEfG574KFfQrecN
bDGdrrSAFuts5gVRYQZiKDRMeThO6DIdEz+To5OjtRgCgekIjT5zVMLwmG+coQwu66b4V3xWwbup
a+C2igi4LFhd3oEAijeq/sKSf1CGBnBcohMeJ9HHBeoooW8Yreo2QWyTj9Rtgoc8ukvwWEc3yU50
mex8Iv8l7Sh/2khfk5fnZyfrCOyBkLU3xYr5YNvhsO0MsMFo6UPWkEv2AeX5nWQWVd10lyJ4CBjJ
JZzFgkuyCXlmZtMWmcvd+F4ceK8cVMd02jVPTNFhhdSKvz/w0/qrT2kz+e1HrTfffoaJaa1xlBwd
1egGfwd5Ziw8aN7/tflr9QHYfwAnaKPmgz+GLN2r8dTzub9xomBrxWwp5aApRok4XjGTQoMGZ1kW
ozFb85BFx5vcLKBgNP1dVbTplB55G5UVOqzSm5gcNPhihKs5wMMDarDZSI1MRVZw0Hjta8LoNdO2
0BcWtb6nNxjJ70KF9t9ED6zakUPywDnbT8SvRtxEIg/XGGpS2LBy+5HvDKBh4YES2ibNn2syNN3w
jWwHlr53XlRFe/kK8QZjGigUJpo/FndmRAdJvxIh6PujAOh5ofJROJFivleOfijNF4jFUI5P3767
iIzHqtvJxJcXdtHQ7WsqQPxiPSbpYGwV0Pmg8KZZU7ct+v5AUdUWJBeju+Ks7OnFfIOrqOrgmqtQ
Au5gLOg6loMeGJrOikbWRkQfWOH8TuxP+izB3SQGVCoNAF3QoNTMrN0Dywyt2ajhn75BemYP/vzF
vBoaoW2gWeuxnlDYg1LwdfKEzB54uqW1bJ1JJbtR3siG7eQS+ollmOxHD1CTUTHPkycihNG7cG1Y
9MBWFXvobDHqIjOK1GSVTnycvIEoWkjzOhyJQGIzTK5fKZ5vHeYN8I7HDlvVDDme5/26AFc3wOfX
PgMihauTWdKqy43MYEKjscHIvP5cSu+iY+lLiNu7eCNCyuY3h0eTX05faivM0x7+L1M4dKkwoCom
ZMZaGQfgwQt0yVIjWrXta87iJiqmcsuxZ23FF7krSa2s8KflFh7KlNW0++QwuZDO2RQ4yH21hYMk
YBOlGpbb5hxyqHM993zQ/gHnKJegI+niBEuKMGKtnsJyrpnahDZVga+6PEvwjs2R3Rg7kxGaHNNl
oqZUdM/muwfBE8tnn4DholaksOb+ta5Y3Syu3czSLJUSOrijoMcWYxyFTYYEK9oCXlxib7nYhtaJ
n4u8uxyNI6fiB1YsLk2bRgs/WHKzvbvz/WMOCKWOwlR0QcHTCQCVjPWMHgqT5KNjfNM0X5I1yapn
yVNXlckpJYY54Qk4Cl+enV4cvLyIHuXRo5Z+wt94dy5/POGfwgh1ZvBD+MjAq7FvyJ8ZPq5qeNVj
ZX6LP+7gB8yS4cLh4zK7bTu2GjtcmaK/4sGWZFihFcmOrALpjTDYBw0C901i0pdWIsjLuMf8VQYV
C8uBBjkvuN0RH+7kh9tdWbK7LqnKoAQx3uS34+fJ46/NV7qnN1xhnfWWB2b7tTmS0Q8YJbwp0E+P
ASGuWACTsz3y9uNJp3BIUr5wnQxmNGMY98LtVzLocQh7MRU0gHIcYAgH1eF6uvM1Eb/C1zM4Bt8q
XPFvXs2KpaWa0wpSvoIUV2B5X8s/fsWFUOHfXN7ZsAu159AgkTo8XjS6juD8jznxYXWIWjKu2Aud
2WBAe0//m44CG0FGJZKdpiGTRYTdzTiyjvjb87NXxydH4ojf7iTw4Y5+3u7SZ/pZsS6hMy+PboKH
X5x7kToTjh6smfRJFeI8Ip0VaaxIK0U6qesYhtJYwD2qJBQ3RBiyFgdqWinF/F69nIaiDQNwKUPo
4xF+obH0DqkIuPGT8Y7cpg0Tcr325uEpccT6QSjHkNA3OnovdZM5/s1oXxdG/kjzAIjI/A50YVrp
PSZBQ2aU7R7s4cZTY4Zvh7C4GSocKcATu8pxQmcKMxB0rbLCnIf0HTwMRpiT9qVfz5Dc0F2N4Tlk
jii8twJsQwl+mnoBI7Z2dkHhcJUTlzBdvgZ/GnEDybYb5jNjqDCZhA71ZsudZ1Spd+IOVNpVpaWq
ctV7IvGmDJAxYm2lS8ORGXPrD63x6KPWNlQqc38LqZW+JyY2Co1lqgSmB2+Pna2ryzwxE4vmM9jm
lBsnUJJNYRsy5Q4P7XncSpnHFIMiYlTkV6ER4HmGUyK+0AnGn7fx8iovgDWsz+AaKqfnoTnP+2oI
kB1bJrw4jsNtM/7x0fJRnj764dEbjH3UOpHbMvaELiKzLAbp6VGg8n1wc4k+2jJjLGWEw1i9hCIO
jHFg6soaz0a1yBknHlEizJQCXqMw0zMC8MRvhNi54V8tZLzB+XpOm0Fe3VoGp83vgw05RR6WncSM
MBERSbL0Btl2Xi9SslVrmUzINX0uWmkxkWIWM75WXAJWDgREjJECQQZ0bAgF0VKlaSosfWnCzGAt
1/H91OM/nVjQfdOjTPwvB8tuFHrUy0UWyGDwHcukL78TGq3YlQdnuzFDW2xNrxpfZoYIOc5C0Z68
VHliO4JHJXjit+fDwnSkg2dieno+MK2OlbPti9Pt/OEkb+YEmAtpxy4U6Z70CBUunl8cnF9Eepw3
hXljPhtgyxFnFBG3Nq2N8Earn3xfmomUOInxPEsaOW6KWx67JrdB0jAEaUNjs+a6G9RAacSuHWPn
xBCoPH5Tk1jaAqMJDuA4mE50oyW0deyV0GXiKqYn0v1URYq4SUZR6bRvYUA/yCrRhhWuqyrxbCSb
EnDYikS6wI3uzh2v5DwrfYbjO0wHU099OSjeHVmwDfSGxtl8SHiz47TtSTO2MauZlDXRj3vNu58O
uYHLWd8MGbm0UTgSMTPV5yEDk5s5eEgn/Gj3s0ouKBNYUvovv3+Vle2SklwOKm5VaIO11jndzenp
z0o5zKSxjndvI7qhU36OqGXreUd5+qkUX5jbFJ+xLFumKs9XWXNnAkp5OhRL1FgPLP8MvgysTg44
V9H4sJgZEf5F/p5uRID2VsNs8kbMzBfHvvw5Rut7wlw2TfLnBKtoLM8XgeJC8Gcb4MUA9xvfHR7w
UBuRmOGPmD11fmQLOBhs9iU82Alv/BJUq3UbIpZTImXZIfBKTMrrzWgTcyP+TvPS5/vNSxJ2I1bf
S3R/Uti6b4We/Jb66m1NOVndpLbGeORId52bLff1gv5Za+jVfOVA9zXo+fng4uUPh2evIw4LcGR8
QQ3JFiWAWuAxORqapiy/AZlEQ1qLK/SZa8SW5mtNQmCUbiYmO+GdDKcaXOX2BynPTYXnhjR/Wf47
6m89/sTvH2gTKwcly/nwS/57S5btek87Pix3s1u2rqBoRik95guQcffG1abXaPFXdjiVdrf9HSFV
ZmC0Ce79oNJW0rPhuZ5xmScg0EDmoaiJda1qYIg8d+t4ngRr34JJ6mKHWZ20nir7mK7I5YpSPbZL
6U6HQDmfGld/y9uPIV8cmIFrMUeoxQQKtbVgAVeDq6KWAUMfgQZO1UAaON6wr7rioeD+lQ4GY7VU
XI0bBSR+VwrGlo/crAPa6pU4pbJDWAzWEdQ0BnjFfFGG+kz3Rhqao3kue4u4/lj8sxjzHyIHDih7
YKCpg7EvjKzUEhd4LSsVd+xoHJ8/He9aDCuNp5IlOa3vexXKs+QXTs1wR81Y7UmgotbhMfLgH5Oj
PI0U/QzcmPGkC5Rb4QC5AbqBCaNtUc0pvJmEbZUzYd7US/zFDv1sxtp23pcBaocwKlIlGiOywXMm
fisRV4o0PJJpVcNId4F4djXSmQbOJ9rkOrpknV/9hKf3BC6iZSsMUfAhUdc4lnr8sekXy+1Gu093
dgyXtytHrzxoxYlNiKWSYprUzUqjzyMq5vfkPJrvUUbD0cb8ggBhBIBHIsPtfI//mhHNycfD9RC8
A56EzcyJKk4q/na4wataP74GD9PYhFGueIVam1Gt5eKyGYlVJjfb5JpE+WbSaX0OAa74rXpxvJ3P
KLvfAm0dq6aOr2qeazVc29f+xXivfzibXLx+d3B+mP73o9P0xdnZhZsiC5FKJ+4noQoYObo/E/Fr
UglsyLVKR+ghJj9+1rg3gaD58OT45dHp5Cg9P3r1bnJ06Fj8LI2WmhrTCdbVFvEdygc4ZV0mLHnt
Ho2/zMhpo7yTnhk84x+6FmXBFMN9kCeiUSvWVoPjJJsS+5mnTfBWEMA7EEnXsHqCDXfzO3p97ESI
DSxcn8OO83dcBo2zOUHAvisGSL21QjQpbNKj8/OzczM1pRCU1yF6zchUJwdXOSPQh1YtNuSa7fTs
dP/w6CfY5/TF0cVB+t3OZB+PMkVzvTlKz1694v4HQ3Oj+jQkmpQr8BEKR/54bGZSFrdv4hMlieTF
leCeCFOg0rUBX3BULHnLdxLNSGRHiFuXIIdainQMrUyR89g6WIRDdJJNT47fHF/si99ZyO+5JQUN
OhIM5oHnGUh5hsAq+LnYelXw5EckS8LJqVh3UzdXIohfPzpQAycCvWas3y/YF9ui1/bwK2M1nFNH
Zd2Gb3HRvqyril7KHiO3WuTp0cXPZ+c/pgdvj9N3pwc/HRyfIGt80GKlq+cVPrj5VAJuCwBckQHu
bHiqqq4WYD8fHF+kPx+/Ol478Rwm7jvFMvTfxbiN5Va6YQ0/WBs3fXVcTfrp26ZGUcXvJ0Ati3Zo
dlhXbEM+z4F4iHC+AKvuC9gg0mQt4QpfzYFN4cR00mXGpCF/mt7bEnrg8AlE+rATrU0xjydXce9I
pICNuBinrjNspF/pBqw8JlWKjKYGhgZHrYtMLmtUizKq93Azu5gDNdYSypt3h9x0QIVlFYGSZ9L6
MVAonJujc47q9BVsscVTcZg1cRyS3SXwT3enqMuyFZZ+S8TFKk+iBjnQ52Qd89QOKsoUuFVAwvpW
2+SNpODYCkRn9wVko+Pt2ckJvyRdnyn5i3355UukY72QBPDARsl3lNKh1LMr+eZAV11MAC5S6M8y
AIv/FtqmXadyo8AiWJYLOkc3/bRC/aEbr0y+f2rtOj9eJ2c/78scLfyJgr/SllsQnQeY+dDaxcNR
+pbtXYFJL/rLHpB0zmhf+K+MI5TwpFOzy6LE+IpW+KOjAxvHIFzlcAfxnDIFj1jo29ihK+MqVU9S
8+4eRC3fxWzbq/xIsIQKQ9/yp8kUsoD6SyD8p8XTbtCL2WpBD0/09TfDEzzme9VJylMk864NQvYI
KK5QSkb9jeHDy+xuykxMD9Drx309jkSrAUOuqOvuz9+nd8N/Ao7JV/8fUEsDBBQAAAAIAAAAmV3L
YOH98woAAOkMAABOAAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwv
ZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2d1aWRlLzEucG5nvZd7OBP6H8fVSReS03FLivPLoprL
r3JJwlGhVVJJikYXMTGTzcSMWkf9kDAnO6G5JcTGGDNsTjdawybTaprlljFz2ZrLmB2dS+ecX+f0
/P76ff/6PN/v9/35PJ/383xez/ebePSIm4baejUVFRUN0IH9x1VUlrJVVJa8W7m4oVJKVA1XUVld
CdrvfOIKT8yPL+8aPNcyyaJendetDN/sBV/1OFCPDM15xJ7p/yZzgYQk+R6H2Dsnf7eWuzlsq9WL
o/a2hRcIwwfNtea3R4aFdD5NZJtsOo47+/LU8QfZUt61ItpSIPWqZ8n1aqe6BHiq+abn1Ok5Bd1P
+Z8V9B5pbK4tCz1GG5rkjFyTQODqX1utXL9MA+PK/hayDrLc+1yaZ6v0GHjQ6DyBGOiu7tOOrb35
qhp1PsEmUjcYSMYDUUG81qwCVWj7243O1/PMncdS82Rn+PYBzGt55k5j6XnO7ImeH6RugvGZUN7F
B8AI74ekvSLqjqj8tsPbfNjvO+79UjBl8d63kI/hYpJfQ8zy38Jt58JdWhSHSfiw4uME9uYRajjL
my0/Sl48fPYWy9uvXn8YLZwN8JI1bFAj7f0v+S/NfAzXWmnnegqKvNpwsfYy6C2MDdd1K+Rrsrjo
mBrvjPdM8t5i+u/i3xR/Fd9ZFA9yKPiUY+z3vC2qGphamtVBZ+8rxHvyk1YnIf/YxY1Nl0cavm6M
7VYDP8ADYzC+7EHxvo5Ff706hvXVfTrwsCW7ZCk6v1YyhvzJ/t9S5pfkyC3Mx2WEoAvaZKrNwcXU
UMuU42wdfMjiJqT8H31bpuHSx4kKtvuz0reWlhOsZS78pk3WitUWcygFGRxsQCB/KAyI2Mp5u9QZ
VxkEVq8/I6ouEOcfquFXJuoiEmMy4bLaDQ41yw0+3NLhIfsVRnvB7GJIqAPIRCzElwwtscL4dGVM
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
3zDG2SheeEfpQtD7SFkDpK+t5+z4T/HZCx1HZ+P41v1Mu1gCZY9V+kRPathmvDbRdh+fDTodcZZM
qbX6uePqz5ctviGCD0ady6GscQQLR3DIKezt2aP5p677ffh/OJiMUujsyEnSHE/s5rWRz+GxUlbK
+rtomjrmrVQBy1PQ3NFxi/4fJI9w5swCESMzzzY+rDBHkMFOdx4wFdGa3IPTAL/SmgA+lWu3fVC4
aaEuF7JiHa8Iw2uZTmjrcmSnzj91oXPrFhfAfqAv8LV8/fafVDBz2zNlplei/wNQSwMEFAAAAAgA
AACZXXvgKKq0EgAAvhQAAE4AAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRU
cmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vZ3VpZGUvNC5wbmfFWHc8m2vf19LWKDqoTXsa
HKPULhpqi1GttpSaqRLEqBFqthSt+Yi9Y7eoGSsxDkooISKoaDj2jNna4Ul7nvOM85zzft73r/ev
+76v6/p9r+v63N/f9zfe3rurw8zIzUhDQ8MM0tU0pqE5jaOhOfUrPXWA5n35GXcaGrYwkKbaQ18i
meRvQXiWh9lcZ72gOZd3mhv8tyh7DBu2G0+Qdt62y8gGOnJcbJocv2tuZYwutn+Y/D43jRNWVZtS
/Ggz84ZcDaGOrRZdGY9H+NI+Z9dKpdAmpp2iY0vtXd8+Fl5QGIjGbh/ubfTdPB/+6OXCBpjxDo5G
jZaO+YIsPfdVyC/De6lTatqe2foF/scasmUEgyE6w34Alj89O+2yCeQuX5SsmCwwA2bfdMuZzRCX
KWMfgTgVYs8ADqJPz8Yqa0AV7+DEVfsufkckRDsEraC/mA559SNB9p283w3trzTdSvhuqGMfQjU8
S8/9fed/HOH751XIy+/jv53o+3go4pTPzNN2DDR1scocC/NoXkw718tInij+bFCabJsKjdnJc2Cd
9OCkMxyg4v7bVV7+C7/EsTK+D3ABGdUtB4UayFwqCewVf/oS4Di0bGU0KxVPR77GKMxsxJyJvX0B
6UxfZ/7BxLmg+oNJ6be19C/S7SgT+JXZVuJiVqd/GigEdr2qwsRvOJH2FeqbhfD8G4TlA5jFm+DV
syAipC8RwNU1KOMAAI3HnIhyeWVNbjL5L5KDXZfGRady4In2gEQSNx2Z0QNVyCu2Nz8hCWXZXyFu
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
SwMEFAAAAAgAAACZXQ1BaVTzAQAAcQIAAGEAAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3Vh
cmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4va2V5cy9naG9zdGd1YXJkLXJj
LTIwMjYtMDgucGVtZZK5lqJAAEVzvqJzTx+glC2YoIACC2QpFgEzZKekkUVs/frpnnRu9M596f38
/EFFJnY//Fg9Ye3DRtmv+2QcjNWxh67a0Kmlnak8ORUSZEDoaTCT4e/fNfbPRnDUXe6YPbvhAHOx
LPKv7mAwUSIunnf3g1Uz9NOJG1salcXVI1PbUcJJfIXP/XLzJsgFANTDfNQ6+7zYuO7fmqEemaCP
OVnzkc5N48M7T5mWn5v3ZSHmSxlvS/XCLVdpOwe4sbGqqV+MQV/vfH+4yjoW6coEI54C1UQ7CnrH
+hry1LDzWW6zqI/q7G77SgXC1mwMpRThtu2IjkOnOjzf5sG6zSxgzmuydaYb47RnswkLh3Fv+zeh
QVHKSoGVKs+4TAw2JXm27AqW5YFQ7OIXWwBhpqDhmFC+8QDNdjQPjwuHL6cw6aRmacp6NY7i3tQk
s7Qjb5HZPH1G5Cxx0q23gzRJZNB/YZYpaPneAumwb6+Cj0riwBwpLZ2ep9BqOKpYkbChzUlj/f16
aLbLbt37Ols+inORrw2ekXx5dCr9Rdwid/pNeK0BCy3xCkhNUe1VmSyG9zAZV96pKfegR8+/95c7
gDE/jVsXM6M8TUJot1ghRC2HeLiMCfneG96gxx11W9D7pyOrsNTK9rBxVAjRH+ZfQsjV/6vqL1BL
AwQUAAAACAAAAJld7asBPtMAAABdAQAAUwAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFy
ZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9rZXlzL2tleXJpbmcubHVhdY9P
S8RADMXv/RSPnp1lWUQE8STLHhZF1j8X8dBO09lgOzNkpoUifndT3eJBNqeQl/d7iTHYHUPKu6GS
BuMl4lB3bDGScMu2yhw8PmgS9m5VGINH4bHKhMTO62zWEu5fnp7xsH3dHlCrlINQAzXmI2HPvukI
QRa0UAyJdWc6AUMz2CUHnBCFWhJF3OBwtwyFcsX+B9tNaBXXs5Pf+2zoo3Y1d5wVqquDeHwW0Hor
3fyfm/8zUbPMZr25Muvr8h23OCeuIvXlxX+A2LP2P+lk/iq+AVBLAwQUAAAACAAAAJldzp8nqC4B
AAApBAAAVQAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJv
aW50ZW50Z2F0ZS5rb3BsdWdpbi9saWNlbnNlX2NvbmZpZy5sdWG1k91qwzAMhe/zFKHXXdz9MgaD
vYlxbZF4daQiyx1l7N2nbl3XjDRQRn0l8DlHn4XFIIWxfq9qPcGJsyFy/VzPTI9iSjZN8Gsm23aU
pS2Ow2z+pU3RA2awDL4Dv7IZPGHIar1dDBU+kd4zpbR0WgglYIceBpa9hzBFBPtjBXTLBEEVwgVG
JQxtzMJbWzjtuDuRdX4yht1b00bpyrJkYG0kgNJ46k0g39HuZhPN77OuVhFDAtO7iGYfng9F85oJ
Z6MAObbodIhwYQLtMw5wmEAfmYn/YviASh8gxQ03CKIdpwFe/jGCCyOcnIF3+gvtjnDy75qhbepN
34na8LzAk4R5i95mcQLnBB7ZxmNbdoNNeljcPZ5YJpUgeLESe6AiKr4f1QmJS0eq65t59VF9AlBL
AwQUAAAACAAAAJld8Tp8Ur8GAAAYEwAAVQAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFy
ZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9saWNlbnNlX2NyeXB0by5sdWGt
V+tP40YQ/56/YmV0khNMIM/rceJDAgF8JIESoHeNIsuPdXBxbJ8fOXJV+7d3Znf9TEJP1yLh7GPm
N6+d2VnXN3WX2LZDzkhIvyZOSGUJplK9FsCOK4tFheDqsevrlusYsFuDadO0qD2f1+JNQGFEojhM
zJgYjq9FMRmqtx+rW3QdaMEL3eD+6OlOu7sZfdlJtLJSksnFPgIzfs2JtPOHz/vFFUhR5G5ib+l4
lJFNr9Tp6GMNLCAN+Gge/aat6EozEls2fQ9I1r5jkQbMFeJ4MXGpV/9YwxGS2yGlMmPWYTUVShp3
o4kWUt3S0EN3j0NY5GRGoJCcrPGqCHzTSEcJALFRZgITkjOhmUIYdwZp5GM0QEb2IorYynBSNvAV
kHEz+TqHip71dq+fwqCtuHrhLGkUP9HQsTeq58RVKKXkdDAuYItleIyEItxOGrToDGFXWdxjYOnx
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
YqPMqBCf+RlurD7h8ijKD3g+ph31Lqc3OYQ7z3wl1BbUjjUY9udhANxxyTdZF86GneAsOYkddyV9
wM0y7wY4Pt3F1HF3sUKNND1wulzMi+uqWM8/FfPP66Isb8qUUCE8hrXXtmXyfgiRKccOfPM4QL+3
ij21zhWvX7B/YN5Yo21Yk9cZ/5e/seXRXbxaTf4CUEsDBBQAAAAIAAAAmV2+/H8tKg4AAG4vAABW
AAAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRn
YXRlLmtvcGx1Z2luL2xpY2Vuc2VfbWFuYWdlci5sdWHVGttu28j1PV8xYNeAtKEU23G3GycKoEiM
LViWVF3Sem0vQZMjmTBFCiQlR7vYRZ/6XmCBoo/bPvetQIHmMf2R9Et6zlzI4U329vKwCSCTM2fO
nHPm3IdeYFse6bs29SN6bvnWgoakRb797kl2rGmaru/Q9zCXnXjyxGMoxsavZ72x0cXFTwj80zwO
Z86DcGnFmk60iIau5eGTvY7iYElDfHajaE0dk4PQ9ys3pJrOUcypFa9DGuGMROc6+HZHt+Ipchem
5S3EI6z8TpI0X/t27AY+iUN3WYvqDGdIASMMBRGM+otaRIKQaFr9eBGtb2ra13vRU0SVDMD7Z3zg
CfWdAmofmfPcb6jJmatt+DYcLAJpJDtt5E7r1YqGNbnB5dftxlf7jRfXYhdc7c5xaQveSXxLfUm0
73oEiVD4iEqp2gBJjulYMZVsA0Y/iBW268dwKPYtcuyI/4309zOtntl5bnkRTfbmu211stSJw1j0
18sb4Ck6RpYOdHJUr+v54S908quS4Rc6OdivZ6jcoqS25BU53D/cx2ccXOLDEgYP+MNrcnAo5xx8
cOScA3PPDx6kf4mkf/v8QD/8Uoff5/vKb+b1O0nbluyRo/19PBlGVo0N8FfLd9j8Acx/DwNCfkvn
8vAa9jl8kT85ILeF08vr0iPEwzNBUPIAGw3Cj66JaiOQROQmiG9xJ+LTewHASLEAYuVZNl1SPyZ2
sPbjJpnEQUglNlwkFszdMIpJFCRHA9g28Lt0o9i6oxHAWgIJAWsmbgwbWyBQK1w0FYnawXJl2TGw
W6uyrwbX8pwtCoUQ6+u4ZL9UKisrBBcgXEEttO5Va5vrxGa+S0f/xTaw7lULxNcMNVehYnTImef6
lLg+YaDNJtGufAQWplK7/PrKv/68joPECdgqoRps4ffMYlH8qJQ4lBpZ9PkvhE0ly1LK73SyAUIz
K2qXVuMb8/ppvVVrfl7/TBCpbIl73OX9A7Bz3u6/HY7Pja7Z73WMwcSAvwNDS/RP/rMv71Aza+wv
SrxOnpKD/C5sFmytZKPubAQ7tKeG+bZn9LumhhK7K+wz5/tskkEJIP+i4E0dVoLg3ZUFyliT0SQv
ZkYNiLmMnAwReHbmeW8y6Q1OtMKO0iuU6pgIOhBUvOCeOjUZhFRV84EhTWd7Jdol4aSK4erUze9F
XNUYZbqmkuEfzyG21jR9cQu4FmsrdHQABjcah2taR37R86Ovk5BrL3ZBUWgJXClPtuUHvgtDtXnW
9KwbjzbtwLetuPZtIulc7G4xRufN7KiegvPYJ8H4mzIto70EkO8KSJIESJhkQAHiyYGE4G/KtDwA
CSDf9SJfrpPnyXUUMJ5dSBD+prLLU46EX/6qAIj8BRwRcyClR+IFlmMCaqY7K2+9cH3TcUNVy+zb
tQ+ugYaYkiH83PWoAst0CVBEzwSepre2tEwoZShKjOXMuBiDaZj9Ybtrvm33+kb3OKvOsGs9FzED
IIYFjBZZwbtXY9gz+wV3qKfxdgXeGSCZUmpMywqpjEJFb/Cu3e91tbyBIgouvERs2ezzGMIehA1/
7i50iGZBCIM6SSUE+QndwAo4v4xgw+0qDkzkhz8mHDkBylhFwYQstYRDK2IWgvHRdTN8Q/b4ED6x
QKAt4oP1EY2XNLaY7BTT5MzCvOA6nZCMJMyxSCSG0Xm4Xh7ahEMOwsIa4W0SVeCz9XS1kDRSKWSe
TCmMttSDSACSA4H55DmdlpJeWZDYtCrOAU1SU8nBZEms4HJpQv5kJcueSayeFcUsL9ZUgm7Wi0et
ZpBNL1goqxlGkFuL55i5CQdOEIQJNjAYTs3OqdE5M7r51fYtte/A192DwgDofjodSGXKnJ1QHnl2
ifKVnh3Xx3rikCLqzROLzS5NlSCTpgTNhAyO7CcYnbSveln4DXab9n3oxrSLIq9xMeqQqFLPiWDT
YB3aVLWYmL7HvLMqnnU7o/HQPDkdTqYns/Y4TY26xpvZifnu6FA5FG3aOze4cw+iJquitL2Lxt4S
SiOyd3q8d368N9EUc9C6xjvAZ/a6rawPRWE3Uw+krJgMZ+OOkQdnbLH8YTY4Gwx/M8jsImketaen
ZRuppqOuw2ywPc2t4KJk584fc9G9kgrw2UVGi9h40HyQl0dgSiN0JbaxMZn18xwK26tak4/RzJGg
GIVGc/1rQ6Li2vIgpaPQmb6JuA611BCsYxlA/MMkC5ItDyaskMy9AKuliES3VkgdcrMV2orcCaPi
3GHsRkRt0VAgg+kIfFEYUm4a9258C9kxq9msJYXqcIt4Ae3SoxFYxM0aKuRgg8EZgBDVGWSKHgVx
wG6EWqHnQkWXkIYIIClkhTWUeAyG5VMOdkuAANZCINbCcv1mpYnawM7dCSastYwxBoi+VbSebG6i
dCnYipKWAxzO5GIyNc7NLtYZMk/QxRbZ9ASdKfoA1u1RTzKklvMWUycxKqNFXaTqkiiGIC3iFPpw
ps4Gk7pckPwqHeFAGd+Z46XTH3bOzPGw33/ThoeuMTU6U6P7st+eCO1lJGDQeTkddtsXUqVhK8Fz
mSPF9D/BPjyT4tntXkO6pFh1TxFUcMOQytPjf0FCO46x/AjT8PY/OBf1bHhLTDR9CseDrZ/c6bze
eToPm3xKk1Q52RRIq1k4WqAvvzOQ+tDWaKSUrkQnBoAJ5opkBSULNm3oBowBMFs4snGDdUQYfeTe
irAREoOZNv9DXhI1y7KilMk7dYedawfTllrGojMEIDPGezeKo5LwVGrqol43R/3ZSW+QxGiIOFrO
1HljZ4cyZTZTSRQ9IIag0GCVhBjno+nFI8iYQ9rDq7OKxpTYdF62C1vJxIyQsmzGZC/fU5Zzwi4E
vKyipWmlI6KfldbQKUgyJGG4108B+HvSvRBQSW8jgUu6IhV9DrFQCd7J0nRMQolkIYHg73JW1Nfp
tBhIOukpXAam/kSeQb51wZz8UfnZzwaT2Wg0HE+VBhrPoICxeaIADKukDNGNJ+3G5LR9+MsvHsY7
6Z0M2tPZ2DDb/ZPhuDc9PS8iT89Xer10TPSBLq/CK/+6rFeP4WA2mQ7PjbESNXM7qIejelZ1JulH
XrYbX1mNb/YbL8xm4/pp6Q2BriZ21fvK487uyUd/6n48HS3spRip66/WcZlZ5bJz1WD5mtJ0xBj3
2n1zNmi/a/f67Td9o0QtuCWDVjyIB1weaFbnNI+EiSTfiEyNrhTlW4PrlFLmYNV5Mm4PpkapaFj+
xtsg7EnWWTIFQAkVkzzZWhKLy2jJoitwpoRu1SWVcgUxYQYm055W6dOOjOxB5DxlemOAgYPK4k4s
0SweqXCTaOieO6exuxQNLTVHKbAmnGl5jPntqDc2SpmqYOy1ytgu1NIG+RZZ3DkNwEpJh/VJizFp
STLryPclZRAVdUZ+Z8SjbiaiJERlH6uWFlt4KU39WqJk7UIJxVuGvIZLvYOYrPIOe80VXVa5CFH9
mdxVlFka41V0ynYJtDO+GE2HO5qmCiLen6kXxYF9QWZzG3ATUOM67ClMWoYKjiYD2fKuTbOs8ctb
0EI6eqbPrxMRBVWb5Xs/hsnxbIB9kHI+Jen1MuMWc2WbMEYxiUkjYMEDJpV4dYmSrXveHZkQfE1m
Ry/zjYVMlGOFFbeK3C2CvAuqrHRZsgvZQ7bt5Af3vM5Fh1BLbmoH7Po0pGu8IwWhw2qHRGvbhlp9
vsb6P4KciVjzGH4x/WetP+Y0sYqneL1q3zUzwQC3ZhUoz28LjcPX4hIaSXrdqoKyUheDgI0quFdE
6CHvh0oZhpRBQQSFCYdddT3fL695U8So6+kbDwqZMraCBgzZ9/+fcJW2jhUqZQ+3ZDLp46obZ+DU
dmV+nS6uO1i0UeqtrG1UikhtceAvkwB/yjZGpQgK5VnmloKpo861Ut0KPzpBEkRjillv9RJZfnEI
Vn11cLpWT2lOO8xsZVlvAArdcJs2sRlckw3mAJUrFvFYSgeF+LuGKGkgihpDlMqbNdjAJfpgjSFd
QGkabgUFS+wmvV+Bnruxt4XZTXBHn4mob4mGNrOvJaTgKkYwhNj116zTFqB/cx3WTgs8B4xb3O/T
bVqpu3OxZ9oFZMontK+iRVGloxV6mpUR83ui5YyeF/KpTrtzamgFNLvVWPbfteGAfVOQ/SbhEeqs
Wv1uWaBvr/pcYhFaNpUHLzxU9kbNZCCqm/pi/+jL/f0Mspx6NvFG61VLYA/CxNiKZCTSqoxQO84P
OdsB84gjxNBVwID/atX8oIDFsYmzZ3EYPBJUIaP+bGJOpu2+nCtn4r9RDkVBeNiu1I+8jhQyV+wG
lh7Nw0ey6yhKjkB1spkTYGLTshs/Tjh8ZSEG7JBJJicq9QMllGc0QbUuxcMWdULowABT3CyZQZj1
/ol5KLcssIzlYLJtoj35ibIZDBO1ecCX7MzVoq1v85vKku6kGt1yCbCQxPmwOwMhKBV+WZKvXsLm
v5Moz1N+9glKAXXx65DSmIznkbJazWD+HjyXAYg2iE5WAXj5NN9jeQ77AqrcqFTzHQ1BNy9yF4Uc
H5QyuR3KrlqEKB6lhrEVr6MpfR9ns7C8mGRtgZgzyl8T9/La6acPfx6R/qcPv+dO++z04w+DE6IM
88/KyL9+9wMpuwSt76bUgtGNhTOn1FvVMkRoJ/hRGlNXsjlqHpDbTx/+CJL99OEv5JDYH3+0b8nd
x7/C723w6R8/xsdX/kFdJlnC2GSu9ZLB/N2+8g/rRPmUg0D5BshJDAhcQJA6VmCl0M4X9xZX/oS3
2ZYff9wek50X7yo+vnQ6HD2btN8yazeIt/74N18wQP75h08f/uQvyN2tK4kkHjDtNq/8frCo2Epe
DQtRC+nlvpX/N1BLAwQUAAAACAAAAJld3CQtO9gKAADGKQAAVgAAAENPUFlfVE9fS0lORExFX1JP
T1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9saWNlbnNl
X3N0b3JhZ2UubHVhzVptc9s2Ev7uX8FjTxMqVeTIsdOee/6g2srLNLY6kpybXOxyaAqyWVGkjgAd
6zK53367C4AE+CI56Vzn/MEigcXuYrH7LLBgnIZB7MQL7pw4GftXHmXMc+Pohu/Dv2WasWDOsmfQ
73b39mIinoo0C24ZDPj8ZU+99H0/SubsARpVS0HNOI/SRFHLF5NatmjqRZ6EAslXy3mU+WtvHYi7
7p4Df9HCSVLhYIOTZvL35MRxXUfcsQSUF3mWOIsg5qznuGy1Fhsich2WzImDFBHmWcYSAbKx95jn
N96g5wy6xGzfdYJkTr8gw3Vp3ILEZcKJEjnmdhWI8M5zP/62f/2923XmKdEpLQsBkh9pVwrVT/0+
8SwGMtC7Mrg2tjagmS9KVeyLuZfzX6VzXDtY0n4gRBbd5IJxTw0Hy2G/2zUnhGanUahO0VFyTJc9
h2WZYkorp/l1LXLFK12SkXdo4PwHTACsWAgOtXHrwvHPXnVUAtbKc8MgQUEhuK9gDlmjUSHTOmoB
aKK7RNtiTdM7Eac5Bk45fq8qTv8qNiLL2R62VYMg5PfefRDnrIgAekPnSKLY8nu36uYY0CLlYN7k
tsKEHy8g/LwnH3tX7lV2lVw/6UpeOOaJ+wQnwo9vMTLgrQdNLlBAI/ZVdOeNin/KIsH8OEqYdwdL
HYORSAUOxkpzvQpyELopl/BQNiJeECWupxzaT/D5O/lSxGUEhBC+CcSg5PQxusax2nL43i2Ulsoc
k3qeCG5i1g/TJAyER2PB93puF/5fJRABjSuSrjf+IoqZx9M8C2FeIshumTWhKFnnQkdElPbTNUsK
cje7cS08I+omCMPx9pKmuSDO8Ovb3KUSwP1ThbscItmTpOMwTjnzuj9VpGmeWuKnO5gkeaaJblKP
G/hZonRiiCnCe3l09OJlDTQkIQm/AbKlFW9SNbUWRNm1gkP1L+Kc33lqUuYMTCKzqRZUxeKpzHSc
sE8eLPsiurVGcCZWTATkFt5nR1KQH9LDlx5QxItuC1OW8Dxj74INqKQ0Qf/0ezJTQeqI1kGUce9z
YQFk15fc+3OQ6wNk9Bp7M7ZOM9Hev85SdEqbwN1fJWI/5/s6je/PQyB0Gyhe3wFSvM6DbO5PSBRX
VF+69eUv4b6epE3XW+7y6lYYrBkXJzd6iLjghiw1rJJGsL/MIZhGcbDbwhj0/2a+BsA3M0erv0Ks
KHkrODFCV/GtwsLCMh6ivY0F6C/AZSHDz30aqOGLplhA4hYdKfyGIl1FoVIFiSv4bGyX1M7nN6//
tLtP+5+/loorUitdtvuMnY6/2mskY7FaK9Uo/fbh3TUtXcVh6G+AycUuoQuFU2R22hlqc5v4ZBu/
nDnMNFgxhdkp78t3qUttg6stQHSr9J7oanhtsHx8GIk0h8WrLnMBf/GixR30jNvcHLUcPQShqEdR
OQvZ1cwC0+qr7Vm1cEPZ9X/kiIqifWvQPOeIT4MFOwc82ZouTJjnMMBHBPKRiFcPHrSCVai0ZoG+
oSS0zILm2aIxJMhCZXA/SJPzwuLq3Ta56VnS97bM5uPgusxMlJ3OTn+djP3Xb8bT2evL4eTMnw5f
jfzz8dnoZHCVnE5Gw9no7IR29+Bm4KhwdP1L58OzzupZZz7rvDnunB93pv90ae8q93R1AJHeOfeD
ZIN4StP/X69GJSh+qihBu64tSbJn0dN5VTXIU2sQY1LYOGHMgqwtOQVZeBfds6kIYnYeZEuWWbC1
oiZQhqZRZDJrU5InviSz8EuNrAVPxe5KPkqgM0ofDA4x7bkdvj+dDd+N/A7viwfh9tp2QuWidz50
Vp2533nTOe9M3a5Up4ZnSqKx/SEHc8rND6gC1oCRsmQhZ3KVnDEBiZ7Nj+kkWW5gH+Nz4HX4ZNqp
XP1t1rTWW6nespSY2FQdxVO6+9G85+ButoR5/YbQpx/BW9SxSzf1eVHdQe0qiUwiJ1m2Yb/bjJyw
d2k6zNwEXAupr61RxSgnZAxm9wDZcFxjAyO1E0cc6I/ejy5m0z4cAt2GZC8HN+g4qFaK0kRAUkM5
B41yTscXs+FpuyTNQMqScmsHMCn7oCobwjpC90LpL5qlDy/O3p4BBrbLL5g0a6D1a9HpRTVkye1Q
ocNGhcAUb8cXrdqo4Y9VpVS+Rb3Dmsni6CYLUAj0HrXY7N3bnydD1LPdaAUbO5t9m8pq1i1zOCow
Xp66y7qJdvHProhWDIBptfZzjgqLzZrhb4hHEfilOocLx9PDbpVJ6cF1NosMNpD4wONU0C+cfalB
ZEG4BEiGmMPXB/y3wX9xtGDIRiuCKR1A6/c0w1fMZf6aqNHgPg/h3Ekd6nQqG0DRwUFdU8PfH6Hr
Ig5ut6o6BzyLYhT2Y01W4cdbBEkayzx6OoaQXPrJTnuU2gwGDVM3/PYRcw/CkK0hHdUN/Yc1ay+H
FFGgcBt/epXQgGbltUVHgYAnJZqWnSU8nZiAVxBoxDgpoMcYW0bpiRX6BUlDwjPGYzjO9Y7PqKrk
K8jCG19eLzglckwvz8+Hkw9ySyJrIz19e1Hb4stmufsYoUk8yiL3PsYu1kDnuiJqQY9MhlIzQknD
S6ivAIU2doQChCdbNDqVK0E6kXfBFgt8q+cQAsC5pQyqnvPQczY9x4h86C+9SW6QwZd6TumK0GhG
/NYpFoavTtWArj9JTwOYdhlQ+2rdhAhMjZrJQPtGW5jg+LUiSwjcMashtXlzFkacsEgGXU31mpcq
wChKxxXtS7gtJqhl0OFFv/RN5MOtKWyUscnrOk+dwXP66+1gQYbBsc8GVRiho9HlxS8X439cuLv4
oGWrbFoo0XWQdKduD0iFaX8H3eaRdAbGP3KEERCPHKGipoEaXYIu25oHwomRAzDKylGBl5hjtsZV
AeMeBz/AeyOd7f6wG9pptgR8kkPKy8evc8P68EYXrJM1eZieqzzTfxhN5Xn+Yuxu41QCWsUN66T1
hazT1N2vTrPN9RoMusXt6tSPcLn6oK91N+tWabcvqWKQvD4073KsrFzJWzXottGw6pR01aJvKJV+
WyCbak52mb9ys9R8Hm6jsc+yrVSVM2cbnXUUbGdWOYzZhOZWTC1piy3k2UrR71xUq7wmq3RmDf/P
Xmp1MLQ06hfbU6rmY7M84yKc0WX5tiKWKl/Jcop53fd+NJmCsWXJtPg4gAQW9Z97lnGdLfNkmaSf
Erdr8KDy6zYG9AEFjh7/PB1N3o/88cW7DxaL6Wi6U42y7NOqyXQ2nMz8y9npdkYiyISfi3ALn/Gv
JZvtVT3th9pTlmyjdt7y4yCqEUs/lMU1+/4UV+/jd3IRv3cG1+Y3GsCqe5yv11iIpfioTMs4LlS/
wahMuH6zV48nx/r6gTRS3z2UxXIKtubLmkmeYE48i4LbBBSMQu4t0niui5e6fraOyImfNxa2LDf+
3HBdHWYBv+vHKZ30fxlPqNU3Ww+e/+2HwdEBYP1WRvqhxqvSMXh++OPRDy93sWth9hWs2INgCfr3
ztmWlLsn3vQ9gaykTi4vZm/PR/6r4eW7maqqu+alf0P/wcuDweGhlvDFBEdwrJUBjeWSNnwtoC/D
EjqxrIIHn0f/xgoCMsE7H/lwoB9eXFcY4B18/Xs1yda6tSNC3BPgg4Sh4vqf2j2RJvnqBgKMKFAP
2jE87zp/PylVa/3KTZe+a7eV0vWNojVOtvbpm66LF2GhHgAI7A/RWu8XgVoFpWrT31r+F1BLAwQU
AAAACAAAAJld1iVZ/6AaAABdVwAASwAAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZElu
dGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9tYWluLmx1YbU8/W/cyHW/+68YEFDB
vaOoj7ODRDqmkCVZFmxLqiTftXeXElxydpcRl9zyQ7J6sFHgigZFEeDSBi2KtGjuroegTdKmaIGi
Nor+IOP+D+Uv6XtvZsgZkrtep+kmJy/n482bN+/7DXd1le3tnpwes8O05Gl5Nol5ErENd52trrJT
HkQ8Z0EasYMkGwYJE/3uHeg8yliczqqSjfNgOIzTscNGcT69CnLOeBSXhcOSOORpwVk4CdIxh4Ys
Z/wy4pcw8/s8LOMsde8kWQiAP4yjMS93s7QM4hTW9FjO/6iKc25bVbx2Rb1roeqWDfWzNZBgnh4+
CdJg3AFQxVPRXo/c45eAnT4sopZ6wP4l0KMFhmNbPeIwHWVPeFEA3H58YxgwFQPqSbBFJNP97Nnc
PWL/MHtWT0lGhT42iYfFGvy5yHI6n1Xob8Zm49buRUs94P5ea91hHMV1b55luOeID6uxC+jgDuwN
xzqzBm6RVXnIt4pqaG8OtqZBGU5sy3bfWRvU0w+CEkkRZaM44TYCc10rJs7yx9DnJlXQOoGiM16c
gz/LqdWYcpJU4ziFGS122eLPYI3o0zSYcs+KQpgrVsVFLScu/CgL/SxNrr1RkBT8ucKXuNoTmLiC
nZHb9QbXJ3i+AFiQAPhjmngnHrEUCCaFo5zwVIE0tySG+2Ky2NE2g8nGwjR9yZU9uSRsGv+T23ks
5E12ulL81F6rOOJtvHhRVjn3x9hnUPrpLALS5a3xxTTIS7+iPmP46f7J8ek5HIy1Nk3LtapYO5hk
RXlQBXnkn/JZlpfFmlAxyCOWYoHDs537j/f1ebLJPzw63z86P9g531eDiwmolgjGvsVx4fn7ZR43
ZyWhILHvMPjUUD/NroCTvDROnDgtyiBJeCS4xSHA2POcprzlwTU4eHIxPLHm1EZVSqoQ0QMQdgnM
7BQcFEFUDGjBWqttFZPsytb0zlbKrz7FCR7NKuMpzwBVORv17XvPB31r8WdxURb2LCgnYo2cAyek
qGvcoARsh1XJZT974THYfB8YXBBoNZ3Z/FLAEQNKj1+62KkIVl7PYGcDz7PSajoEfdScgLZ6+d2N
de1DhwuKZuKOkizLYT7uSG94R44XayOCaj0Pz0scjQSOz2qE5CgeemUmELJLFx4RfumWlz581/dT
tYZW+tiqHqx4THTiVxo4DwvZBEPUPt7F8UTomsRC522NQNuP86xKI1tHLPdmQXgBnOAmGRiD6GMr
mM2KNWEZ5D9VbH1PX09Y9NwlNk9D7gG/JCO3iqldfndBY1ZTYN8XRMhAomyyI+jg82w2BUn/IC7i
YcKFXrbhnO0aDjB+NkZ6yJZB7/5gDHF+TUganZPqMHlFbDy7cGA/RZWU3gyeE1sb717lcckdrcUp
AcccnBSxBqiyT1JrUIOU55ZdqGMTkMXBERhAz+d5nuVemVe8PkElye3dFGU2s4H6RZaKVcBhOoz4
dJahRnDZGfSzIcdDZSjTgBmQ+JoJYm2z2eS6iHGbs+yKo9OEBoDNgqIAnIALxhNXY4KroBBHOM0i
IXH1Ex7etnhEPaQ9zgBvWFZrCfKpUnkNEPSx4rTKqkL0qLFVmflIJTC4erto8mdJkGqQqxQQvfDV
ks0SzTnTNNQYuaB6w2RVWoQTHlVghjpjB9vd+Z4uYmqBoAKXdDn42tDBdme2Ti9qrdKLFEyHZ3fb
kJvWB+9u1NiIc+BgZwLkFjmnaVATatTJXrjCMtERS5bU2/u2u9RGjS3OJ900S+MyeyM0OUzBk4+9
EEHt5EsehjZUQdaaeqFf5aACZdhSA3YhBIkSfojmmTx7qfTUYEPDLJhFk7I8BiEHn0I3Ojo4jUnU
WGx6o2rDDtKEQlm5oB/A2tnW/tGes1I4eXDlC1XgrUROmE1nCS9BZOUDsBCoYHyawKp/jM5xgk/K
yyuq2QwEpRAzZrBBHwMB6C3qBhGqNQNAr3VaBL/D8ygoSj8IQz6TWDRacqWwHKH/kKctiL6qILGk
Sq63QfzuSD0jd9NqE5vSGpu9aY3N1rRGY4dau5BRua9Oe73jnp5GqkW7QQDRXhualtkguzEYNDan
a7VGSVVMdKsFHN8dFSZZwVujtKeazzSxAPsg5EzEgi5FdVbjjjM0VzMeqSMbzLVroyBODLtWc6z1
YOfp43PHct2aAnLc1hhDRuvjT/JPUud7lmMxa0BR5IazeXd9oMEhq2mNAjC9Pq7kZ2AxLOEvyHQE
7oOsHmF1FZcT8HcZWLp4dI1GVHktALAEuzUuXHaC8bnw3FgYgPIsg2sE1xw0hJRFmGdJgoDAkknR
zIYFzy+hX4xzyDO45Hk8iqERuYsVFRx+Ubg97oxA0XDWKuVoqYOpXFxVGP8Ini5jfqV9pT8+mXHP
Ehhafb7QLCu8GpQbVnmOATe06g4OeeDQ1vbBlVdoQd+Wfnw41nB0dEAVZgd2xUpIYISqaNCLI/hr
SDHprLWnO5XhjIEjhlQQKEvo/ThjDGQgjaM7WDe+dy9Xg4aoOKJhX5rup3RYGufV8GOUs1g7W/U4
fHjhWWcPD/cf71nYbIaHwbAADegL65K/6IQqZpgyDmZe7cGRziHqvHePYiQATl/W5/o7MEJqI1RX
pBVBHyIIiNGK1U7X+7DgoPF9hXifPTo8AQMEoWwST+MSExi9yEZxLjJ73qUbPXtfxHDWFahgooMF
OqG0aHwz8v4e6L54tqcaDkdPYlSaPHp6+Di4Bgm368EDY63RyGvAeHIZXHEDF1vdMGgCwUgtYHoD
nApIdYG2IsBz9bM8Up4JLbGKf1v7LLMLnnqfShRGIweMKJLzeeMMKHeXhurn2TiALf+vFe2nEKuc
x+GFrRjWNqSkNfmFZzqSOg4vBBK9TNbBV1kQ0wk0OHoenFrWwehJUe/BXQJeUiZaPEjD/TidxEMI
8qIeRtSWUOJphM+Uhhb5D5lt0rldGqF6PHADRPhDH9sXLNaRIkFx4IjuMNP16jbJAMAkqogWPUkN
w7rowAWlTnYO9v3T/d97un8mbTLignwKoa9hpGUQiqIp/Rtr0IUKorIlTobcYJv+YvLJtg6yMvsA
pOiUg3/XrDPoHPcy7Lokm+kQfxuRnfJpu01a8GbQQ48I53B471hdtv7/aNNwzTKiaM4IRpj37QqN
0poa85EB7NlQA0xmaKynR4+Ojj88snqHwv4lF+IatL7aHc0WnS880UP2ZPfhztHBvjCtALx+7COE
XEIC85q5TXbHiAi8blNLINWHJwXXIWuItGE3cVRf4wL4vzGbqk9LKRzfP9s//WB/D5WAQHwZjdAe
I45igdIg9NOo29ik2hqVS1EFsOmgs4n2s5YJl5J9mNrr7uY9pyPgdzQYfZm+RcvTlD5PEULXOtOt
mRfT+2t5iX2CqkS+jg87BkjEID5lMikY6jV1c03cAnsG8eN89w1cbieEzTiXQdIkvDGZD774wNFb
cJjZAnMgxtURkzU+YJwqnAjTIZoctdBggeOLRrRTYJCQRUQPzqpHLjCi23IZ6Fgt8O2CJI5EwoFY
Aw06YdpDhFZ+wms9SzmVqrUqG7d8a8R5ZJeFoxPQDCbIex8ia8j6k3HcsEbEi+s07MEKDo/5DlbN
WTwL4rywYe0BxLqm/9YkhMxHTbsIzLX00KWeZKnLLeCL2ei+D77rbb6jt1wbkmRMbjSelotqPbfU
FIEQWQLQng92zs793eMnJzvnh1gBPDs/PX60r6tSM9/UbeqC15JFDRht+63nFoDVVXYfRUYmBIot
9h5GXHTtICwZRNu82GbBeAyyhWmUEAaDXixg/DSIscgGw9yOL10fzPsewTOiZXWafWnA3eOj853d
c2clwmwg/oX/uxsj+Ue0uu+JZ8vBcMRRBIYvUSU8Cvg6w/o4dkbP8M81/CmSrNQSh8LOPjw+PfwI
V30sTO3RsY9WBGEDbkE8npTwdRo8K0o+Gxg6V6eiuEiyigV4SrGABAMrpnhTYRJAKMpkinI1ymMQ
NMaLMJhxd8FJdunVCeJ1PNp6txHplY3Nb3veehMUanlZvWGLsnP2/NSYLBqfBlcPs+zCyPuI+rEe
7uiaTBSRUZlhukNEQ8BQEJ/wnFTmTvT9qigR6uBFO8uiVAWVVIxtihJBXco2RtediJcnEKjn4tPW
HAQaF9J3uEZnqRE9vTBhJHSIvpmwk53z63FVMzwiJzMW0Wim7Hc2x3cwDDmxSIsclI7dNgnRnIwq
R8OYOeW9IC9t3IzDZK3dYaiKHKYVxmr1L+9jgDIA7u4em2NROdC4YoV3qTCXoZ2ozAMa/n9NuavJ
tSevf7jgGYUXNuWbt9sEM9aFSfUNEl066lNqOSRJEKIX0rLSWoWwhaKQKSIPiJhawq4DmZ294w/F
KDO2GdTSoK5BvGjyf1nDWDburFmeIKkp728If4wevvud9fXBoI/yh8I9YHQ/wyB3b4bAnNy9q8Li
gmEhAq+JLemkmSB3MbvPpjytRJFeMmLGhiB9Bkiiz/xKlakqFD2b8Sq39KZxTQz9BuXjWM3luzht
bL7VYpcizDlPlTYUT30uI52L9BZ7SfU0xaoPqGZQbuLOGKKPDWCYSjAp2ZSX+XXnHFpXXOqbR6p0
UECog/xo9a76KEY6472OHMsmEChVaXAJSigw9toq3gpR0BpeaNVcc4EdwHGCETByJBM6o5+X2han
Dxp0gukE6e/FEkkxvYji3F5wbwsd0maguOmlWze8IEYX70QXhIprECpmhYu3xGxr5Q9WpiuRv/Jw
5cnKGUWSPnQjgeErBkCWDotMQJy5WPmxFWTHCizD+e8l3G6Qkj4Af6fEGtF4i+khq2Ej9ILZaLt9
xUO/0EC3JhRPpvwK62U2/nFkIINqv6lh6fclmq89lyZaakvvItvUQCSlKgpTLTd/fbvjcKsmzcdV
TVr5VzWZiUjVqsU/6w0aZo5kvZU/m9cuEhaq1XTgNeBG4nTRHZVlL09oSePzndNzR7/evOFuundX
QXaAYA4SNvF0RpGaiTpU4kOyq6NcaJwgbQs2K6VDzaTR8GrUh3FUgscIA54Z7Q85+s3UQdxjrE4N
oliM/Ro76aOaZhqlc48+rM11AzMi/U2zD1LgHmdjRiOYHNEErMpb3javquAKC9yZtjuprk7Mt3Jm
AFxPMC5oNADV7YzaiZWXwvu8zEb0TH+GzCOMh+ZSKFNs5ZcStRzas/RAhDNW19U13N3RWL+71rgG
lMx6i9TZaDy/LqFrzfFvkBbSP2010nruyWJKYBACQsQHS4aAezBzwCQlkcNmQQr+81U84/RqAOXt
VqVAg1GXQeHChKBcQB1474l2Cl2KD+S/24su/MgxRhRZl/F663eS2pqC79zxcRcWDrr1AA/rAU2I
2uufy7u/eITyIrGlK70tNoN/sQJYsShgFxxD3Cp02W4wBedgzIZxOsEmCMtBo7zXH0/hpzcHq6Kg
ZnfmlVzggKdn9+miCZsG+QUcEWuYT/i6WSn0OMUveE0aUwHqigdlEOVFSFc3juKa2fIV0m7V/rdS
zGyHC9oqneJjYwpO5Z6fAB42ONg9ySC1VXnMcsOtcuRCGVmgzRBFM2wk3d7NH8t3CXyZTl1cdZ23
2nwxe7HgNl4PEaK4mOH7Jz66tn4Tmb4VOZZJ9Ojzevl+09HZ8P9adLjzVuu8KUsR5FORo1DCSRmK
ToLCMPswx9K8WXEluPZHFys+pXY+AJHKwR1kRRBOXHY/KEHjVPBUsbtsHAfXLjsCiU7HoGsgcmMR
qJ9tlHoWZays2MUki0FbVSHgwIYwOwlimn1PzLacTQ1F/Tpoj3h2xrRuN9SqgLZa13DaSmPhxYn2
xemGVKA8AmeoW3lChQ7TWeJsFnJP0FH1ByLyic3IJxg49zTOFEVLBBl0xFwQKucjiG+jrilB+Cbs
IcJejoXvOu2z6K+xxcDitnbAVexiPqROSZ5nT4I4fQJNduMnieTZ1jS4HvIdoKLdDztLj3h5leUX
u1ma8hC8DNuYL2MhDQLeFHzE+YwuHqaYiMe3DMEcjccJFmdnATorbJRnUxrCYV/AMOE1cEuYXfL8
GtV9PCvVm473j4/P/eMj/Z2n/SMtjSQUpo/DLGPKgwfz35PqmVRvfZhl5X6Kvqr56siojrMlSo6V
W8ZLPHTFaUSqe7SFl6Ns652kicRlFD7aoiupmsass1YX0muhb+qVwT+83NxaucL/ba1E76646o81
qF81Ie6UFlVtftDuUKa25mxyxEWftcbLcK2aEbOt0dtYq/prdKtIFIzVR1bv61HieO/DILu3nknB
YfGxHip+T1BDCQyyEEMAoNi++VXAJrev/gbU4u2rryjySVh681NUZd/qLeoaZ2aaQ+DHvbjALoY5
PBrq1G4S3eTFqrOZTQa1Rgidkm5xW1pqBIxl8sKDB4511X1BZmTu8dHk5j+owH376jM2nsTSs2Pl
7ct/LVlNAZft3fwXjEMHMLx99U8VEuNvYe/f7vciaoaqW7ICjPMUpEmxatOlcHn9+c1X7YWB9BlL
bl/+LAWbcvvqH2L2+kewMqJ8++onsattUPMbTC+f3B3KlHusJ8GuM4fMJOsU2qXF1XvQgMNXM0Do
1Q9MJQrQB33EaL3317w6TK/91bjT+38aw+F5/BLM6ySGlaZbYICLOGSb65uba/DnLm7+5+zBh+ye
u/Ft91vbdf/Gd9ZOPrxb92w48l93A+K125f/GdbP7gbY65t/Z49OnrDLm5/ixn5Ay/4IafvNr775
gtji5pdo/3eh/c/Z8PblL0uy4hfAKBeA2mdTdBNajIrQWnzCzmBSCNNnLJ0QlPo985DIK0DDOX8R
u0zx5O2rfwNykphbTsNIF76g1n2aU9PMHILWehiEF/MCNHlRyvGdELgCmJM/42GFyc41iKLWiglT
WtrtvsG7VmZZol6GFbv2pQHYeXp+jAzu4hDgAsov9C0tr53D4gHzPEY3IGz6Sm+noSIMqaMbWMqZ
OGSBkumVrqFJszdKF+g20xHX/SNzQxEvwaPxlEZ5dvNFSND+AmLS1z/65lcgOCE6jNc3/wzCNbn5
MnW7d8naZq3JR+NOV2W6nFLOjalr0WfUTwf84C0MLPnjNYzRFhX/bbyEgdPwqbZvD3YOH2+JIpbR
fvZ0d3f/7GxLFRbkpgmmXobrLNzRhzVFe2bUqofMTuvM3E9SUDxiYXoJ8vf5lPgAqcLWWJtQwE8Z
GpNFL3PDQW9stk7aTB0I4ZIvInfDlCjSXDp09QwvRY2WP4yApVKNEkuqSPwIwT8nEwFk+Spjl6i2
dEH8Xfbk5gtw2G5f/rfQNSmqmK+mDLSR0GjC3iFD/j18Q22FelBYwCHwK5hBIJXIVgjV98OUPbx9
9bNr4ufPWBnfvvyfGYrI16GGhq6k8BPii7mJVFY033Ia7dXeBPRBSDyNC/IL5FvrBrwltBp+ZKVa
vK7lZ6ORrJOrCjbGJ923OLsQVLJCwJFHJyIKPZfR6V6sgCIwXEB1/cQgvGyOsjkKUv+aXSCjMwUl
xR4dy181ARHM8HS/BjNz8wvQMyQkEmpXdykulpysc3mLUUF4yqo4h4Oy2/4Fs1o/s7Lp3mVnlEf+
hHJAiekYGKUIAx8SXsN00kzbvGpAd3iAQL84F9d3gG/+5dzqgaQ5h/Pg6CwgQtQ2eDlC73z9+c7R
AdsFBv67N2DwGF9rofSeSQL1WxZYINJeKAS+8Mm573ANQduLg3EKIOKwMPaDFQ9RrBD4Pb599deH
7ODhIXt8fCAwPH5kvel481KA08635Sz23cVoO9O/dXcRP2+tD4UjZDph7xrBAq5tfVCBc4c5G8zr
CE0WknJbSwgAJXy22aUYBoL6w1ANq9ApcFlH8QrTQlcddKnY1nw/cgUvb1/+nFyMl6QBvqb8dFu5
aZvpdi6j+TS1JH+tpUmF6Z+uhuzXg02qTM4Y97gVvXmS95w33NNvbhQ1WGjyBwvViW7ZVFQFau3W
LbB5/kadupICpuW/FTxKYokHZ90x2buFqp67WmxejBwUvQWqZ6CkayiUeu0TKp5peaBC6Std31Xn
6qMlw+RmDYE0Lg8AjF6Sda65L7IVyO5u6weKPPELLlb3h7h+/adfWk4B/ha+lTaBGZ41zXLuUwgB
PdXQj0s+9cmCeI14S4CGVFuOrKv4yF6aKCh2MFW+sQn8LCNEnbtuHatA1O135fQzMbVs32sBz532
bpvAxC7h+KciGzCwHBFIyQStNk/+xhFlF+1BB55mQ9jvMHUZZj7Rtan7z6i00ECQ05n90eEJYNRD
yxobTnPFeNMBaG1bW09CH2UJejZr7COePnjSv4wSp/q20xqxXe3Xf5KeIekFCHA5QW+wuCzYFR8y
8NSx0svACl5nVc5mkywVhj7KrlL8ARpKgcIeXfx5OIhaqohVM+wQQUJrB8+7h7gnXDzdta13obFN
e+I8nrbOc2AF4bp/Ec91kYSbAtbjy2P2we2rP1vCnWEn8Pcfd9G3/8tD4TmAj/oZkw4Oyc8C+utO
olQsXWLIawTip7vYr//kx4wij5/ge+5oFPtPmEa7ZP435gCW3slyzPyoydUkal7fum++iyr3bsvX
uzGu+fKEPVYEtx49vPkx0Fdrlr/U03Z+NtYXCMPrz29f/RXxEDgQypfKUgyzexFfoMXwfQx/1vbS
Xn8eqAwT2pv2Wi7DoJr8ZNWCkXQKcV8lMlYgDHcX37TQaekAytkVmOFZBvAa0iJyPdi3iUyRk46n
YlYNcwiaXn5NztkX8Tya91jQ5k19iaJu5c1ayhtUuNIEz5/PKducCQ/GrNYURqP8LYQkqK9hzKtD
ty7qNW16cGPkgej3jD6lu1nNuzxUshM/saV+2OG5YexXV9mOvILMJK4sqnL5Uhi7tyr7roILzkDD
B9cy7i+IfViuZev1Ip0Apddp9Z9dIgr0U1F49CYRW60NFb025G61GLvMm5k4jq7hwr+uoM2L+ufF
FvzEwZySso7C4hJv+xeg9GjrrSq6SxRuFTOB60v7JEbojfH6irbLVWLlfrRSbM+Pt8h4TXKsGusM
l6zI3nM6pJtXNj3B3yE7Ho3QvizjxNPvlkFfK+PTNLN5HDqkottyq4gEf2sN1ThnBbphr36nTp9H
SVZf/Azr4tk98+QEyU9i+J3/BVBLAwQUAAAACAAAAJldOShYQh8NAAD0LQAAVQAAAENPUFlfVE9f
S0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdp
bi9vbmxpbmVfbGljZW5zZS5sdWG1Wnt32sgV/9+fYqquz4ETocXObtrY8Z5DQLHZEHARTupNUx0Z
jUGxkFg97FDX/ey9dx7SSIywnW3xORjmcR+/uXNfIoznXkgmURhEdBTMaZRSckLuH/YqQ5brBpFP
v8FUZXxvL2T7r/NongVxRLIkWLXSNklolifwNU5hJFq0UhInxDDaR4s0v2oZ/9xPXximMgDff+AD
hEZ+neo19YAcdb0wjO+o3xLf0/YegVdwTbLNmpaj5OSEGJl3FVKDZEsasVX4ugYhXJPckiAiwdoL
klTZ5MfFOnzdgq6F+LftI+SctNqVNcD5ljFbLGHlIvcS30BF+WAeZsHKy4QQBSRJTpmOkoj6Way5
9kLAVp3kgEQgk2EaxLJK0aQCEmAhZ4GrQBW2wM49hUl0dA1n2jLMUngTFh+YTMQ2+c8JiYIQyRYr
pUaadXsoaf3cbr0w8F0fdrTKs4riTLGL9hEQnC/RJHzx1ynffwDJVfAYMDVQNiZZmcRnxxXlqyvQ
Pj1C5UHCn9ptsz78yiR/0Qy/BpW67YqUG1R+Q96Qw+5hlwEBgyv8sILBA/7hF3JwKOd8/ODLOR/m
Xh48Kv8KRb9/eWAe/tWE95dd5b3y9UHKtiH75KduF42MidViA/yrF/ls/gDm4WS6Ar+V//nwC/A5
fF1wFyKBuCc4vfqiPUI8PBeAkgfY6RB+dBYaGAF9YkEpRU7weR16c7qiUUbmcR5lx+SG0jWJo3DD
Fszj1dqbZ5IY0hcUCZCSh0IiegvvQZTRZA30kbgnKBIvJR6BdTQJ5uTKA/ekwCnog66tJu/T4Xei
rcJQWIPY38YtXS0kYez57g3dMNLrMF8EkesHSVsVYplHNyahSQJy4PrrIKTKWnYdgUT6o6Bjhbln
VIyPkagYD9wykPu9fTkdjk/d0aQ3cN/1hiN7cFT1CMC1XbOxGIRhEJ+QNXwPW4x6hV98gxozR4or
2b1WnaheiuH4Y280HBh1q0ISenui89in7tc0jlqJd9euCfmrMxkXQib09zxIKLDD5UZd3G2pcLf7
YTK4GNnuxbj3EdDpvR3ZRg0NHznFV18LRrjP4pIBTlIqwclXkIFNjwDDRBjY/cnAFqezhQ0Q0UKz
zLJ16i5o1soTIHUF0zcuOFwa5xm6q8wL5dcqbC7baXICGvTSNLTYnFHbF2aRSeANPNj2LjZe35Hm
JlzT+Q1okkFw0PAqJuvnxaWUrpJz1wB4NpudO64z6/Xf7zpDZsApT1XK0TSIbiRXJi3zh4rAlXSg
HD9KaSaxbVWAR3l/rqGPYweHZSqAXEGSkpzFzMPFcX7ThPOkMqwruxjMFn7hu6obtm6xB4ZRwM4Q
tRB8moKJ3Be0wYBgEZpRMbSi2TLGUGOc2jOjHF9Sz6cJQ/KzcZHSpNNbgPM2MFoYg/75dNI5xQTh
FBOEH7vWK+vglfFgbikP//jgQ/vRExDiK4BBAlOegGpipSfbdfG50Uztv13YzkzvFb26T8TbriYN
V8zlF1+9Qg22EC79IYRUPWs019mF41Y5sn1A8grfFPYy4uBpW/M4mntZcejMLxQeoZJrH0X0DmhG
18ECAMrixFvAhStjCuRA9BaWuoFvknmyWWdxJcIBwGADHjey0lQ4RQBCkC4PlrPAsxXMiiklkJ2o
EhQLCklgvpSq5MmkQ57sQzkRemnmppto7vogKnMwxngyc53LcR88aX1hnCdzyteMbTH7AODQ8Ho3
lJBbBNebc6gAwHUtXHD5sCtgHypeCylZQtrto+9PL89nk11eCmiCt5eJgBr7tNzY6m1GuFu5BWXi
ytaD71hEvD6C+gayaRahDjTyTu3ToTObXrrO8NR9N5l+6M1AeOfi/HwynamBijGRuVPBBMqvRfso
X6+xvmBRcOr0Os5Z7/DnV7pQWGHXG53qeXGgkBWE3jJhKhIsdgT1LEsAxlKaLcaJihcnD8S4MfL6
lKvEB9UAh1la5K3QpJD0Z77iS7XKFGs4AhwkQ0Y1OVkUNZ97nd+8zr+6ndeu1fnyYt9a05UsaupV
Xw21i/H78eTT2IVUy4UMqyEeMEsOqM8+JUVkUAzX4sbOr4Wly0GZ25KiI37iRqhgwb/24wlYIby4
GtOL8Wz4wdZ7ZCn6louXE9sMmI6Yy6u2NQbfO7XdD0MHDLp/tmVaFCzr6/YNFGpWDYpq7Olr0/2D
1RC4FgHos3ny3XvqvUPiwkKRprDgHYS5nWhgqFP9I1cZr7GeAyscgDrkDkmA/ZSdaXJB0B7PpkPb
2S4kgKYwPQhMGVB106UH4vF8QjFvPnxGv1UvFT98qORyD8OIdkfVBgRXsQXZlMkDGyuaK6hb3UFW
pSyXVoRqvu39yXgGWLhnPeesRHirSVQvs9C2uWnsjHdhHN/ka1RXdXdLL11C1cCvhh6gUkucLsM6
r6crdwepaU7asafD3ojrpXUDy0q9Klp0aEUbpU2nWBbyvn+o9OtUC2c7LchjA0jYUabyKE5OtoXk
jBrgZe0ak6cgIzgnuKs7Yaa3HtTxGbWRKJekgIgzAhF4DyhOypFIpsUV4Cbj0XBsuwrvenIByVye
qm1KoTsfxyMCuw1uqVHtXuLN4kvwiool222qUgR2XnxL4TNqLrveoeWSlM3VHdTf2dx/o6Kn0964
0FRRNYt9D6AicWqxbqKxf9nZX3X2/WqRqfQb2Q49X+cS0PzgDnozu+p2FIZBmubUd71sG95yil8C
KUA5jrDWOs/bAhbLd4IzdJwLe+BCwNhykIJs0aATGr8pRx5h0R9NoMZ+a0NEEowYJkblNiiY0G9r
qPG3ARHj1f5zYfZ8EiEJg2uKFd6j0PA9O3Gx/34+nNpPBuWXcuQJxEfDvj12JJOB0eQesP9d7ur1
Z8OP9rHcPByc1NpyDKyQu4rSh7I07Jiz4ju4hNzRdDqk782XlGAltsrTTDRGryCRgTx1E+fRgn/1
cvAq2GCF/wlZxbc8fyJ3cCXJHFsaSOzKm9/cQSGfWmQGk+sEPHoMngBSl6W18r61uiacxl2H1WB0
Hc+XgBToCsQ8ksRhiASwLRsjNY9cw+1ekjmKeAzsghR3A55BmCLTFPYFUZpRz7fIO/AzZBVEeQZO
PItDmnj4KV2BhEhtOuv/OJ6dQyGaJJS515TcBdkSOy531LuhEab7cJ4d7Pn6mJ5Kq9xYTS6ZidZb
UAcAi/y0pcY/iPwy8IkS9ygBSd9hr5aHQ1YSWzGj6MqjY9igO6Rtfoaqo0rVlgIwkJUAVrCufT7p
n5209v0X7VrwZA3u0iDZcSzzhWJeJQFMD5zh+LQeDxB55iLxklUU5WBH80q/Q9VQqsbsxJXn7Bb7
3JTDxxR+2e2Wot+RFwr5N1IRfW3DPc50Mhq9xfbewJ7ZfXD3xwo41TuTpeJ+QCVUmwLWbd2lrFky
6YBI7RLGfq9/Bnf11HYn73cHczQFdveqNsMzxu+xG2aKrPZQCYpGwPcTxMqsVsMwgqIklfQbEwyO
SINNsR4TvJX9GJSn4VZh8owNo4aMRiGjqdCqDJ7aoNEWbFomItvi5Ov5sNh9L6s5bACgUHIT+29y
7fD9oQ4fD0M77QndRkvTXdIeLZTiUDn5u6LUYOhgy0nNXcCJDmJenQOAd0mQQeDAMJVmd3GSLTcE
hSDoH8B/rdbMvQrHTv0O8+3MBagP1OLQ597uf+crsTcsqWocJPjHeouEi+I+3RZLe5TLsaArvxYd
mgafVBcAX0xPXeexaVWlkVny1pWD4nC1m7VVoOpCmDSshV8svRd9LON0ODu7eOtOe58Mk6DzKWo9
7YEV/Qz2DCplneFd51v0HmG98lSgYP+rM7BHw4/T5zFfBUkSJ8+WodwmRFGfDWFSwn4oUTwzErWm
OMyy2BR41ktMPmwxNfhDDfYd5dsylUqwkP3f8gGfQsrcpRqMRpAKKQ9GmtdqHhAqwsuosCWpYkaB
dLQN4qbsycP/XVoJd7BD4grGJrl9ZvTQsJORRDtfsotvDup+kPnZXhavgvnTwn/RYtULozI7/EPM
+IHtUlwozxu6B+XD2cPdWOCryc9VA+On6XBWPAnfSe85jrD+Uss/PZRlQbOVIzcq90zMy1hn7lTU
aEx31aoL095/RDj/BGIXsz4nVTRI/iQ7JLP9s6P9D0f7zm/GM4hOLqZ9UY6Ky88cutj/mN3uzLWa
t4nmUT0XbOyq6V6NVslwmrw/3qXacfU4+OYn8ZL5gEKxcVule6CV16xDoaXVZPQy0H3+cxHyXpCD
L1XpmL71BzJNCld+t/CdrJzhaY0dhhkNr5pWWt7P4Is/yNH8QKrKQ/NzzFqOxRwqPlhnjrVqoPpK
cZF4zQV3zXWwtZUiuyixOWOWcPCPFlYhb04Efd0zj6dcI0Grdpt0GS7z44ZuieaCcaf/rsez6WOo
s2surtRBVPbVoIBL1d9FyOOFsuffsle2+5J+7+2S5747yX8s6IHiLvcwjgh6QtxmpfYU3Y1jBqAO
M1dV9CmxkhmwWFj90fZ/AVBLAwQUAAAACAAAAJldS90vrzAXAADqOwAAUwAAAENPUFlfVE9fS0lO
RExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9z
bWFydF91cGRhdGUubHVh3VvtbxtHev/uv2IAh1jSXlEvtnO2lE1AU7TESiJ1JGUnkZXFcnco7nG5
y+yLXmIouOI+FEW/NGiB4hAUjRGkH9oGDXAFikY49IMO+T90f8n9npnZN4qyfSlQFLUhcmd25pln
nvfnmeHSEjuIeLgUh+7xMQ+5w5KZY8V8g/kBG1r25DgMEt9hs8DzXP+YBSO25cbbyVCnAaMgtDEl
5MMgiOt3vMC2PHbQNkL+eeKGvKol7nLiTi3fAmytpga0/VFQGnLqOsc8XnbRP+VRhMHZ2Gbgj9xw
umi4LV8Ng7NstDeK8pGeO4yW8TEJQm452CPeZiP3jFfDJDo3RpYX8QvV2et2B4a2PPXj5SRarjv2
LAxM14+5H0djl3uOpgYOut1dg0bX69pyHARetNwWw/pimHmwv9kYtOr0Jp3Sa/UPdgfZJEnlpSjG
53LIo8SL05GjxLdjN/AZoV2d1ZjqNtygHsy4X53pWjjUahvMHYEJMRuxeMxpeJyEPvNdj3Hf2VDT
ImO0LgBp9yyaM1q3vSDiVTyqCRENn18bcF2bV+Ma2LkejYPTKnFt3eenr2J+FhuxHrtTHiSx8fii
tgjAJKzW7jD8k/2heIa8MFOfMddn7sxyw6j6KiN3yiZNz7qwEPcjQCu8xWpOIIDRP1AAXK1bMeR3
mMQ8qs6IujMvOXYxS3BQMvAYhK5PAvkmJf8JDwl8PT6Lsew0cCB4hqGNXI9rkqhYIFxM3tCYiX0T
Gum3GhPeWUCQMPGrtIIe8c91vPFIuySJsMhencRRrqRor/3hby1o3Nn15ffMu/o9s69//H7G/DG+
4rqW8y9dXK43M4jyKfc9C8uPOeFq+Y6SKKJQSs96NNYyJEiY0hkMrCq210euDyHabO73umZ/r9Eb
KCk3t7vdHfP5qqav6nGY8Fo2s8wY0plaeYPN8U8/WMy++h3rT60wZgeCK2wcBBMW//TDT6+x/Xh8
9b09rrPNq/9Cq+vzpufak9v3H0z0JHY9Y0YkripjoGujESwR+subxTpANj6f8Sq9rINHbb+fDPfD
wIYhqn0JWVD808oj3Sgfthn4vDy0tMudbk+Qmk3GV/+BPYyvL/+BxeH15bclljL/+vIv/TdtzNd9
Hs9vDPYQvadBOFnO7WxhiyRy61MrtsdVzRSQ3tNqQhiqkgJ+yi+AWXcjGFyf2zF3qrU5bm1ffXvO
Jtc//rdA9SuXvXCXnrnYyU8/XF9+bS/CHDhA2sVqtEIcRBAH/7iKzlqK1GcV5z6hVFSydP7SEnsa
xGNmB9MpAaG/mYUOK+To9GE+YSlAj+DUcyMgvUHrJdy3OXMj5rjHbhyxwPfO6wJeENVDPg1OeFWa
46KFUmvA/g9hIKIx0+p1klloCz0SHdUjFKiabqsqemg/REZNK0IEdiFw0meuo7i2SMj0VGyqNcKP
n3Eb+lJV6AjbWmKogpqJI6CT8PnJdAjeUzd6PjBW5oRQyt4EwvdPLrMhca/P2R++ItZ9ayufHy5i
oTRMBmn2RgqNaAEzCbNgTzRBBmWrJu715W+mEAmrJNp//PU/C8TUqPj6x29ddnL1DTu7em2zqeuP
2RB9/o1JRWpmhpRCEeVbCtwjXEBrB7pYJPa8nhIzakX3QSRVkxdSTKD4h6+uL/8GWGYEi13ogY+N
Xv0bukuWme1IGtOc3wKAB1K7LDMCqbqAFdCdsTDuNGIR7Qso0r4kfuSPgbCTeLztV1d1IsfiqYp1
IsTZYKnLqVaFF1AKINjS6vW6PdYJUjlgKiCprUfJEEs8Wl2rrR/Ts3b4MnzpH0Fhdch6reT8FiK2
0BNyIcOKh2l8oSK9PMTQtq5+R2S8+jaXk7dRl7p/A4/yjRjx43/GHzHFRxmjsh14MY/XNT2YmHKV
nsQmgyFepcQycuUsckQo3kG7rnaSThWxQ9kJYHdzg6DmHAzJ5GwwDq5exwz+4O9cNsXmFu/p6vWM
OdeX3/nHQlIKkceFJHJG3r26kOdqMBohZOcli5TAD54Z6o0htFrqr3QNUks1GcsgXlEqDgMnJuoI
fnJzFc3rIAU2iKiMKDPtjeeN9m7j6W6LVWHla6x6WDmt1CtLR/dr72klipI9zcR7sTg0ESdIMwGE
sA6scZ0NbtqSjwrMVRGFH5y+la3Znmchn8G/5LumfWUTpGrURGAoHrPN9lqNzU9Y7smUkJe4nc4G
w3LDnvMxa2EKESWD3Tzo9VqdQQY9DxGhHSQzs7F79S++og+k6GtX2KPvKFIsYRDVirJzQ3Sm3E8U
UZRFUdTvB6P4lNyuIukff/33bLW+Vn/I+rE1RLyswz6Ybsynpmgbr7LdKAg7i50DW2ZFLi1gUSbR
wpIJ/C/0eeiDEFoj40UoT3GBxTAzhszZwjwmLVv1JuzOX8tWSubZmBR3fPWN8AxgxOTq94LcGX4X
F4K+CGN2hYY4rnXsIwhy7Wid8mcVuYlcOhpzL4tCItHluSeIY/xZEsuY2B7DffKoPm9QyR8jUSxy
jYLv6HwKNZ8Uk6M0yVlkliNrxDfdMAUE+VNwDYOSHiF3BHY6ccSoTI6sKOKQ9Gy0hvcIIYPwHF6i
x2cBrGvWxRLfOrFcT8jMQjxivAWmnjt143lUviwlZ+WUrBgr/Hm5ctFCul9wZMwR55OqhleFqfRK
zr6ZQxcBpSspIBGHBEKPx/WpdVZd0QnMktxc7V3AzaXxcqa004VsPgu3Af1DMUbCjmCNpef+7PAz
eO57L/2PyHfrq7VilN1FiEyyN/M4FBGsCkIn2oBrYBaYAimMED8JUbPO2ZCz09CNEcjLqDoqWPxq
HSvUtFrRkagyg57jtojtIoon8yT7Y+PVhagXnFC1AJtQK1T69zUqAbD48ORIOjAuMluxSFwoRYBc
EVIEQwLW2p3njd32ptlv/fKg1Wm22LPWC3Oz3R+0O82Bud9tdwZ91t/uIrFF7/5uo9naI5PbhuXd
Otht9Mz9xmCb4WGrZT7rNfZa5l8c7O2zZ43+wGx29/C2DU9n9ge97k6LbR700NHtsO7zVm+3sb/f
7mxhWGfQaA5Y4+N23+x0B2br4/3ddrM9MAfb6ElfAxWsvAAo8hFToCiedrudLUY7aNB2MKTR3toe
dFr9ftZgAgm2B/PWHnQPmtt409pn6W4HSONZq7PJugcDs/vMfNo96Gz2Wa8FnPst9rTR3AGg5g7r
dE3Cmb5TJPufdMzNXnd/v7WZVdUswcqM5P3Wbgsj9xtbLQZaHrB+s9fd3QXOorfT2s1m8hMqsmUT
M8T62+3W7qbE9GAfmDWJnp9kD+bzNfaiMWhub3a3QLf9gwHrYMvPwYAWMGyy/k6beAQCsP1W75lY
25QGn+33us/aCE4IQfRBLvoSW7P7tN/qPS/sTBTqMvwQfbgjlzumi2CSOaHl+qZUFDPyAqSckW/N
EMbEZsHasWwWoJjJjH2eWCHyV0RikNVREiEDcaPAsyi7S/womZHlpOEzODSPW34yM9OB5A9M6Q8w
yx+7QzcWldgIRhZzxHhzFFpT+FVLYEZpcGFNB7ghQzIRYJmpdodY25TWQ7gdM4c81zat2HTcaEZK
SZk4OeEMHxheB9bBtJRjiS2Ppw2o9JSHJo9sa8bNLyitcVzxygrPTRhOk+w2USAa0gpEOYdFdsi5
j+XJRmE7RM7ENQUVKFxzReVadVBh2ANMbOfULBEKVgKL8LOxlURx1k6JppojCyGaCO6mPKO3asp3
08B3MUO1sBT3Iw7kTizPdWAi/cTyTFWeJuSTiCgCG4o+x0ybqoAqWVmUE0Jbgk4prJpDyzHxUpYA
VN8sOOUhAvo0wbESqrJk7zMB9pPphJ9nEkxgiG3gSsSGGIL810RsASvKo1SPBSZSMzPn4LACC8ZB
6H5BUDym5poktgBBNJtZx0TAzxO8imQrkxBqUGGx1JwgAoSEWFEMabH5jFbD7ISb0yinBZ5HXhKJ
h5D/ShSrTETuqZwLoYcKxnAAU6GPbMJDn3vyWXw4CUSdsrSUPKCdV6QPkdGUTIdDOjZ5GMIXKYoJ
EWUOj859O3WQpNPBEIHQCWmfoiwgQA+JFrQpMd31kyDJzyEK0RdkCg6yGul2EheTNiqyv9Lusr4a
4aTOeINFQRLaXERMTKgtFTECtrr2GInuU2S5Ghykb5NFMZDPZPU3WuGiVPtKyPq+ukjrxr6xkhXs
KVUs++CqDCVqL32tVI1Xnts6NmhOHhMcNpY+NVeWniDt08tpH41FZiddiozqSgmZghjp0pnr4Js+
o4p+VF5CQdBFmqnLBWk11RafWjnXo9UjkfzejaMPjNXH8hkroLEmG3KpD4zHNzGTkQ0hZahA41B+
H6WVdjyLKKg72G71tBuTJc3TSUa13KaZK7X7qzemQRoO7+Lj/iqiHzIXdUgVOFx9lZFRX0SvCx3S
gAjTN/w5qMWSkUo8JVsACwHMrVyxyiyQowu0V6GzsiWH1pGMSIsbUEvokE1rER7S9hwCnaPbsBjR
gRtEF2My6RXOuozd4Wf60X0gZy19QcjdlAXp4A/Fl8JUgj68K78JX/G2hCj9IyWB7dBFpCpWTRUl
X9CAzuiydlYrK00BB2WjD/EhpejuSSaLJ/P1ciyaGq18QvUEfKOgWFRyqCFyZjkco9AxcZHViMEp
Z05u3S9m1OsamY6TG7ueb98qmBKcEL8785PLSY4wwGSEBEWJmvKQUKqGiPrFdu/Sp8BPHsXJ5SJE
S1V6I5cpyZlSDZPCxt5mn3bkF04kJ4UTSQGBlpoDcICIHNMmiiBKXSdH84d/pb1juq6RmcQsfC3K
e+zQisbvYvWzgqDQChE+kLCJk3py53BTjMKwdzf7YeIhpn31SiseXrPd7pYpAmbAkeG3mXdd6HOj
5Yh8KCL1Qctsbjc6Wy01WoSMdHkAkVQoA0mMF8G62e5st5+2B4i0aWxPRGLloQwxgkN3D7I5iN4H
3Z6a4hJ5EG7F/IRoRhcUkLuKY+SU6Sq5AeNhh2nOloxVKM1eOkZA7GDwFoAe9Fpmp71rbh00ehK6
Y4GdcOB0miSDJNrpL3eBMYjS3FFIyKryvjhbXkewavk+bcJzh6ElqiA77c4m0rjd9tNeA0lLv9no
LJho23VnKKZDLhPfWTzR3Ox2JGk/5X63v84Op8g/jlh/t/tiHVM+bXW6fZNaoG57kI58trfO+skM
AQqSjDA9RpLjn+2ZIsNS2xGjxe0PUac8c8sDZc6Xo0/Jiir8O+zUmvBkhtEHnX5zu7V5sNvaNF80
diTGA24J9joU6B2099SJJUa3kQsTshc/O+6g0nPJ5leie5XDyr3KEXsuz/nXYR8rjvpfhx2t1D+q
OPdqGPie8lYnPFzgpqB6rQakx6S8GA7LkBXokg3MXM90Nhf+0HLL2UdliT7Xs48am6uEEwRlkIVx
CgvGSWissE5084FWEcfy4eHqUXb8fgN9AVGdXYaHa0cbbIjwYJIWoW+7xfBWQ7a0RLVf34ECsU+R
ZVdlGqWzZq/5YA30tE4C10HkzlVCyKjMw75wZ0yecopsB33qUGbeMnq86uuTWhZuqIKQa6zCYIME
1qFLmyOBqiOTCKt+Ze3R+yLGEfW2kRcE6FymzlKRqLgxq3h7JZjAUun4mz9lR5eWXao4C8I7IL8Y
LKmNnry2bOnDWhZGY0h9iNeiN6/vfbAiD8XvP1x78vDJ+79Ye/K+OIYXuIhy/a0g9Zmxoq9uZKR4
sKbEwaqsfWkMK2vqhABx3ky6R6tIDmuZODMsdg1F18yY3VtTV1sUlpl0qCwhtNPa/sUdufyKvvbo
Ea2f7teViP0KiD3O+wPHMcCcm5yRSkevjdUUb6KWrz948vjx2pO1B48fZqclGzkGxHl/0bUjjMhr
iL6RkfdRTrC7ESEm17khJ3q+hMCDJEqP1ofnMa+6tdpRrUQhiWq+yMKbUJD36kiHxwxdHpVuHFCf
5enI3iNO9U59pRCT8ILap5NvGj0fua4eGZwMABe6nd9mQGoCFVoDj6C1eHrDw4MH6ZMkoP5Qtu5G
C57EmgUIcyiJz7Gh7e+8XFl5gL+HIlwifBB1YW42Xh0cjNapnMyrcqIe1SAVijaHd9WDMMMC4ir+
1jSxuNpaCvvNW1xJ8ZfkFi3CZoMp+suv+3clGvfvRgsiVNspx7YKO7J15b3Yji7RfYS/9zVdYVL8
vqu4eksTEB6KpwzfdHJt4bGJHXget+NqGASxPgl1OjHxiuKm4BeyfMcNDRpOF8K2xogStygYMuWR
TXqlcQthpLZREDeCUDqWuR2EVj4NEjZPTEHf3KtSejcSttCV50102kTjlZnzC4lQ+b9Zamztdp82
dit1hMUqXXrXmQgM/gezZRz8c2aqonM2Nb2AmFKMaEyJy9wVRcGTQ6GVIinyb3XshTxJjNbLDkYZ
NevDYX42LdlON3ORjYjLf6wU/ssjYHm6uZmfbiKi2yP5W6eYo6pqatLNP7Ui137ICo1HxcYD1di3
EKq+GEOXHhZ7TkWPVjsU4n2USZQnSi2qhKjVdK11JqvnAoMAUgQxrmqVT5YqUwRgrLK9Xtlbr/Rp
aEfmTyIRoyxKp8R6Iumqp+VdRhRHE1qOdAMPNkId0EE26DJWkIhSOLIP16daAuVhBzOqx3H3eEwV
ZbIW2UkaFe0iVlW1OsYteyzv5WV5nkRIFPfSYTUC2hSpJ9Uf7dAdpsd1ojIryo54Y7vi2qwuTiIR
Gjni6N6y7SS07HMC0ldoiG0BKU/UUQW15GGl61cf61KqVNKoDAhcDWSBAuK9lrw5WzKJJCvFUDEP
6Mn53oSdRwkiBzbE8W9B2oV0uwhvH6yu/EIFDJGU/BSh1HSS9L/KJsxVVC9KKgEgkzC3R5NF5ugm
WhOBleALKan2zkhp2SV0WdKSdCum/mX0sttcAsT8JY1h4nqONLFlc6/T5mvFQ3lxU2nhZYDSZSXI
gzVSMn4exXzKGvvtuaP6AlRaJjNq8kqwRMd8s4VLUy+ERO+R5rXVkYkV2mMqohPc0qU/J7CjzEWh
kUyJetpG6c4BDZq/drCZjl2widz50UyCXNwCQU+vQpDbKV4rgGJ7Rlk2y6iIEfLCRHb1wfKI9eeU
R0fkEgsAY+SKClydC4O1NA82v3GBwbUMKHK6Y1EnuWV3dEvWiEXatxyKKUT0zI+PyjemeRiqjKdw
Q2ZkKBSyuxSAqWunQ40CNBnVLg46iuGQup9AvzwgqtxKrnyOuKRLNJALyjHle7DqFodCuS7W0Ecq
Ns8v+dJ8ytpAwnCaknDu/rfUWTrdqeKzdCmix6H08Id04Bch08PAY+7zUBzQKpElE8tF0UCYf3Ug
A9sQkU9I/JDL81yhWfWSLHk8L3a+Pdj52VpWCrpuCSEEMlT49eZCiPmwQTrBdw0bJnwWGypVNXW/
kNAIONkmvzSI3RIVMYc+7q8Kq0qPH66q28w5a4t7uRHvKIyE5BRCZalh0Bp5JbZoUeUrZVILkTOd
QaSzFv44I6E7dmx49TpgNj7+n/wuYX5bb/ttAql/9sMpbVF6kdnuG7a2WDcrxGmVKUnydmWPYrRi
+pHS6Q2e7Q17llul633k4Ar31eXV7n+k2uT1j//q09WnOLj6ZuGm09rHkydP8ujFhp65hH1akqKb
DoiHtLLmRmZl5YEjjLEuNq27MnyYU9EMnLp+N6/FBX8xPzTLCozszVzJryhruerNESm+/hGcz6+8
i/ulbxf08g+Q/vzfQCwIb2bF6OZ/5QcR76LXuTkp/Tgi/5ED5uYaZF9ffmez4fXlb/9v/7ChdI32
XchQWO7n/Ehh3igXQM47LeJ+2W8t/m2ivBV9w4Z92t5ff+mXzE8KVmQqe3SPWh59yCv36ncqMH3o
gKX4K5iEcSB+rMEKhsS5vvx3ZIl4n7Dj68vv6bJWkDhIstKfSK4+upi79P/xPHLxWHYo6LldIomh
a8eXXwvb/JW4/38js7/9txeK5Ht3/gRQSwMEFAAAAAgAAACZXfGhdsAIAAAABgAAAFUAAABDT1BZ
X1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29w
bHVnaW4vdXBkYXRlLXZlcnNpb24udHh0MzQyMTTgAgBQSwMEFAAAAAgAAACZXUXD5Q73CAAA/hIA
AA0AAABSRUFETUVfVkkudHh0pVjBchu5Eb3zK7rKh9hecmjTzqZiVaVKorQy11xRRcpxZV0pE5wB
OVhhBrMARrS2fMyX5Cdyz6fkS/IawJAjW7WH5GJrZoBG9+vXrxt8QufT6+WCZrWXtV+VSuriP//4
J73MJtkLWnmx0XIweP78b4v3S5pd3Vxc3WQUHqaLq5vlYp49f07n8k5q08iCNvd0bvLSKF+2dyob
DPp2aau0l9ZRWyt+XWCDN21eutxKWVNuai9y70jV9G6xlKKQlr6jn2W9WJGp6Reh9MaaWyx9p+pC
S5fRzFNhpKPaeLKyEcpGk1QKW+yFlWQsNdZ4mXvypaRaeHUnkwFiP+xW5BKufjw3+1obUdCillOt
8tu/Py29b9yb8XjHAW2y3FTj4hjfeFca53ctjhrdBoNjK7UUTrqxFl46j9XR5jjA/KkPx6fuGLx1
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
gaAmwuj/KrJXWncXzBNaaUAz/iBu5fFSC9S05r4ZhbE39GCuDQqG6STe4qNoRVXGujvFqHK0PMB0
cYWZL85T6GTMXNPuyt+b4veSf2jhsX8UB/fQlZQtRg2yfR9vLsN0O2UbhxTF+YBtKssWDqMmFBYA
fZzPphdXq4v/4ZcQlPJmzAiNk41noRPEn7tQfRWumf8FUEsBAhQDFAAAAAgAAACZXZ8rGjybBQAA
hQwAAFAAAAAAAAAAAAAAAKQBAAAAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNo
aWVsZC90b29scy9HaG9zdEd1YXJkX0ludGVudEdhdGVfSU5TVEFMTC50b29sUEsBAhQDFAAAAAgA
AACZXXIpFDElAgAA1gMAAE8AAAAAAAAAAAAAAKQBCQYAAENPUFlfVE9fS0lORExFX1JPT1QvLmRj
cHJvX2ludGVudHNoaWVsZC90b29scy9HaG9zdEd1YXJkX0ludGVudEdhdGVfUkVNT1ZFLnRvb2xQ
SwECFAMUAAAACAAAAJldf6wX47ICAAAJBQAAUQAAAAAAAAAAAAAApAGbCAAAQ09QWV9UT19LSU5E
TEVfUk9PVC8uZGNwcm9faW50ZW50c2hpZWxkL3Rvb2xzL0dob3N0R3VhcmRfSW50ZW50R2F0ZV9S
T0xMQkFDSy50b29sUEsBAhQDFAAAAAgAAACZXRHa2dZ3AAAAlAAAAEoAAAAAAAAAAAAAAKQBvAsA
AENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29scy9JbnRlbnRTaGll
bGRfQk9PVF9QUk9CRS50b29sUEsBAhQDFAAAAAgAAACZXaW3n29tAQAAowIAAFAAAAAAAAAAAAAA
AKQBmwwAAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29scy9JbnRl
bnRTaGllbGRfRElTQUJMRV9BVVRPQk9PVC50b29sUEsBAhQDFAAAAAgAAACZXUsaWo05BQAAqAsA
AE8AAAAAAAAAAAAAAKQBdg4AAENPUFlfVE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVs
ZC90b29scy9JbnRlbnRTaGllbGRfRU5BQkxFX0FVVE9CT09ULnRvb2xQSwECFAMUAAAACAAAAJld
z2+nWeoCAABfBQAATgAAAAAAAAAAAAAApAEcFAAAQ09QWV9UT19LSU5ETEVfUk9PVC8uZGNwcm9f
aW50ZW50c2hpZWxkL3Rvb2xzL0ludGVudFNoaWVsZF9SRVBMQUNFX0xFR0FDWS50b29sUEsBAhQD
FAAAAAgAAACZXVsIM60YAgAA3gMAAE4AAAAAAAAAAAAAAKQBchcAAENPUFlfVE9fS0lORExFX1JP
T1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29scy9JbnRlbnRTaGllbGRfUkVTVE9SRV9MRUdBQ1ku
dG9vbFBLAQIUAxQAAAAIAAAAmV2zMzQ7xwwAAH4hAABGAAAAAAAAAAAAAACkAfYZAABDT1BZX1RP
X0tJTkRMRV9ST09ULy5kY3Byb19pbnRlbnRzaGllbGQvdG9vbHMvSW50ZW50U2hpZWxkX1VQREFU
RS50b29sUEsBAhQDFAAAAAgAAACZXQjHkH7zAQAAcQIAAEgAAAAAAAAAAAAAAKQBIScAAENPUFlf
VE9fS0lORExFX1JPT1QvLmRjcHJvX2ludGVudHNoaWVsZC90b29scy9JbnRlbnRTaGllbGRfVVBE
QVRFX1JDLnB1YlBLAQIUAxQAAAAIAAAAmV2mcFULhAAAALAAAAA5AAAAAAAAAAAAAACkAXopAABD
T1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9CT09UX1NIQTI1NlNVTVNQ
SwECFAMUAAAACAAAAJldwPHH+E4EAAB/BwAANAAAAAAAAAAAAAAApAFVKgAAQ09QWV9UT19LSU5E
TEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvU0hBMjU2U1VNU1BLAQIUAxQAAAAIAAAAmV3m
htyTEgoAAMYYAAA4AAAAAAAAAAAAAACkAfUuAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3Vh
cmRJbnRlbnRUcmlhbC9ib290LWxhdW5jaC5zaFBLAQIUAxQAAAAIAAAAmV0XeyIe+AAAAK8BAABG
AAAAAAAAAAAAAACkAV05AABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlh
bC9kY3Byby1pbnRlbnRzaGllbGQtYm9vdC5jb25mUEsBAhQDFAAAAAgAAACZXfwDUCqFAAAAsgAA
AEwAAAAAAAAAAAAAAKQBuToAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRy
aWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9fbWV0YS5sdWFQSwECFAMUAAAACAAAAJldjTE3
CTgEAAB0DQAAVQAAAAAAAAAAAAAApAGoOwAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJk
SW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2RldmljZV9wcm9maWxlLmx1YVBL
AQIUAxQAAAAIAAAAmV1Jx1xzegQAAIoIAABUAAAAAAAAAAAAAACkAVNAAABDT1BZX1RPX0tJTkRM
RV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vZ2Vz
dHVyZV9ndWlkZS5sdWFQSwECFAMUAAAACAAAAJld03+8K7IEAAD7CwAAVgAAAAAAAAAAAAAApAE/
RQAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRn
YXRlLmtvcGx1Z2luL2dlc3R1cmVfcHJvZmlsZS5sdWFQSwECFAMUAAAACAAAAJld97za2fwjAACQ
fwAAVAAAAAAAAAAAAAAApAFlSgAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50
VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2dsb2JhbF9zaGllbGQubHVhUEsBAhQDFAAA
AAgAAACZXctg4f3zCgAA6QwAAE4AAAAAAAAAAAAAAKQB024AAENPUFlfVE9fS0lORExFX1JPT1Qv
R2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9ndWlkZS8xLnBu
Z1BLAQIUAxQAAAAIAAAAmV3IIip5hAoAAAAMAABOAAAAAAAAAAAAAACkATJ6AABDT1BZX1RPX0tJ
TkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4v
Z3VpZGUvMi5wbmdQSwECFAMUAAAACAAAAJld5ZmPdOwQAADKEgAATgAAAAAAAAAAAAAApAEihQAA
Q09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRl
LmtvcGx1Z2luL2d1aWRlLzMucG5nUEsBAhQDFAAAAAgAAACZXXvgKKq0EgAAvhQAAE4AAAAAAAAA
AAAAAKQBepYAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJv
aW50ZW50Z2F0ZS5rb3BsdWdpbi9ndWlkZS80LnBuZ1BLAQIUAxQAAAAIAAAAmV2vke5NPBgAAMwa
AABOAAAAAAAAAAAAAACkAZqpAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRU
cmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4vZ3VpZGUvNS5wbmdQSwECFAMUAAAACAAAAJld
7huHXXkJAADEGgAAUgAAAAAAAAAAAAAApAFCwgAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1
YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2ludGVudF9nYXRlLmx1YVBL
AQIUAxQAAAAIAAAAmV107rTV8wEAAHECAABjAAAAAAAAAAAAAACkASvMAABDT1BZX1RPX0tJTkRM
RV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4va2V5
cy9naG9zdGd1YXJkLXByb2QtMjAyNi0wOC5wZW1QSwECFAMUAAAACAAAAJldDUFpVPMBAABxAgAA
YQAAAAAAAAAAAAAApAGfzgAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJp
YWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2tleXMvZ2hvc3RndWFyZC1yYy0yMDI2LTA4LnBl
bVBLAQIUAxQAAAAIAAAAmV3tqwE+0wAAAF0BAABTAAAAAAAAAAAAAACkARHRAABDT1BZX1RPX0tJ
TkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVudGdhdGUua29wbHVnaW4v
a2V5cy9rZXlyaW5nLmx1YVBLAQIUAxQAAAAIAAAAmV3OnyeoLgEAACkEAABVAAAAAAAAAAAAAACk
AVXSAABDT1BZX1RPX0tJTkRMRV9ST09UL0dob3N0R3VhcmRJbnRlbnRUcmlhbC9kY3Byb2ludGVu
dGdhdGUua29wbHVnaW4vbGljZW5zZV9jb25maWcubHVhUEsBAhQDFAAAAAgAAACZXfE6fFK/BgAA
GBMAAFUAAAAAAAAAAAAAAKQB9tMAAENPUFlfVE9fS0lORExFX1JPT1QvR2hvc3RHdWFyZEludGVu
dFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9saWNlbnNlX2NyeXB0by5sdWFQSwECFAMU
AAAACAAAAJldCv7HytcBAAADBAAAUwAAAAAAAAAAAAAApAEo2wAAQ09QWV9UT19LSU5ETEVfUk9P
VC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2xpY2Vuc2Vf
Z2F0ZS5sdWFQSwECFAMUAAAACAAAAJldvvx/LSoOAABuLwAAVgAAAAAAAAAAAAAApAFw3QAAQ09Q
WV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtv
cGx1Z2luL2xpY2Vuc2VfbWFuYWdlci5sdWFQSwECFAMUAAAACAAAAJld3CQtO9gKAADGKQAAVgAA
AAAAAAAAAAAApAEO7AAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwv
ZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL2xpY2Vuc2Vfc3RvcmFnZS5sdWFQSwECFAMUAAAACAAA
AJld1iVZ/6AaAABdVwAASwAAAAAAAAAAAAAApAFa9wAAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9z
dEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL21haW4ubHVhUEsBAhQD
FAAAAAgAAACZXTkoWEIfDQAA9C0AAFUAAAAAAAAAAAAAAKQBYxIBAENPUFlfVE9fS0lORExFX1JP
T1QvR2hvc3RHdWFyZEludGVudFRyaWFsL2RjcHJvaW50ZW50Z2F0ZS5rb3BsdWdpbi9vbmxpbmVf
bGljZW5zZS5sdWFQSwECFAMUAAAACAAAAJldS90vrzAXAADqOwAAUwAAAAAAAAAAAAAApAH1HwEA
Q09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwvZGNwcm9pbnRlbnRnYXRl
LmtvcGx1Z2luL3NtYXJ0X3VwZGF0ZS5sdWFQSwECFAMUAAAACAAAAJld8aF2wAgAAAAGAAAAVQAA
AAAAAAAAAAAApAGWNwEAQ09QWV9UT19LSU5ETEVfUk9PVC9HaG9zdEd1YXJkSW50ZW50VHJpYWwv
ZGNwcm9pbnRlbnRnYXRlLmtvcGx1Z2luL3VwZGF0ZS12ZXJzaW9uLnR4dFBLAQIUAxQAAAAIAAAA
mV1Fw+UO9wgAAP4SAAANAAAAAAAAAAAAAACkARE4AQBSRUFETUVfVkkudHh0UEsFBgAAAAAmACYA
ThIAADNBAQAAAA==
