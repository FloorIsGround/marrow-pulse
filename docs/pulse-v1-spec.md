# Pulse `v1` Frozen Wire & Conservation Specification

**Status:** Frozen (`v1`, strictly additive going forward)  
**Services:** `pulse.sim.v1` (simulation host) and `pulse.activity.v1` (world-tick catch-up registry)  
**Target Platform:** Marrow `^0.3.25` (verified on `0.3.26`–`0.3.30`, `tick_hold`-ready for `0.3.31` / `#4159`) / Minecraft `26.4.1`  
**Side & Pack Invariance:** Server-only (`side: .Server`, standalone exports ship with `deps: []`, modular workspace packages depend only on `pulse-core`, `required_pack_hash == 0x0000000000000000`). Clients never install Pulse.

---

## 1. Stability & Versioning Guarantee

This document freezes the binary wire ABI and safety semantics for `pulse.sim.v1` (`ops 1–16`) and `pulse.activity.v1` (`ops 1–3`):

1. **No breaking changes in `v1`:** Existing opcodes, header layouts, field byte offsets, status codes, flag bits, and canonical unit/resource encodings will **never** be renumbered, resized, or reinterpreted under `PROTO_VERSION = 1`.
2. **Strictly additive evolution:** All future solver, memory, or scheduling improvements stay internal behind the existing opcodes. Any future protocol capability is strictly additive via new `feature_flags` bits in `OP_PING_STATUS` (`op 1`) and/or new opcode numbers (`>= 17` on `pulse.sim.v1`, `>= 4` on `pulse.activity.v1`).
3. **Reserved bytes:** All reserved/padding bytes in requests MUST be `0` and MUST be rejected with `STATUS_BAD_LENGTH (2)` by providers if non-zero.
4. **Endianness & payload cap:** Every multi-byte integer is little-endian. Every request and response is capped at Marrow's `256 KiB` (`262,144` bytes) `SERVICE_MAX_IO_BYTES`.

---

## 2. Canonical Marrow Units & Resource Hashes

All typed multi-domain factory operations (`ops 13–16`) align 1:1 with Marrow `PortBus` (`services_v2.blood`) domains, units, and resource hashes:

| Domain | ID (`u8`) | Canonical Unit | Canonical `resource_key` (`u64`) | `meta_id` (`u32`) |
| --- | --- | --- | --- | --- |
| `ITEM` | `0` | `1` item | `prim.id_hash_full(item_id)` (`0` = empty/wildcard) | Marrow item meta / aux hash |
| `FLUID` | `1` | **`81,000` droplets / bucket** (`81` / mB) | `prim.id_hash_full(fluid_id)` (`0` = empty/wildcard) | Fluid meta hash (`0` if none) |
| `ENERGY` | `2` | `1` FE / RF | **`0x376D_2AEA_B919_2D8D`** (`marrow.PORT_ENERGY_RESOURCE_HASH`) | `0` |
| `CHEMICAL` | `3` | `1` mB (or `81` droplets/mB per mod convention) | `prim.id_hash_full(chem_id)` | Chemical meta hash (`0` if none) |
| `HEAT` | `4` | `1` canonical heat unit | **`0x1A88_A0D3_40A9_6253`** (`marrow.PORT_HEAT_RESOURCE_HASH`) | `0` |
| `INTERNAL` | `255` | Mod-private integer (e.g., burn ticks) | Mod-private non-zero `u64` | Mod-private `u32` |

**Compatibility normalization rule:** For fungible `ENERGY` (`2`) and `HEAT` (`4`), providers MUST normalize any incoming `resource_key` (including legacy `0`, `1`, `2`, or the canonical Marrow hash) to `PORT_ENERGY_RESOURCE_HASH` (`0x376D_2AEA_B919_2D8D`) / `PORT_HEAT_RESOURCE_HASH` (`0x1A88_A0D3_40A9_6253`) and `meta_id = 0` on upsert, edge matching, and response emission.

