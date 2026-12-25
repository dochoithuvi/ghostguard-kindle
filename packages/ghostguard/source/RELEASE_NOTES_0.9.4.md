# GhostGuard 0.9.4 RC1 - severe ghosting

Source-only release candidate. Simulated, **not yet tested on a Kindle**; no package, manifest or signature was published.

## Fewer blocked real touches
- The kernel only sends `ABS_MT_*` values that changed since the slot's previous contact. A finger tapping the same column twice therefore has a "missing axis"; that alone no longer blocks it. It still counts together with a weak contact, a storm or repetition.
- Finger-sized edge taps, swipes, and contacts of 400 ms or longer (possible holds) are not blocked, except five or more finger-sized taps at one spot within 1.2 s.
- Ghosts are removed per contact with `GestureDetector:dropContact()` instead of discarding the whole frame, so they no longer cancel or pair with the reader's finger.
- Automatic learning stops at 40% of the screen; above that a learned region no longer condemns a single contact.

## Fewer freezes, protection stays on
- Storm mode: 10 contact starts per second, or 20 weak contacts in 10 s. Weak, brief, motionless contacts are then blocked anywhere on the panel.
- Storm blocks do not trip the circuit breaker. A calm-time trip relaxes blocking for 15-120 s instead of disabling it for the session, so probation can now complete on badly affected devices.
- Blocking re-arms 10 s after a contained KOReader parser fault (five times per session).
- Contacts motionless for 8 s are retired when another one lands. `SYN_DROPPED` clears stale contacts.
- Checkpoints, reports, logs and flushes are rate- and size-limited. Raw event logs are off in Protect.
- A failed write (full disk) no longer replaces a good profile.

## Known trade-off
Ghosts that report a finger-sized contact are only partly filtered; they cannot be told apart from a quick tap reliably.

## Tests
`KOREADER_DIR=/path/to/koreader luajit scripts/test_ghostguard_heavy.lua` (from the repository root) runs all scenarios against KOReader's real GestureDetector; without `KOREADER_DIR` the scenarios that need it are skipped.
