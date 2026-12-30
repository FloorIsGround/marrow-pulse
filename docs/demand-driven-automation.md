# Demand-Driven Automation Simulation (Simulated Tick Lib v2)

Target: **Minecraft `26.4.1`** · **Marrow SDK `^0.3.25`** · **Blood `0.0.26`**  
Packages: `marrow-sim-sched 0.3.0` (`Library`), `marrow-sim-host 0.2.0` (`Mod`, `.Server` + standalone single-package export), `marrow-sim-kit 0.1.0` (`Kit`), `marrow-tps-governor 0.2.0` (`Mod`)

---

## 1. Objective & Design Refinements

Decouple industrial/automation progress from chunk residency and 20 Hz polling without a second TPS loop, without breaking multiplayer client packs (`MMET.required_pack_hash`), and without losing conservation or determinism across save/restart, `/tick freeze`, `/tick step`, or host add/remove.

Five concrete refinements anchor this v2 design directly on Marrow `0.3.25`'s runtime semantics:

1. **Sync-safe catch-up boundary (no deferred `BlockBreak`/`PortIo`):** Levels 1-2 and analytically reducible islands settle synchronously in O(1) inside `BlockInteract` / `PortIo` / `BlockBreak` / `ChunkLoad`. Large discrete-event islands bound work via `max_events` + `max_offscreen_ticks`, returning an explicit partial-progress `settled_world_tick` and `completed = false` without ever exposing half-tick state.
2. **Leaf-only declarative contracts (no re-entrant callbacks):** Marrow `0.3.25` `Core.service_call` forbids re-entrancy (`SERVICE_ERR_REENTRANT = -2`) and caps call depth at `4`. Rather than calling back into consumer mods per tick, `marrow-sim-host` stays strictly leaf-only:
   - Level 2 closed machines run their own pure-Blood O(1) solver locally against `OP_WORLD_CLOCK`.
   - Levels 3-4 cross-mod islands submit compact declarative `IslandNode` / `IslandEdge` descriptors; the host solves the whole graph in-process in one tight Blood loop and returns one batched settlement delta.
3. **Single-owner persistence (`settlement_seq`):** Owning mods remain the sole persistent owners of items, fluids, and energy. `marrow-sim-host` persists only the durable world simulation clock (`world_epoch`, `world_sim_tick`, `settlement_seq`) via `Save.save_blob`. Every settlement carries a monotonic `settlement_seq`, making commits idempotent and making adding/removing `marrow-sim-host` on an existing save completely safe (zero dupes, zero item loss).
4. **`PortBus`-aligned port identity:** Offscreen island ports align directly with Marrow `0.3.25`'s `PortEndpointKey (dim, x, y, z, face, domain)` and `PortView.generation` revision counter. Any unsupported or unloaded external neighbor is modeled as an explicit `ExternalBoundary` node (`supply = 0`, `space = 0`) that applies clean backpressure without blocking unrelated branches.
5. **Exact event-horizon jumping (zero lossy approximations):** Instead of continuous-flow approximations on discrete items, `AutomationIsland` computes exact integer per-tick flows under deterministic `(from_id, to_id)` arbitration and jumps across strictly interior constant-rate ticks (`dt = min(t_empty, t_full, t_recipe_complete)`), executing an exact 1-tick transition on every boundary tick. Result: **bit-for-bit identical** final state to tick-by-tick simulation, with O(constraint changes) complexity across hours of dormant time.

---

## 2. Graduated Adoption Levels

| Level | Pattern | Host Ops Used | Typical Mods |
|---:|---|---|---|
| **0** | Conventional native ticking | None | Combat, projectiles, world-mutating actors |
| **1** | One-shot sleep/wake deadlines (`WakeScheduler`) | `op1`..`op5` (v1) | Animal Feeding Trough, Ranged Pumps, Crops Love Rain |
| **2** | Closed-machine O(1) unloaded settle + persisted world clock | `op1`..`op6` | Charging Gadgets, standalone furnaces, coal/lava generators |
| **3** | Multi-node declarative islands with finite buffers & backpressure | `op6`..`op9` | Multi-stage factories (Generator -> Battery -> Crusher -> Furnace -> Chest) |
| **4** | Cross-chunk / cross-mod islands with `PortBus` boundary sync | `op6`..`op9` + `PortBus` | Power grids, logistics networks, mixed-mod factories |

All v1 ops (`op1`..`op5`) remain 100% backwards-compatible. Consumer mods need zero compile-time dependency on `marrow-sim-sched` and do not need `has_services: true`.

---

## 3. Binary Service ABI (`blood_marrow.sim_sched_host.v1`, v1 + additive v2)

All integers are little-endian. Every frame starts with `[0..2] version: u16 (= 1)`, `[2..4] status_or_meta: u16`.

### Status Codes
- `0` `STATUS_OK`
- `1` `STATUS_BAD_VERSION`
- `2` `STATUS_BAD_LENGTH`
- `3` `STATUS_UNKNOWN_OP`
- `4` `STATUS_OVER_LIMIT`
- `5` `STATUS_NEEDS_RESYNC` (unbound `caller_slot` on `op4`)
- `6` `STATUS_TOPOLOGY_MISMATCH` (`expected_topology_rev` mismatch on `op8`)
- `7` `STATUS_NOT_FOUND` (unknown `island_id` on `op8`)

### Feature Flags (`op1` bytes `[10..12]`)
- `0x0001` `FEAT_ONESHOT_EXACT`
- `0x0002` `FEAT_ZERO_UNLOADED_CATCHUP`
- `0x0004` `FEAT_CALLER_RESYNC_DETECT`
- `0x0008` `FEAT_INSTANCE_EPOCH_IN_PING`
- `0x0010` `FEAT_PERSISTED_WORLD_CLOCK` (`op6` available)
- `0x0020` `FEAT_DECLARATIVE_ISLANDS` (`op7`..`op9` available)