**Arithmetic & extreme deltas:**
- All resource quantities and capacities are bounded by `MAX_FACTORY_RESOURCE = 0x0FFF_FFFF_FFFF_FFFF` (`~1.15e18`, `8×` below `i64::MAX`), preventing signed `PortDelta` overflow.
- All tick deltas, transfer accumulations, and horizon jumps MUST use checked/saturating arithmetic (zero wrap/trap even on extreme deltas such as `u64::MAX / 2` or multi-decade offline spans).
- Partial-capacity outputs MUST clamp transferred amounts to remaining destination capacity and preserve exact remainders in source slots (never voiding or inventing units).

---

## 3. Wire Protocol: `pulse.sim.v1`

Every request and response begins with a 4-byte header:
- `[0..2]` `version: u16` (`= 1`)
- `[2..4]` `flags_or_status: u16`

**Status codes:** `0 = OK`, `1 = BAD_VERSION`, `2 = BAD_LENGTH`, `3 = UNKNOWN_OP`, `4 = OVER_LIMIT`, `5 = NEEDS_RESYNC`, `6 = TOPOLOGY_MISMATCH`, `7 = NOT_FOUND`.

### 3.1 `OP_PING_STATUS (1)`
- **Request (4 B):** `[0..2] ver=1`, `[2..4] 0`
- **Response (24 B):**
  - `[0..2] ver=1`, `[2..4] status`, `[4] pressure_level: u8`, `[5] global_stride: u8`, `[6] unloaded_stride: u8`, `[7] tick_flags: u8`, `[8..10] budget_scale_q8: u16`
  - `[10..12] feature_flags`:
    - bit 0 (`0x0001`): `FEAT_ONESHOT_EXACT`
    - bit 1 (`0x0002`): `FEAT_ZERO_UNLOADED_CATCHUP`
    - bit 2 (`0x0004`): `FEAT_CALLER_RESYNC_DETECT`
    - bit 3 (`0x0008`): `FEAT_INSTANCE_EPOCH_IN_PING`
    - bit 4 (`0x0010`): `FEAT_PERSISTED_WORLD_CLOCK`
    - bit 5 (`0x0020`): `FEAT_DECLARATIVE_ISLANDS`
    - bit 6 (`0x0040`): `FEAT_SHARED_PORT_ISLANDS`
    - bit 7 (`0x0080`): `FEAT_TYPED_FACTORY_ISLANDS`
    - bit 8 (`0x0100`): `FEAT_LIVE_BOUNDARY_TAP`
  - `[12..16] instance_epoch: u32` (non-zero; changes on every provider restart or hot-reload)
  - `[16..24] sim_tick: u64` (session-local running tick counter)

### 3.2 `OP_WORLD_CLOCK (6)`
- **Request (4 B):** `[0..2] ver=1`, `[2..4] 0`
- **Response (32 B):**
  - `[0..2] ver=1`, `[2..4] status`
  - `[4] tick_flags`: bit 0 = `GOV_FLAG_FROZEN` (set during `/tick freeze` **and** `WorldWrite.tick_hold`), bit 1 = `GOV_FLAG_SPRINTING`
  - `[5] clock_flags`: bit 0 = `CLOCK_FLAG_PERSISTED_LOADED`, bit 1 = `CLOCK_FLAG_RUNS_NORMALLY`
  - `[6..8] reserved (0)`
  - `[8..16] world_epoch: u64` (random non-zero 64-bit world identity persisted in `Save`; changes only on a new/reset world)
  - `[16..24] world_sim_tick: u64` (monotonically advances by `+1` ONLY on running server ticks where `WorldRead.server_tick_state().runs_normally == true`; `+0` while offline, under `/tick freeze`, under `WorldWrite.tick_hold`, or when `server_tick_state()` is `.None`)
  - `[24..32] settlement_seq: u64` (monotonically increments on every settlement)

