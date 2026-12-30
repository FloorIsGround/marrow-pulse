# Cooperative TPS Governance & Simulated Ticks (`marrow-sim-sched` + `marrow-sim-kit` + `marrow-tps-governor`)

Target: **Minecraft `26.4.1`** · **Marrow SDK `^0.3.25`** · **Blood `0.0.26`**

Architecture and copy-paste playbook for keeping heavy tech, automation, logistics, and farm modpacks smooth at 20 TPS without freezing physics or degrading game feel.

---

## Package Architecture

| Package | Kind | Hook Slots | Role |
| --- | --- | ---: | --- |
| [mods/marrow_sim_sched/](file:///home/floor/.t3/worktrees/blood-marrow/t3-a3a2127f-2a5cf7f26af18e90/mods/marrow_sim_sched/) (`marrow-sim-sched` `0.2.0`) | `Library` | `0` | Pure-Blood core (zero `marrow` SDK imports): `SimTickLedger` simulated-tick engine, `WakeScheduler` sleep/wake min-heap, `O(1)` `compute_catchup` / `compute_continuous_catchup`, `pos_phase` / `should_tick_phase`, `PressureTracker` (`TickRunMode` aware), `ChunkHeatTable.unbounded()`, and `blood_marrow.tps_governor.v1` wire codecs + `GovernorClient`. |
| [mods/marrow_sim_kit/](file:///home/floor/.t3/worktrees/blood-marrow/t3-a3a2127f-2a5cf7f26af18e90/mods/marrow_sim_kit/) (`marrow-sim-kit` `0.1.0`) | `Kit` (`.Server`) | `0` | Drop-in Marrow `v0.3.25` host adapter (`GovernorBridge`) wrapping `service_bus`, `WorldRead.server_tick_state`, `WorldRead.is_loaded`, and `WorldRead.player_tracks_chunk` into 3-line integration for any ported mod. Works standalone if `marrow-tps-governor` is absent. |
| [mods/marrow_tps_governor/](file:///home/floor/.t3/worktrees/blood-marrow/t3-a3a2127f-2a5cf7f26af18e90/mods/marrow_tps_governor/) (`marrow-tps-governor` `0.2.0`) | `Mod` (`.Server`) | `1` | Drop-in pack-wide governor: samples `world_telemetry` + `server_tick_state` (`/tick freeze`, `/tick sprint`, custom `/tick rate`), scans hot chunks via single-call `WorldRead.entity_query_infos`, serves `blood_marrow.tps_governor.v1` + broadcasts pressure shifts on `blood_marrow.tps_governor.pressure.v1`, coalesces XP orbs (`HOOK_XP_ORB`), dampens unreachable stuck paths (Yellow+), and runs strict-invariant far mob hibernation (Orange+ only, honoring `entity_fuse`, `entity_frozen_ticks`, `entity_fire_ticks`). |

---

## Astra Swarm Mod-Porting Playbook

When porting a Forge/Fabric/NeoForge tech, magic, automation, or farm mod to Marrow `0.3.25+`, **never** copy 20 Hz per-`BlockEntity` polling loops or force-load chunks with `chunk_ticket_ticking` just to keep machines alive. Follow these 4 steps:

### 1. Add Dependencies
In `marrow.blood`:
```blood
deps: [
    Dep { id: "marrow-sim-sched", req: "^0.2.0" },
    Dep { id: "marrow-sim-kit", req: "^0.1.0" },
]
```
In `package.blood`:
```blood
deps: [
    Dep { name: "marrow", caps: [] },
    Dep { name: "marrow_sim_sched", caps: [] },
    Dep { name: "marrow_sim_kit", caps: [] },
]
```
Keep pure-Blood simulation logic (`src/core/`) depending **only** on `marrow_sim_sched` so core unit tests run without `SimHost`.

### 2. Anchor `SimTickLedger` + `GovernorBridge` in Server State
In `marrow.blood`, set `has_services: true` if you want instant push broadcasts on `GOVERNOR_TOPIC_NAME` (polling works automatically even without `has_services: true`).
```blood
pub struct ServerState {
    pub ledger: marrow_sim_sched.SimTickLedger
    pub gov: marrow_sim_kit.GovernorBridge
    pub step_buf: Vec<marrow_sim_sched.SimStep>
    // ... your dense machine/network arrays
}
```
Call `st.gov.init()` once in `on_init()`, and optionally forward topic broadcasts in `on_service_call`:
```blood
if service == marrow.service_hash(marrow_sim_sched.GOVERNOR_TOPIC_NAME) {
    let _ = st.gov.on_pressure_broadcast(req, st.ledger.sim_tick)
    return []
}
```

### 3. Register Machines / Networks (Headless vs. Lazy Catch-Up)
- **Standalone machines, smelters, generators, farms** (`headless_unloaded = false`):
  - Register with `st.ledger.register(id, chunk, pos_hash, st.ledger.sim_tick, false)`.
  - While idle or mid-craft, sleep until completion with `st.ledger.sleep_until(id, st.ledger.sim_tick + remaining_ticks)`.
  - While the chunk is unloaded, cost is **0 CPU** (sleeping machines whose wake time passes while unloaded park cleanly in `.ParkedUnloaded` and recover automatically on chunk reload).
  - On `PortIo` or right before opening a machine GUI, call `st.gov.catchup_node(mut st.ledger, id, st.ledger.sim_tick)` and feed `step.elapsed_ticks` into `marrow_sim_sched.compute_catchup(..., 0u64)` (uncapped `O(1)` math).
  - While a player has the machine's UI open, call `st.ledger.set_ui_pinned(id, true, st.ledger.sim_tick)` (and `false` on close) so progress bars stay 20 Hz ahead of general budgets.
- **Cross-chunk logistics / power / fluid networks** (`headless_unloaded = true`):
  - Contract pipe/cable runs into endpoint graphs and register the **network** (not every cable block!) with `headless_unloaded = true`.
  - Unloaded networks automatically step at `unloaded_stride` with exact `step.elapsed_ticks` and zero `chunk_ticket_ticking`.

### 4. Drive Simulation in `on_server_tick()`
```blood
// 1. Sync governor & advance monotonic simulation clock ONLY when `runs_normally` is true
//    (`/tick freeze` never banks free production; `/tick step` advances by exactly 1).
st.step_buf.clear()
let n: u64 = st.gov.step_clock_and_ledger(mut st.ledger, 0u64, 1u64, mut st.step_buf)
// 2. Refresh chunk visibility & prefetch chunk policies after status sync.
if st.ledger.sim_tick % 20u64 == 0u64 {
    st.gov.sync_chunks(mut st.ledger, active_chunks.view_of(), st.ledger.sim_tick)
}
for i in 0u64..n {
    let step: marrow_sim_sched.SimStep = st.step_buf[i]
    // Always advance machine/network `step.id` using `step.elapsed_ticks` directly
    // (preserves exact conservation across coarse strides and deferred budget ticks).
}
```
On `HOOK_BLOCK_PLACE` / `HOOK_BLOCK_BREAK` / `PortIo`: call `st.ledger.wake_now(id, st.ledger.sim_tick)` or `st.ledger.wake_chunk(chunk, st.ledger.sim_tick)`.
On `HOOK_CHUNK_UNLOAD`: use `ev.cx` and `ev.cz` (chunk coords, NOT `ev.x`/`ev.z` block origins!) and call `st.ledger.set_chunk_visibility(chunk, .Unloaded, st.ledger.sim_tick)`.
On `HOOK_CHUNK_LOAD`: use `ev.cx` and `ev.cz` and call `st.ledger.set_chunk_visibility(chunk, .LoadedUnobserved, st.ledger.sim_tick)` (automatically recovers `.ParkedUnloaded` and overdue sleeping nodes in that chunk!).
Optionally report heavy chunk work via `st.gov.report_load(chunk, work_units)` so Blood-native factories appear in `/tpsgov hot`.

### 5. Checklist for Swarm PRs (Anti-Patterns to Avoid)
- Do **not** invent arbitrary node/machine/chunk/entity count caps that silently drop work in late-game factories; use dense vectors + swap-remove + unload/TTL pruning.
- Do **not** loop `for _ in 0..elapsed_ticks` during catch-up; always use `O(1)` arithmetic (`compute_catchup` / `compute_continuous_catchup`).
- Do **not** use `WorldWrite.chunk_ticket_ticking` to keep pure-Blood machines running when `SimTickLedger` headless/lazy catch-up handles it.
- Do **not** coarse-tick combat, projectiles, or open-UI machines; pin open UIs with `set_ui_pinned`.
- Always use Marrow `v0.3.25` `WorldRead.entity_query_infos` instead of `entity_query_box` + per-entity `entity_get` loops.

---

## Operator Commands & `.bcfg` Keys (`marrow-tps-governor`)

- `/tpsgov status` (alias `/tpsg`) - live MSPT, pressure band (`GREEN`/`YELLOW`/`ORANGE`/`RED`), `/tick` mode (`FROZEN`/`SPRINT`), strides, hot chunk count, active hibernations, damped stuck paths, and merged XP orbs.
- `/tpsgov hot [1..10]` - top loaded chunks sorted by heat score (`dim:cx,cz`, heat, entity count, block-entity count, active stride).
- `/tpsgov wake` (op level `>= 2`) - immediately clears `ENT_CTRL_NO_AI` on all hibernated mobs and resets stuck-path trackers.

`.bcfg` keys: `enabled`, `yellow_ms` (34), `orange_ms` (41), `red_ms` (47), `hysteresis_ms` (2), `max_chunk_stride` (8), `max_unloaded_stride` (20), `hot_entity_threshold` (48), `hot_be_threshold` (64), `scan_interval_ticks` (20), `scan_chunk_radius` (4), `xp_merge_enabled` (true), `xp_merge_radius` (4), `xp_merge_max_count` (1024, up to 1,000,000), `stuck_path_damping` (true), `stuck_cooldown_ticks` (60), `far_hibernate_enabled` (true), `hibernate_min_dist` (56), `hibernate_wake_dist` (44).

---

## Verification

```sh
./tools/verify-tps-governor.sh
```
Runs `marrow tree`, `--sandbox`, `marrow pack` on all 3 packages, `blood check` + `blood lint` + `blood test` (unit + `SimHost`) on Blood `0.0.26`, `marrow check --strict-wiring`, release `.clot` fuse (`--mc 26.4.1 --compile --release`), streaming `marrow inspect`, and 40-run / 1,600-step `marrow fuzz --clot` on Marrow `0.3.25`.