### Additive v2 Opcodes (`op1`..`op5` unchanged from v1)

#### `OP_WORLD_CLOCK = 6`
- **Req (4 B):** `[ver=1, 0]`
- **Resp (32 B):**
  - `[0..2] ver: u16 (= 1)`, `[2..4] status: u16 (= 0)`
  - `[4] tick_flags: u8` (`bit0 = GOV_FLAG_FROZEN`, `bit1 = GOV_FLAG_SPRINTING`)
  - `[5] clock_flags: u8` (`bit0 = persisted_loaded`, `bit1 = runs_normally`)
  - `[6..8] reserved: u16 (= 0)`
  - `[8..16] world_epoch: u64` (durable per-world identity persisted via `.Save`)
  - `[16..24] world_sim_tick: u64` (monotonic running ticks: `+0` offline, `+0` frozen, `+1` on `runs_normally` / `/tick step`)
  - `[24..32] settlement_seq: u64` (monotonic commit sequence)

#### `OP_ISLAND_UPSERT = 7`
- **Req:** 24 B header + `node_count * 96` B `IslandNode` records + `edge_count * 48` B `IslandEdge` records (validated atomically before mutation):
  - Header: `[0..2] ver=1`, `[2..4] flags (bit0 = offscreen_eligible)`, `[4..12] island_id: u64`, `[12..20] topology_rev: u64`, `[20..22] node_count: u16`, `[22..24] edge_count: u16`.
  - `IslandNode` (96 B): `[0..8] id: u64`, `[8] kind: u8 (0=Buffer, 1=Producer, 2=Consumer, 3=Processor, 4=ExternalBoundary)`, `[9] flags: u8 (bit0=enabled, bit1=renewable_source)`, `[10..16] pad`, `[16..24] domain: u64`, `[24..32] stored: u64`, `[32..40] capacity: u64`, `[40..48] secondary_stored: u64`, `[48..56] secondary_capacity: u64`, `[56..64] energy_stored: u64`, `[64..72] energy_capacity: u64`, `[72..80] rate_per_tick: u64`, `[80..84] cycle_ticks: u32`, `[84..88] progress_ticks: u32`, `[88..90] in_per_cycle: u16`, `[90..92] out_per_cycle: u16`, `[92..96] energy_per_tick: u32`.
  - `IslandEdge` (48 B): `[0..8] from_id: u64`, `[8..16] to_id: u64`, `[16..24] domain: u64`, `[24..32] max_rate_per_tick: u64`, `[32..40] from_port_gen: u64`, `[40..48] to_port_gen: u64`.
- **Resp (16 B):** `[0..2] ver=1`, `[2..4] status`, `[4..12] last_settled_world_tick: u64`, `[12..16] applied_total: u32`.

#### `OP_ISLAND_SETTLE = 8`
- **Req (32 B):** `[0..2] ver=1`, `[2..4] flags (bit0 = respect_freeze)`, `[4..12] island_id: u64`, `[12..20] max_offscreen_ticks: u64 (0 = uncapped)`, `[20..24] max_events: u32 (0 = uncapped)`, `[24..32] expected_topology_rev: u64 (0 = ignore)`.
- **Resp:** 40 B header + `node_count * 40` B settled node states:
  - Header: `[0..2] ver=1`, `[2..4] status`, `[4..6] node_count: u16`, `[6] settle_flags (bit0 = completed, bit1 = stalled)`, `[7] tick_flags`, `[8..16] settled_world_tick: u64`, `[16..24] simulated_ticks: u64`, `[24..32] settlement_seq: u64`, `[32..36] events_executed: u32`, `[36..40] reserved: u32`.
  - Settled node (40 B): `[0..8] id: u64`, `[8..16] stored: u64`, `[16..24] secondary_stored: u64`, `[24..32] energy_stored: u64`, `[32..40] progress_ticks: u64`.

#### `OP_ISLAND_REMOVE = 9`
- **Req (12 B):** `[0..2] ver=1`, `[2..4] 0`, `[4..12] island_id: u64`.
- **Resp (4 B):** `[0..2] ver=1`, `[2..4] status`.

---

## 4. Clock, Lifecycle & No-Retroactive-Effects Guarantees

- **Durable clock:** `WorldSimClock` persists `(world_epoch, world_sim_tick, settlement_seq)` via `Save.save_blob` (updated on running tick advances, `OP_ISLAND_SETTLE`, and `HOOK_SHUTDOWN`; Marrow coalesces disk flushes ~2s and flushes atomically on world save/disconnect/shutdown without requiring `.WorldWrite`) and restores on `HOOK_WORLD_LOAD`. Offline real-world wall time advances `world_sim_tick` by `0`.
- **Freeze & step:** `world_sim_tick` increments by `+1` exclusively when `ServerTickState.runs_normally == true` (`+0` while frozen, `+1` per `/tick step`). When `OP_ISLAND_SETTLE` sets `flags & 1` (`respect_freeze`) while frozen, it returns `simulated_ticks = 0` without mutating state.
- **No retroactive credit:** `compute_bounded_offscreen_delta` returns `0` if `offscreen_eligible == false`, `last_settled_world_tick == 0` (legacy save or pre-opt-in), or `world_sim_tick <= last_settled_world_tick`.
- **Server-only distribution:** `marrow-sim-host` remains `side: .Server`, `mcnt = 0`, and exports cleanly as a single self-contained `--sandbox`-verified `.marrow` package (`dist/marrow_sim_host_standalone/`) with zero `MMET.required_pack_hash` impact on clients.