### 3.3 Typed Multi-Domain Factory Graphs (`ops 13–16`)

#### `OP_FACTORY_SUBGRAPH_UPSERT (13)`
- **Request (`>= 28` B):**
  - Header (28 B): `[0..2] ver=1`, `[2..4] flags (bit 0 = OFFSCREEN_ELIGIBLE)`, `[4..12] subgraph_id`, `[12..20] topology_rev`, `[20..22] node_count`, `[22..24] edge_count`, `[24..26] port_count`, `[26..28] reserved (0)`.
  - Nodes (`node_count` × variable):
    - 20 B node header: `[0..8] id: u64`, `[8..12] rr_offset: u32`, `[12] flags: u8`, `[13] 0`, `[14..16] slot_count: u16`, `[16..18] rule_count: u16`, `[18..20] 0`.
    - `slot_count` × 48 B slot: `[0..2] slot_id: u16`, `[2] role: u8`, `[3] domain: u8`, `[4..8] meta_id: u32`, `[8..16] resource_key: u64`, `[16..24] amount: u64`, `[24..32] capacity: u64`, `[32..40] locked_key: u64`, `[40..44] locked_meta: u32`, `[44..48] 0`.
    - `rule_count` × (16 B rule header + `24` B per term in order `inputs`, `outputs`, `tick_inputs`, `tick_outputs`):
      - 16 B rule header: `[0..4] cycle_ticks: u32`, `[4..8] progress_ticks: u32`, `[8] flags: u8`, `[9] in_count: u8`, `[10] out_count: u8`, `[11] tick_in_count: u8`, `[12] tick_out_count: u8`, `[13..16] 0 (3 B)`.
      - 24 B term: `[0..2] slot_idx: u16`, `[2..4] 0`, `[4..8] meta_id: u32`, `[8..16] resource_key: u64`, `[16..24] amount: u64`.
  - Edges (`edge_count` × `56 + 8*filter_count` B): `[0..8] from_id: u64`, `[8..16] to_id: u64`, `[16..24] max_rate: u64`, `[24..32] src_slot_mask: u64`, `[32..40] dst_slot_mask: u64`, `[40..44] interval_ticks: u32`, `[44..48] phase_ticks: u32`, `[48..52] priority: i32`, `[52] domain: u8`, `[53] filter_mode: u8`, `[54] flags: u8`, `[55] filter_count: u8`, `[56..] filter_keys[filter_count]: u64`.
  - Ports (`port_count` × `60 + 8*filter_count` B): `[0..8] node_id: u64`, `[8..12] dim: i32`, `[12..16] x: i32`, `[16..20] y: i32`, `[20..24] z: i32`, `[24..32] max_rate: u64`, `[32..40] slot_mask: u64`, `[40..44] interval_ticks: u32`, `[44..48] phase_ticks: u32`, `[48..52] priority: i32`, `[52] face: u8` (`0..5` physical or `255 = PORT_FACE_CHANNEL`), `[53] dir_mask: u8` (`bit 0 = SEND, bit 1 = RECEIVE`), `[54] domain: u8`, `[55] filter_mode: u8`, `[56] filter_count: u8`, `[57..60] 0 (3 B)`, `[60..] filter_keys[filter_count]: u64`.
  - **Staggered-join guarantee:** Upserting a subgraph pre-settles any existing peer components it stitches to up to the current `world_sim_tick` *before* linking, guaranteeing zero retroactive cross-mod credit.
- **Response (20 B):** `[0..2] ver=1`, `[2..4] status`, `[4..12] world_sim_tick`, `[12..16] applied_count`, `[16..18] stitched_links`, `[18..20] 0`.

