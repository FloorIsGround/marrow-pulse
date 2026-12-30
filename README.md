# Pulse for Marrow

**Pulse** is an optional, server-only demand-driven simulation host for [Marrow](https://marrowmc.com) (`^0.3.25` / Minecraft `26.4.1`).

It lets tech, automation, and farm mods keep unattended machines and factories progressing accurately while chunks are unloaded — **without chunk loaders**, **without forcing chunks**, and **without changing client modpacks** (`side: .Server`, `deps: []`, `required_pack_hash` invariant).

## Highlights

- **Server-only drop-in (`side: .Server`, `deps: []`, `caps: [.WorldRead, .Save]`):** Add or remove Pulse on any Marrow server with zero client pack changes and zero `.WorldWrite` privileges.
- **Durable World Simulation Clock (`OP_WORLD_CLOCK`, op 6):** Persists `(world_epoch, world_sim_tick, settlement_seq)` across world saves and server restarts (`+0` while offline, `+0` while `/tick freeze`d, `+1` per running or `/tick step` tick; fails closed on terminal `/stop`).
- **Demand-Driven Automation Islands (`OP_ISLAND_UPSERT` / `OP_ISLAND_SETTLE` / `OP_ISLAND_REMOVE`, ops 7–9):** Declarative resource graphs (`Buffer`, `Producer`, `Consumer`, `Processor`, conservative `ExternalBoundary`) with exact event-horizon jumping — bit-for-bit identical to tick-by-tick simulation while collapsing thousands of dormant ticks into single O(1) jumps.
- **Per-Caller Isolated Wake Scheduler (ops 1–5):** Exact one-shot deadlines and chunk-visibility-aware scheduling isolated per calling mod slot.
- **Backwards-compatible service aliases:** Exposes canonical `pulse.sim.v1` / `pulse.sim.v2` alongside legacy `blood_marrow.sim_sched_host.v1` / `blood_marrow.sim_sched_host.v2` and virtual `marrow-sim-host` provides so existing consumers continue working seamlessly.

## Installing on a Server

Download `pulse-0.1.1.marrow` from the [Releases](https://github.com/FloorIsGround/marrow-pulse/releases) page (or build directly from `mod/`) and add it to your server modpack. Clients do **not** need to install Pulse.

## Integrating Pulse in a Mod (Optional Dependency)

Mods do **not** need a hard dependency on Pulse. Declare it as an optional dependency in `marrow.blood`:

```blood
deps: []
optional_deps: ["pulse"]
```

At runtime, probe `service_bus` on the first running server tick and fall back gracefully when Pulse is absent:

```blood
let svc = marrow.service_hash("pulse.sim.v1")
if marrow.Core.service_exists(svc) {
    // Query OP_WORLD_CLOCK (op 6) or OP_ISLAND_* (ops 7..9) at chunk unload / reload / interact boundaries.
}
```

### Recommended Fast Path (Zero Per-Tick IPC)

- Drive **active loaded** machines directly from your mod's local in-memory scheduler (`0` `service_call` crossings per loaded tick).
- Call Pulse strictly at **low-frequency lifecycle boundaries** (`HOOK_CHUNK_UNLOAD`, `HOOK_CHUNK_LOAD`, `HOOK_BLOCK_INTERACT`, `HOOK_PORT_IO`, or low-frequency heartbeats while sleepers exist) so a single IPC call amortizes over hundreds or thousands of unloaded ticks.

## Repository Layout

- `mod/` — Self-contained single-package `pulse` server mod (`side: .Server`, `deps: []`), reproducibly generated from `packages/pulse_core` + `packages/pulse`.
- `packages/pulse_core/` — Pure-Blood `.Both` library (`pulse-core`) for mods that want direct compile-time access to `WorldSimClock`, `AutomationIsland`, `WakeScheduler`, and `SimTickLedger`.
- `packages/pulse/` — Modular `pulse` host adapter depending on `pulse-core`.
- `packages/pulse_kit/` — Optional `.Server` host bridge kit (`pulse-kit`).
- `packages/pulse_governor/` — Optional load-adaptive TPS governor mod (`pulse-governor`).
- `docs/` — Architecture and wire-protocol specifications.
- `tools/` — Reproducible export, test, sandbox, `required_pack_hash` invariance, coexistence, and fuzz verification scripts.

## Building & Verifying

Requires Marrow `0.3.25+` (verified on `0.3.27` / Blood `0.0.27`):

```bash
./tools/export-standalone.sh   # regenerates mod/ and runs sandbox, pack, tests, required_pack_hash & coexistence checks
./tools/verify-pulse.sh        # verifies modular pulse-core + pulse
./tools/verify-suite.sh        # verifies full pulse-core + pulse + pulse-kit + pulse-governor suite
```

## License

MIT — see [LICENSE](LICENSE).
