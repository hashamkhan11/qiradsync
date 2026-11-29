# QiradSync v1 — Implementation Plan

Work one phase at a time, on its own branch. A phase is done only when every checkbox is ticked,
all tests pass, and its pull request is merged.

---

## Phase 0 — Repository setup

- [ ] Create the layout: `packages/qirad_core`, `apps/mobile`, `relay`, `docs`
- [ ] `qirad_core`: `dart create -t package`, add `uuid`, `crypto`, `cryptography`, `test`, `lints`
- [ ] `apps/mobile`: `flutter create`, depend on `qirad_core` via path
- [ ] `relay`: new Laravel project with Sanctum installed
- [ ] Keep the existing root `.gitignore`; extend it if new tools need it
- [ ] `README.md` with project summary and setup steps
- [ ] GitHub repository created and `main` pushed
- [ ] `docs/decisions.md` created with a short template (date, decision, reason)
- [ ] All three projects build and their empty test suites pass

**Done when:** a fresh clone can run the tests of all three projects successfully.

---

## Phase 1 — Record model and canonical encoding

- [x] `Record` model with all fields from spec §3, immutable, `fromJson` / `toJson`
- [x] `canonicalJson()` exactly as spec §4.1
- [x] `recordHash()` as spec §4.3
- [x] Tests: key ordering, nested `body` ordering, no whitespace, round-trip parse/encode, known hash vector

**Done when:** encoding the same record on any device always yields identical bytes (tested).

---

## Phase 2 — Ledger and merge

- [x] `Ledger` holding records by `id` (G-Set)
- [x] `merge(other)` = union by `id`, duplicate handling per spec §6.1 step 6
- [x] Version vector computed from the ledger (spec §7.1)
- [x] **Property tests**: random orders, groupings and duplicates give identical ledgers

**Done when:** property tests pass for at least 1,000 random cases with fixed seeds.

---

## Phase 3 — Keys, signatures and chains

- [x] Ed25519 key generation, `sign(record)`, `verify(record)`, base64url helpers
- [x] Validation pipeline spec §6.1 steps 1–6, including pending buffer and equivocation flag
- [x] Tests: tampered field rejected, wrong `prevHash` detected, gap buffered then released, equivocation flagged

**Done when:** every attack in the design report's threat table that applies to records has a passing test.

---

## Phase 4 — Business rules and calculations

- [x] Approvals and rejects (first response wins), spec §5
- [x] Reversals, spec §6.3
- [x] Budgets and over-budget detection, spec §6.4
- [x] Money calculations and remainder rule, spec §6.5
- [x] Active ratio, spec §6.6
- [x] Scenario tests for each rule, plus "same records in any order → same results"

**Done when:** all spec §8 tests for these rules pass.

---

## Phase 5 — Relay server

- [x] Migrations: `devices`, `records` (stores raw canonical string, `partnership`, `author`, `seq`, `hash`, `id`), unique index on `(partnership, author, seq)`
- [x] No UPDATE or DELETE on `records` anywhere
- [x] `POST /api/v1/devices` and `POST /api/v1/partnerships/{id}/sync` exactly per spec §7.2
- [x] Ed25519 signature check in PHP (`sodium_crypto_sign_verify_detached`), using the same canonical string
- [x] Feature tests: stores exact strings, rejects bad signature, returns only missing records, reports conflicts, blocks non-members

**Done when:** a record signed in Dart verifies in PHP (shared test vector) and all feature tests pass.

---

## Phase 6 — Mobile storage and sync

- [x] SQLite tables for records (raw canonical string + indexed fields) and pending buffer
- [x] Secure storage for the private key (a device check of the real Keystore is in Phase 7)
- [x] Sync client per spec §7.3: one sync run with compare-and-repair (up to 3 repair rounds)
- [x] Sync retry with exponential backoff when offline (network retries are counted apart from repair rounds)
- [x] Join flow with pinned keys per spec §2.1: join code (partnership id + investor key); the validator rejects any create that does not match the pins. Done before registration. (Showing and scanning the QR code is in Phase 7.)
- [x] Device registration per spec §7.2 (challenge, signed registration). The token is stored in secure storage. On a 401, re-register once and retry the sync. A second 401 stops with a clear error.
- [x] Partnership scoping: queries and version vectors always take a partnership id
- [x] Integration test: two simulated devices + local relay, offline edits on both, converge after sync

**Done when:** the two-device test converges with identical balances.

---

## Phase 7 — App screens