#### `OP_FACTORY_SUBGRAPH_SETTLE (14)`
- **Request (32 B):** `[0..2] ver=1`, `[2..4] flags (bit 0 = RESPECT_FREEZE, bit 1 = DETACH, bit 2 = CLAIM_ONLY)`, `[4..12] subgraph_id`, `[12..20] max_offscreen_ticks (0 = uncapped)`, `[20..24] max_events`, `[24..32] expected_topology_rev (0 = wildcard)`.
- **Response (`>= 48` B):**
  - Header (48 B): `[0..2] ver=1`, `[2..4] status`, `[4..6] node_count: u16`, `[6..8] delta_count: u16`, `[8..10] edge_phase_count: u16`, `[10] settle_flags: u8 (bit 0 = COMPLETED, bit 1 = STALLED, bit 2 = CROSS_MOD_ACTIVE)`, `[11] tick_flags: u8`, `[12..20] settled_world_tick: u64`, `[20..28] simulated_ticks: u64`, `[28..36] settlement_seq: u64`, `[36..40] events_executed: u32`, `[40..42] peer_links: u16`, `[42..48] 0 (6 B)`.
  - Followed by `delta_count × 24 B` sorted `PortDelta`s (`[0] domain: u8`, `[1..4] 0`, `[4..8] meta_id: u32`, `[8..16] resource_key: u64`, `[16..24] net_delta: i64`), `edge_phase_count × 4 B` edge phases (`u32`), and `node_count` settled node snapshots (`[0..8] node_id: u64`, `[8..12] rr_offset: u32`, `[12..14] slot_count: u16`, `[14..16] rule_count: u16`, followed by `slot_count × 24 B` slots (`[0..2] slot_id`, `[2] domain`, `[3] 0`, `[4..8] meta_id`, `[8..16] resource_key`, `[16..24] amount`) and `rule_count × 4 B` `progress_ticks: u32`).
- **Bit-for-bit & zero-sum guarantee:** Every settled component produces bit-for-bit identical slot/rule/phase state to running tick-by-tick simulation, and the sum of `net_delta` across all participating subgraphs in a stitched component equals `0` for every `(domain, resource_key, meta_id)`.

#### `OP_FACTORY_SUBGRAPH_REMOVE (15)`
- **Request (16 B):** `[0..2] ver=1`, `[2..4] flags (bit 0 = SETTLE_PEERS)`, `[4..12] subgraph_id`, `[12..16] 0`.
- **Response (8 B):** `[0..2] ver=1`, `[2..4] status`, `[4..8] 0`. Always idempotent (`OK` even if already absent).

#### `OP_FACTORY_LIVE_TAP (16)`
- **Request (56 B):** `[0..2] ver=1`, `[2..4] flags`, `[4] tap_mode (0 = EXTRACT, 1 = INSERT)`, `[5] face (0..5 physical or 255 = CHANNEL)`, `[6] domain`, `[7] 0`, `[8..12] dim`, `[12..16] x`, `[16..20] y`, `[20..24] z`, `[24..32] resource_key`, `[32..36] meta_id`, `[36..40] max_events`, `[40..48] want_amount`, `[48..56] max_offscreen_ticks`.
- **Response (48 B):** `[0..2] ver=1`, `[2..4] status`, `[4] resp_flags (bit 0 = PEER_FOUND)`, `[5] tick_flags`, `[6] moved_domain`, `[7] 0`, `[8..16] settled_world_tick`, `[16..24] moved_resource_key`, `[24..28] moved_meta_id`, `[28..32] events_executed`, `[32..40] moved_amount`, `[40..48] peer_remaining`.

### 3.4 Legacy Ops (`ops 2–5`, `7–12`)
Frozen unchanged for existing consumers (`OP_BATCH_UPSERT (2)`, `OP_BATCH_CHUNK_VIS (3)`, `OP_DRAIN_DUE (4)`, `OP_RESET_CALLER (5)`, `OP_ISLAND_* (7–9)`, `OP_PORT_SUBGRAPH_* (10–12)`).

---

## 4. Wire Protocol: `pulse.activity.v1`

