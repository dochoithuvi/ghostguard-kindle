-- Heavy-ghost regression simulation (no Kindle needed).
--   KOREADER_DIR=/path/to/koreader luajit scripts/test_ghostguard_heavy.lua
-- Drives GhostGuard's real core/observer/profile/adaptive/storage code. When
-- KOREADER_DIR points at a KOReader checkout, the real GestureDetector is used;
-- otherwise the KOReader-dependent scenarios are reported as SKIPPED.

local P = "packages/ghostguard/source/payload/dcghostguardpro.koplugin/"
local KO = os.getenv("KOREADER_DIR")
local tmp = os.tmpname(); os.remove(tmp); os.execute("mkdir -p " .. tmp)

-- KOReader stubs -----------------------------------------------------------
local writes = { atomic = 0, opens = 0 }
local real_open = io.open
io.open = function(path, mode)
    if mode and mode:find("[wa]") then writes.opens = writes.opens + 1 end
    return real_open((path:gsub("^/mnt/us", tmp)), mode)
end
local real_rename, real_remove = os.rename, os.remove
os.rename = function(a, b) return real_rename((a:gsub("^/mnt/us", tmp)), (b:gsub("^/mnt/us", tmp))) end
os.remove = function(a) return real_remove((a:gsub("^/mnt/us", tmp))) end
local known_dirs = {}
package.preload["libs/libkoreader-lfs"] = function()
    return {
        attributes = function(path, key)
            path = path:gsub("^/mnt/us", tmp)
            if known_dirs[path] then return key and "directory" or { mode = "directory" } end
            local f = real_open(path, "rb")
            if not f then return nil end
            local ok, _, code = f:read(0)
            f:close()
            local mode = (not ok and code == 21) and "directory" or "file"
            if mode == "directory" then known_dirs[path] = true end
            return key and mode or { mode = mode, size = 0 }
        end,
        mkdir = function(path)
            os.execute("mkdir -p " .. path:gsub("^/mnt/us", tmp)); return true
        end,
    }
end
local wall = 1700000000
os.time = function() return math.floor(wall) end

local input
package.preload["device"] = function()
    return { model = "KindleBasic4", input = input,
        screen = { getWidth = function() return 1072 end, getHeight = function() return 1448 end } }
end