- [x] Onboarding: create keys, create or join partnership (share partnership id and each partner's
      key by QR code or text)
- [x] Dashboard: capital, cash balance, result, each partner's share, active ratio
- [x] Transactions list, and record detail showing author, signature status and links
- [x] Forms: invest, sale, expense (choose budget), withdraw, budget, ratio, reversal, settlement
      (cut from the phone's current vector, period result shown before proposing). The optional
      receipt photo hash is deferred until a photo-capture step exists to hash (decision
      2026-10-11) — there is no photo on the phone yet to hash for real.
- [x] Approvals inbox: pending items with approve / reject
- [x] Warnings: over-budget, equivocation, chain problems
- [x] Sync status indicator and manual "sync now"

**Done when:** a full Mudaraba month can be simulated on two phones (or emulators) end to end.

---

## Phase 8 — Evaluation and write-up

Scope freeze: Phase 7's app screens are frozen as of the Phase 7 merge (commit `f0409fc`).
Everything measured below is measured against that commit.

- [ ] Measure sync size (full vs delta) for 100 / 1,000 / 10,000 records
- [ ] Measure verification and recalculation time on a real mid-range Android phone
- [ ] At the end of Phase 8, the developer provides the refreshed design report with the results; it
      is added as `docs/design-report.md`.
- [ ] Clean README with screenshots, setup steps and a short demo video link

**Done when:** the report's evaluation section contains real numbers with device model and run count.

---

## Phase 9 — Visual redesign

Lifts the Phase 7 scope freeze for appearance only (decision 2026-11-01): a new color, type and
spacing system, applied to the same five screens and the same confirm/form screens, with no change
to what any screen shows, what it allows, or when. Phase 8's measured numbers are unaffected —
they measure sync size, verification time and recalculation time, none of which this phase touches.

- [x] Theme tokens (`apps/mobile/lib/theme/`): colors for both light and dark, type scale, bundled
      Fraunces / IBM Plex Sans / IBM Plex Mono fonts as local assets (spec 7.2: no runtime fetch)
- [x] Dashboard restyled on the new theme
- [x] Inbox restyled on the new theme
- [x] New-record menu restyled on the new theme
- [x] Transactions restyled on the new theme
- [x] Onboarding restyled on the new theme
- [x] Confirm and form screens restyled on the new theme

**Done when:** every screen in Phase 7's list uses the new theme, `flutter analyze` and
`flutter test` are clean, and no screen's logic, copy or allowed actions changed.

## Before the first release

- [ ] Database schema migration path: versioned upgrades for the phone's SQLite file (the schema is version 1, with no upgrade step yet)
- [ ] On a real phone, check Save on every `CreateScaffold` form (invest, sale, budget, expense,
      withdrawal, ratio): it stays disabled for an empty or invalid amount or share, and enables only
      once the value is one the validator would actually accept (decisions.md 2026-11-02)

## Future work

- [ ] Receipt photo capture and hashes (the body schema already accepts `receiptHash`; there is no
      photo-capture step yet to produce a real one to hash — decisions.md 2026-10-11)
- [ ] Transactions list filters (Phase 7 shipped the list without filters, by scope decision)
- [ ] Database schema migration path (tracked above under "Before the first release")
- [ ] Multiple devices per partner, with its own key-export design (decisions.md)
- [ ] Key revocation for a lost or compromised partner key
- [ ] Provisional profit distributions are not clawed back by a later loss (decisions.md)
- [ ] A settlement forced by the investor, instead of manager-only proposals (spec 6.7; decisions.md)
- [ ] End-to-end encryption of records (decisions.md)
- [ ] Three or more partners (v1 is fixed at exactly two: one investor, one manager)
- [ ] Closing a `budget_proposal` early by reversal — blocked for now because it raises a
      cross-author ordering question (which of the grantee's already-written expenses still count)
      (decisions.md)
- [ ] Incremental recalculation for `approvalsInbox`/`decideApprovals`/`computeEffective`. Phase 8's
      RQ3 workload runs show inbox checks growing faster than the ledger itself (each check rescans
      every usable record from scratch, by hard rule 5's design, with no incremental state kept
      between calls) — see docs/evaluation/README.md's "Where the time goes" section for the measured
      numbers. This is real per-write cost the app itself would also pay as a ledger grows large, not
      a one-off; it is listed here rather than fixed now because Phase 8 is scope-frozen and the app
      is not unusable at today's realistic ledger sizes.