Every request/response begins with `[0..2] version=1`, `[2..4] flags_or_status`.
- **`OP_PING (1)`:** req 4 B -> resp 16 B (`[4..8] cfg_flags`, `[8..12] speed_bps`, `[12..16] total_registered`).
- **`OP_REGISTER_CROP (2)`:** req 24 B (`[2..4] flags [bit 0 = needs_farmland]`, `[4..12] block_hash`, `[12..14] max_age`, `[14] min_light`, `[15] 0`, `[16..20] p_num`, `[20..24] p_den`) -> resp 4 B.
- **`OP_REGISTER_RT_BLOCK (3)`:** req 16 B (`[2..4] max_ticks_per_reload`, `[4..12] block_hash`, `[12..16] 0`) -> resp 4 B.

---

## 5. Conservation, Failure, and Save-Skew Semantics

Consumers integrating `pulse.sim.v1` MUST follow these five safety rules (all enforced by the Pulse conservation test suite):

### 5.1 Owning Mod Is Always Source of Truth (Provider Removal / Quarantine Safety)
- Pulse NEVER owns authoritative world inventories, energy cells, fluid tanks, or chemical stores.
- Parking a chunk into Pulse sends a **declarative projection**; the owning mod's block-entity/chunk save MUST keep its full pre-unload balances intact.
- If `pulse` is uninstalled between restarts, disabled, or quarantined mid-session (`service_exists == false` or `service_call < 0`), the consumer MUST fail closed without trapping on `on_chunk_load`, discard any local `parked` flag, and resume ticking normally from its own authoritative save. Zero items/energy/fluids can ever be lost.

### 5.2 Non-Atomic Save Skew Protocol (No Cross-File 2PC, `MarrowMC/marrow#4003`)
Because Marrow persists each mod's `marrow.Save` blob independently (and `/save-off` or crashes can interrupt writes between blobs), consumers MUST pair every settled balance update with `(world_epoch, last_settled_tick)` stored **inside the consumer's own save blob**:

1. **Two-step reload settlement (recommended for high-value storage/machines):**
   - Step A: Call `OP_FACTORY_SUBGRAPH_SETTLE` **without** `DETACH` (or with `CLAIM_ONLY` on block-break).
   - Step B: Verify `settled_world_tick > local_last_settled_tick` (and `world_epoch == local_world_epoch`) via `compute_skew_safe_delta`. Apply the delta atomically in memory alongside updating `(local_world_epoch, local_last_settled_tick = settled_world_tick)`.
   - Step C: Call `OP_FACTORY_SUBGRAPH_REMOVE` (`op 15`) (or let `DETACH` run if the consumer tracks `last_settled_tick` durably).
2. **Crash before `REMOVE` (replay idempotence):** Calling `OP_FACTORY_SUBGRAPH_SETTLE` again at the same `world_sim_tick` returns `new_ticks_advanced = 0` and `port_deltas = []` (Pulse already committed the settled state and cleared `pending_deltas`). If the consumer crashed *before* persisting its own save, re-settling yields the exact final slot snapshot (not a doubled delta); if the consumer crashed *after* persisting its own save, `settled_world_tick <= local_last_settled_tick` skips re-application -> **zero duplication**.
3. **Skew A (Consumer save NEWER than Pulse save):** Consumer persisted balance + `last_settled_tick = T_new`; server crashed before Pulse flushed `T_new` (or during `/save-off`), so on reboot Pulse's clock loads at `T_old < T_new`. Because `clk.world_sim_tick <= local_last_settled_tick`, `compute_skew_safe_delta` returns **`0`** -> **zero double-credit**.
4. **Skew B (Pulse save NEWER than Consumer save):** Pulse persisted `T_new` (and removed/detached the parked subgraph), and the server crashed before the consumer saved its applied balance. On reboot, the consumer reloads its authoritative pre-unload balance at `T_old` and `OP_FACTORY_SUBGRAPH_SETTLE` returns `NOT_FOUND` (ephemeral subgraph cleared on restart) -> **zero dupe, zero lost pre-unload inventory**.
5. **Minimal-capability clock persistence:** To stay strictly read-only with `caps: [.WorldRead, .Save]` (zero `.WorldWrite`), `pulse` flushes `WorldSimClock` every 20 running ticks (1 s), immediately on dirty `ops 6–8, 10–16`, and on `.Shutdown`, retrying cleanly via `save_retry` after `/save-off` -> `/save-on`.