-- Minimal Input: same slot bookkeeping as KOReader's input.lua --------------
local function make_input(detector_factory)
    local i = { ev_slots = {}, MTSlots = {}, active_slots = {}, cur_slot = 0, main_finger_slot = 0,
        disable_double_tap = true, timers = {} }
    function i:newFrame() self.MTSlots, self.active_slots = {}, {} end
    function i:setup(slot)
        self.ev_slots[slot] = self.ev_slots[slot] or { slot = slot }
        if not self.active_slots[slot] then
            self.MTSlots[#self.MTSlots + 1] = self.ev_slots[slot]; self.active_slots[slot] = true
        end
        self.cur_slot = slot
    end
    function i:setTimeout(slot, ges, cb) self.timers[ges .. slot] = cb end
    function i:clearTimeout(slot, ges) self.timers[ges .. slot] = nil end
    function i:registerEventAdjustHook(h) self.hook = h end
    function i:handleTouchEv(ev)
        if ev.type == 3 then
            if ev.code == 47 then self:setup(ev.value) else
                self:setup(self.cur_slot)
                local s = self.ev_slots[self.cur_slot]
                if ev.code == 57 then s.id = ev.value
                elseif ev.code == 53 then s.x = ev.value
                elseif ev.code == 54 then s.y = ev.value end
            end
        elseif ev.type == 0 and ev.code == 0 then
            for _, s in ipairs(self.MTSlots) do s.timev = ev.time * 1000 * 1000 end
            local g = self.gesture_detector:feedEvent(self.MTSlots)
            self:newFrame()
            return g
        end
    end
    i.gesture_detector = detector_factory(i)
    return i
end

local function real_detector(i)
    package.path = KO .. "/frontend/?.lua;" .. package.path
    local GD = require("device/gesturedetector")
    return GD:new{ screen = { getWidth = function() return 1072 end, getHeight = function() return 1448 end,
        scaleByDPI = function(_, v) return v * 300 / 160 end, getDPI = function() return 300 end,
        getTouchRotation = function() return 0 end, getRotationMode = function() return 0 end,
        DEVICE_ROTATED_UPRIGHT = 0, DEVICE_ROTATED_CLOCKWISE = 1,
        DEVICE_ROTATED_UPSIDE_DOWN = 2, DEVICE_ROTATED_COUNTER_CLOCKWISE = 3 },
        -- class-level tables in KOReader; isolate each scenario
        active_contacts = {}, contact_count = 0, previous_tap = {},
        input = i }
end
if KO then
    package.preload["logger"] = function()
        local n = function() end
        return { dbg = n, info = n, warn = n, err = n }
    end
    package.preload["util"] = function()
        return { tableDeepCopy = function(t) local o = {}; for k, v in pairs(t) do o[k] = v end; return o end }
    end
    package.preload["ffi/posix_h"] = function()
        pcall(require("ffi").cdef, "enum { CLOCK_REALTIME = 0, CLOCK_MONOTONIC = 1, CLOCK_BOOTTIME = 7 };")
        return true
    end
    package.preload["ui/geometry"] = function()
        local G = {}; G.__index = G
        function G:new(o) return setmetatable(o or {}, G) end
        function G:distance(b) return math.sqrt((self.x - b.x) ^ 2 + (self.y - b.y) ^ 2) end
        function G:midpoint(b) return G:new{ x = (self.x + b.x) / 2, y = (self.y + b.y) / 2, w = 0, h = 0 } end
        return G
    end
    package.preload["ui/time"] = function()
        return { huge = math.huge, ms = function(v) return v * 1000 end, s = function(v) return v * 1e6 end,
            to_ms = function(v) return v / 1000 end, now = function() return 0 end,
            format_time = tostring, realtime_coarse = function() return 0 end,
            monotonic_coarse = function() return 0 end, boottime = function() return 0 end }
    end
    G_reader_settings = { readSetting = function() end, isTrue = function() return false end,
        nilOrTrue = function() return true end, has = function() return false end }
end
local function stub_detector()
    return { active_contacts = {}, contact_count = 0, previous_tap = {},
        getContact = function(s, n) return s.active_contacts[n] end,
        dropContact = function(s, c) s.active_contacts[c.slot] = nil end,
        feedEvent = function(s, tevs)
            local out = {}
            for _, t in ipairs(tevs) do
                if t.id == -1 then
                    if s.active_contacts[t.slot] then out[#out + 1] = { ges = "tap", pos = { x = t.x, y = t.y } } end
                    s.active_contacts[t.slot] = nil
                elseif not s.active_contacts[t.slot] then
                    s.active_contacts[t.slot] = { slot = t.slot, current_tev = t, down = true,
                        initial_tev = { x = t.x, y = t.y, timev = t.timev } }
                end
            end
            return out
        end }
end

-- Runtime under test ---------------------------------------------------------
local CLUSTER = { x_min = 300, x_max = 420, y_min = 600, y_max = 760, count = 20, missing_x = 0, missing_y = 6,
    low_major = 16, short = 20, incomplete = 6, base_score_sum = 160, confidence = 0.9 }
local function new_guard(opts)
    opts = opts or {}
    input = make_input((KO and not opts.stub) and real_detector or stub_detector)
    package.loaded["device"] = nil
    local config = dofile(P .. "defaults.lua")
    for k, v in pairs(opts.config or {}) do config[k] = v end
    os.execute("rm -rf " .. tmp .. "/.dcpro_ghostguard " .. tmp .. "/GhostGuard_Reports"); known_dirs = {}
    local Core = dofile(P .. "ghostguard_core.lua")
    assert(dofile(P .. "goodix_crashshield.lua").install(Core))
    local License = { new = function() return { check = function() return true, "TEST" end,
        statusText = function() return "TEST" end } end }
    local guard = Core:new(config, dofile(P .. "storage.lua"), dofile(P .. "touch_observer.lua"),
        dofile(P .. "profile_manager.lua"), License, P)
    guard.profiles.approved = { ready = true, profile_kind = "GHOST_CLUSTER",
        clusters = opts.clusters or { CLUSTER } }
    if opts.probation then guard:setProbationRemaining(opts.probation) end
    local ok, adaptive = dofile(P .. "adaptive_bootstrap.lua")(guard, config)
    assert(ok, adaptive)
    assert(guard:start(config.protect_mode, "test"))
    return guard
end

local now = 1700000000.0
local gestures = {}
local kernel = {}   -- kernel-side per-slot dedupe, as in input_handle_abs_event()
local kslot = 0
local function reset_stream() now = now + 100; wall = now; gestures = {}; kernel = {}; kslot = 0 end
local function raw(t, c, v)
    local ev = { type = t, code = c, value = v, time = now }
    input.hook(input, ev)
    local r = input:handleTouchEv(ev)
    for _, g in ipairs(r or {}) do gestures[#gestures + 1] = g end
end
local function abs(slot, c, v)
    if kslot ~= slot then kslot = slot; raw(3, 47, slot) end
    kernel[slot] = kernel[slot] or {}
    if kernel[slot][c] == v then return end  -- unchanged values are never sent
    kernel[slot][c] = v
    raw(3, c, v)
end
local function wait(s) now = now + s; wall = now end
local function syn() raw(0, 0, 0) end
local id = 0
local function down(slot, x, y, major)
    id = id + 1
    abs(slot, 57, id); abs(slot, 53, x); abs(slot, 54, y); abs(slot, 48, major)
end
local function up(slot) abs(slot, 57, -1) end
local function tap(slot, x, y, major, dur)
    down(slot, x, y, major); syn(); wait(dur or 0.06); up(slot); syn()
end
local function count(name)
    local n = 0
    for _, g in ipairs(gestures) do if g.ges == name then n = n + 1 end end
    return n
end
local function tapped(x, y)
    for _, g in ipairs(gestures) do
        if g.ges == "tap" and g.pos.x == x and g.pos.y == y then return true end
    end
    return false
end

local seed = 7
local passed, failed = 0, 0
local function check(c, m) if not c then error(m, 2) end end
local function scenario(name, fn, needs_ko)
    if needs_ko and not KO then print("SKIP  " .. name .. " (set KOREADER_DIR)"); return end
    reset_stream(); seed = 7
    local ok, err = xpcall(function()
        fn()
        -- A parser exception would silently switch protection off and make
        -- "nothing was blocked" checks pass for the wrong reason.
        local owner = input._dcpro_ghostguard_bridge.owner
        check(not tostring(owner.last_error):find("KOReader_HANDLE_TOUCH", 1, true), "parser fault: " .. tostring(owner.last_error))
    end, function(e) return debug.traceback(tostring(e), 2) end)
    if ok then passed = passed + 1; print("PASS  " .. name)
    else failed = failed + 1; print("FAIL  " .. name .. "\n      " .. tostring(err):match("[^\n]*")) end
end
local FINGER, WEAK = 60, 10

-- Deterministic pseudo-random ghosts
-- Park-Miller: every product stays below 2^53, so doubles are exact.
local function rnd(a, b) seed = (seed * 48271) % 2147483647; return a + seed % (b - a + 1) end
local function storm(seconds, per_second)
    for _ = 1, seconds * per_second do
        tap(rnd(0, 1), rnd(30, 1040), rnd(30, 1400), rnd(4, 18), 0.02)
        wait(1 / per_second - 0.02)
    end
end

-- Ghost strips, the usual failing-panel pattern: runs along one column or row,
-- so the kernel omits the unchanged axis.
local function strip_storm(seconds, per_second)
    local vertical, line, left = true, 500, 0
    for _ = 1, seconds * per_second do
        if left == 0 then
            vertical = rnd(0, 1) == 1
            line, left = vertical and rnd(30, 1040) or rnd(30, 1400), rnd(6, 14)
        end
        left = left - 1
        tap(rnd(0, 1), vertical and line or rnd(30, 1040), vertical and rnd(30, 1400) or line, rnd(4, 18), 0.02)
        wait(1 / per_second - 0.02)
    end
end

-- 1. False positives -----------------------------------------------------------
scenario("real finger tapping the same column is not blocked (kernel omits unchanged axis)", function()
    new_guard()
    for i = 1, 6 do gestures = {}; tap(0, 900, 700 + i, FINGER); check(count("tap") == 1, "tap " .. i .. " lost"); wait(0.7) end
end)
scenario("quick page-turn taps on the very edge are not blocked", function()
    new_guard()
    for i = 1, 6 do gestures = {}; tap(0, 1055 + i, 700 + i * 3, FINGER); check(count("tap") == 1, "tap " .. i .. " lost"); wait(0.4) end
end)
scenario("quick edge swipes are not blocked", function()
    local g = new_guard()
    for i = 1, 4 do
        down(0, 900, 700 + i, FINGER); syn()
        for x = 950, 1060, 22 do wait(0.012); abs(0, 53, x); syn() end
        up(0); syn(); wait(0.3)
    end
    check(g.protect_stats.blocked_frames == 0, "blocked " .. g.protect_stats.blocked_frames)
end)
scenario("ghost lifting in the same frame does not eat the user's tap", function()
    new_guard()
    down(1, 900, 1200, FINGER); syn(); wait(0.07)
    down(0, 350, 700, WEAK); syn(); wait(0.02)
    up(0); up(1); syn()
    check(tapped(900, 1200), "user tap lost")
    check(count("two_finger_tap") == 0, "ghost merged with finger")
    check(not tapped(350, 700), "ghost tap leaked")
end, true)
scenario("ghost lifting first does not void the user's finger", function()
    new_guard()
    down(1, 900, 1200, FINGER); syn(); wait(0.04)
    down(0, 350, 700, WEAK); syn(); wait(0.02)
    up(0); syn(); wait(0.03)
    up(1); syn()
    check(tapped(900, 1200), "user tap lost")
end, true)
scenario("stuck ghost contact does not swallow user swipes", function()
    new_guard()
    down(0, 350, 700, WEAK); syn(); wait(12)
    gestures = {}
    down(1, 900, 1200, FINGER); syn()
    for x = 860, 300, -60 do wait(0.015); abs(1, 53, x); syn() end
    up(1); syn()
    check(count("swipe") == 1, "swipe lost")
end, true)

scenario("two-finger pinch still works", function()
    local g = new_guard()
    down(0, 300, 700, FINGER); down(1, 800, 700, FINGER); syn()
    for i = 1, 8 do wait(0.015); abs(0, 53, 300 + i * 22); abs(1, 53, 800 - i * 22); syn() end
    up(0); up(1); syn()
    check(count("pinch") == 1, "pinch lost"); check(g.protect_stats.blocked_frames == 0, "blocked")
end, true)
scenario("hold inside a ghost region always gets its release", function()
    new_guard()
    storm(5, 15); gestures = {}
    down(0, 360, 700, WEAK); syn(); wait(0.55)
    local g = input.timers.hold0(); check(g and g.ges == "hold", "no hold")
    wait(0.3); up(0); syn()
    check(count("hold_release") == 1, "hold_release swallowed")
end, true)
scenario("ghost in the same slot does not cancel a pending single tap", function()
    new_guard(); input.disable_double_tap = false
    tap(0, 900, 1200, FINGER); check(input.timers.double_tap0, "no timer"); wait(0.05)
    tap(0, 350, 700, WEAK, 0.02)
    local g = input.timers.double_tap0 and input.timers.double_tap0()
    check(g and g.ges == "tap" and g.pos.x == 900, "tap lost")
end, true)

-- 2. Protection must survive a heavy storm --------------------------------------
scenario("protection stays effective through a 60 s storm", function()
    local g = new_guard()
    storm(60, 15)
    gestures = {}; storm(10, 15)
    check(g.running and g.protect_enabled, "protection off: " .. tostring(g.last_error))
    check(count("tap") <= 15, "ghost taps leaked: " .. count("tap") .. "/150")
end)
scenario("protection stays effective through a 60 s strip storm", function()
    local g = new_guard()
    strip_storm(60, 15)
    gestures = {}; strip_storm(10, 15)
    check(g.protect_enabled, "protection off: " .. tostring(g.last_error))
    check(count("tap") <= 15, "ghost taps leaked: " .. count("tap") .. "/150")
end)
scenario("finger taps still work in the middle of a storm", function()
    new_guard()
    storm(10, 15)
    local ok = 0
    for i = 1, 20 do
        gestures = {}
        tap(0, 500 + i * 7, 1000 + i * 5, FINGER, 0.09)
        if tapped(500 + i * 7, 1000 + i * 5) then ok = ok + 1 end
        storm(1, 12)
    end
    check(ok == 20, "only " .. ok .. "/20 finger taps got through")
end)
scenario("breaker relaxes temporarily, then protection returns", function()
    local g = new_guard{ probation = 2 }
    for i = 1, 40 do tap(0, 350 + i % 5, 700 + i % 7, WEAK, 0.04); wait(0.9) end
    check(g.protect_stats.circuit_breakers >= 1, "breaker never tripped")
    wait(200); gestures = {}
    for i = 1, 3 do tap(0, 350 + i, 700 + i, WEAK, 0.04); wait(1.5) end
    check(count("tap") == 0, "ghosts still pass after cool-down")
    g:stop("test")
    check(g:probationRemaining() == 1, "probation never completes: " .. g:probationRemaining())
end)
scenario("protection re-arms after a contained KOReader parser fault", function()
    local g = new_guard{ stub = true }
    g:recordRuntimeFault("KOReader_HANDLE_TOUCH", "simulated")
    check(not g.protect_enabled, "must fail open first")
    wait(60); tap(0, 900, 1200, FINGER)
    check(g.protect_enabled, "still off after 60 s")
end)
scenario("SYN_DROPPED does not leave stuck contacts behind", function()
    new_guard()
    down(0, 500, 500, FINGER); syn(); wait(0.05)
    raw(0, 3, 0); abs(0, 53, 510); syn()
    check(next(input.gesture_detector.active_contacts) == nil, "stale contact kept")
    kernel[0][57] = -1
    gestures = {}; wait(0.5); tap(0, 700, 900, FINGER)
    check(tapped(700, 900), "tap after overflow lost")
end)

-- 3. Stalls: flash I/O and learned area must stay bounded --------------------------
scenario("a storm does not hammer flash storage", function()
    new_guard()
    strip_storm(5, 15)
    local before = writes.opens
    strip_storm(60, 15)
    local n = writes.opens - before
    check(n <= 60, n .. " file opens for writing in 60 s")
end)
scenario("session logs stay bounded", function()
    local g = new_guard()
    strip_storm(120, 15)
    local base = g.session.base; g:stop("test")
    local total = 0
    for _, s in ipairs({ "EVENTS", "CONTACTS", "CANDIDATES", "ACTIONS" }) do
        local f = io.open(base .. "_" .. s .. ".csv", "rb"); total = total + f:seek("end"); f:close()
    end
    check(total <= 700 * 1024, "120 s of storm wrote " .. math.floor(total / 1024) .. " KiB")
end)
scenario("learning cannot turn most of the screen into a ghost zone", function()
    local g = new_guard()
    strip_storm(300, 15)
    local hit = 0
    for x = 20, 1052, 43 do for y = 20, 1420, 56 do
        if g.profiles:match(x, y) then hit = hit + 1 end end end
    local pct = math.floor(hit * 100 / (25 * 26))
    check(pct <= 50, pct .. "% of the screen is marked as ghost")
end)

scenario("a failed write never replaces the approved profile", function()
    local g = new_guard()
    local st, path = g.storage, "/mnt/us/.dcpro_ghostguard/x.profile"
    check(st:writeAtomic(path, "GOOD"), "setup")
    local o = io.open
    io.open = function(p, m)
        if m == "wb" then
            o(p, m):close() -- the file exists, but nothing fits in it
            return { write = function() return nil, "No space left on device" end,
                flush = function() return nil end, close = function() return true end }
        end
        return o(p, m)
    end
    local ok = st:writeAtomic(path, "NEW"); io.open = o
    check(not ok, "failure reported as success"); check(st:readFile(path) == "GOOD", "profile damaged")
end)

os.execute("rm -rf " .. tmp)
print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