### 5.3 Zero-Duplication Block-Break Guard
Before breaking or dropping any block belonging to a parked subgraph with `SEND` ports (e.g. a neighbor peer was settled earlier and debited fuel/energy from this unloaded block), the consumer MUST call `OP_FACTORY_SUBGRAPH_SETTLE` with `CLAIM_ONLY | DETACH` (`0` new ticks) and apply the committed debit before vanilla drops the block's inventory.

### 5.4 `/tick freeze` and `WorldWrite.tick_hold` (`MarrowMC/marrow#4159`)
Both `pulse` and `pulse-activity` gate clock advancement strictly on `WorldRead.server_tick_state().runs_normally == true` and mark `GOV_FLAG_FROZEN` whenever `(ts.frozen || !ts.runs_normally) && !ts.stepping`. Therefore:
- `/tick freeze` advances `world_sim_tick` by **`0`**
- `WorldWrite.tick_hold` advances `world_sim_tick` by **`0`**
- `server_tick_state() == .None` fails closed (`+0` ticks)
- `/tick step N` advances by exact `N` ticks; `/tick sprint N` advances `1:1` with executed game ticks.

### 5.5 Hot-Reload, Slot Quarantine & Zero Absent-Provider IPC
- Consumers MUST probe `Core.service_exists(service_hash)` once (on first tick or `on_world_load`) and cache `available = false` when absent -> **zero per-tick IPC when Pulse is absent**.
- Consumers MUST call `reset_probe()` on `on_world_load` and on unexpected negative `service_call` returns (indicating provider quarantine or hot-reload).
- Providers MUST generate a fresh non-zero `instance_epoch` on every `on_init`, wipe ephemeral partitions on `on_world_load`, and never leave a `StateLease` claimed on trap.

---

## 6. Mandatory Verification Bar (`tools/verify-v1-conservation.sh`)

Every release of Pulse conforming to this frozen spec (`v0.3.3+` and local conservation gates) is verified against all 12 invariants in `tools/verify-v1-conservation.sh`:

1. Crash-before-`REMOVE` replay idempotence (both before and after consumer save)
2. Mid-break `CLAIM_ONLY | DETACH` zero-duplication guard
3. World epoch reset / mismatch zero retroactive credit
4. `/tick freeze` **and** `WorldWrite.tick_hold` (`runs_normally = false`) zero advancement
5. Zero-sum cross-mod `PortDelta` conservation across all 5 resource domains
6. Canonical Marrow units (`81,000`/bucket, `81`/mB, `PORT_ENERGY_RESOURCE_HASH`, `PORT_HEAT_RESOURCE_HASH`) + legacy key normalization
7. Extreme offline deltas (`100` years / `u64::MAX / 2`) with zero overflow and exact partial-capacity remainder preservation
8. Provider removal / absence / mid-session quarantine safety (zero lost inventories, zero `on_chunk_load` traps)
9. Non-atomic save skew in **both** directions (mod-save-newer and Pulse-save-newer, plus `/save-off` write failures)
10. Hot-reload / slot-quarantine recovery & zero per-tick IPC when absent
11. `required_pack_hash == 0x0000000000000000` invariance solo and paired with `.Both` mods
12. `marrow check --sandbox --strict-wiring`, release `.clot` fuse, and `100×50` fault-injected `marrow fuzz` (`0` traps, `0` violations)
