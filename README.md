# Pulse for Marrow

**Pulse** is an optional, server-only demand-driven simulation host for [Marrow](https://marrowmc.com) (`^0.3.25` / Minecraft `26.4.1`).

It lets tech, automation, logistics, and vanilla storage/smelting setups keep progressing accurately while chunks are unloaded — **interoperably across independent mods**, **without chunk loaders**, **without forcing chunks**, and **without changing client modpacks** (`side: .Server`, `deps: []`, `required_pack_hash` invariant).

## Highlights (`v0.2.0`)

- **Server-only drop-in (`side: .Server`, `deps: []`, `caps: [.WorldRead, .Save]`):** Add or remove Pulse on any Marrow server with zero client pack changes and zero `.WorldWrite` privileges on core `pulse`.
- **Multi-Domain Cross-Mod Factory Graphs (`OP_FACTORY_SUBGRAPH_*`, ops 13–15):** Unified resource model aligned 1:1 with Marrow `PORT_DOMAIN_*` (`Item`, `Fluid`, `Energy`, `Chemical`, `Heat`, `Internal`) supporting mixed multi-slot inventories, multi-ingredient/multi-output recipes, priority/round-robin/filtered/periodic pipes, staggered-join pre-settlement, and exact zero-sum per-resource boundary deltas — audited bit-for-bit identical to tick-by-tick simulation via O(1) event-horizon jumping.
- **Wireless Cross-Dimensional Channels & Half-Loaded Live Streaming (`OP_FACTORY_LIVE_TAP`, op 16):** Connect unloaded factories across distance or dimensions via logical channel ports (`PORT_FACE_CHANNEL`), and let loaded player bases stream power, items, fluids, or chemicals from unloaded remote factories with pulse-token rate limits and strict conservation.
- **Low-Invasiveness `pulse-client` Kit (`deps: []`, `caps: []`):** Zero-dependency `FactoryBuilder` + `PulseClient` helper kit reducing real tech-mod integration (Mekanism, XNet, Ender IO) to ~65–110 lines.
- **Optional `pulse-vanilla` Server Bridge (`caps: [.WorldRead, .WorldWrite, .Save]`):** Separate opt-in server-only mod bridging single Vanilla Chests, Trapped Chests, Barrels, Hoppers, Furnaces, Blast Furnaces, and Smokers into Pulse factories (zero client mod required).
- **Durable World Simulation Clock (`OP_WORLD_CLOCK`, op 6) & Legacy Compatibility:** Persists `(world_epoch, world_sim_tick, settlement_seq)` across saves and restarts (`+0` while offline or `/tick freeze`d). Retains full backwards compatibility for `op1..op12` (wake scheduler, single-mod islands, shared v1 port subgraphs), `pulse.sim.v1` / `pulse.sim.v2`, `blood_marrow.sim_sched_host.v1` / `.v2`, and virtual `marrow-sim-host`.

## Installing on a Server

Download `pulse-0.2.0.marrow` (and optionally `pulse-client-0.2.0.marrow` + `pulse-vanilla-0.2.0.marrow` for vanilla block participation) from the [Releases](https://github.com/FloorIsGround/marrow-pulse/releases) page, or build directly from `mod/`. Clients do **not** need to install Pulse.

## Integrating Pulse in a Mod (Optional Dependency)

Mods do **not** need a hard dependency on Pulse. Declare it as an optional dependency in `marrow.blood`:

```blood
deps: []
optional_deps: ["pulse"]
```

For fast integration with multi-domain factories, wireless channels, and live taps, depend on the zero-dependency `pulse-client` Kit (or probe `service_bus` directly):

```blood
let svc = marrow.service_hash("pulse.sim.v1")
if marrow.Core.service_exists(svc) {
    // Query OP_WORLD_CLOCK (op 6) or park/settle via OP_FACTORY_SUBGRAPH_* (ops 13..16)
    // strictly at chunk unload / load / interact / low-frequency live-tap boundaries.
}
```

### Recommended Fast Path (Zero Loaded Per-Tick IPC)

- Drive **active loaded** machines directly from your mod's local in-memory scheduler (`0` `service_call` crossings per loaded tick).
- Call Pulse strictly at **low-frequency lifecycle boundaries** (`HOOK_CHUNK_UNLOAD`, `HOOK_CHUNK_LOAD`, `HOOK_BLOCK_INTERACT`, or 1 Hz `OP_FACTORY_LIVE_TAP` boundary streaming) so a single IPC call amortizes over hundreds or thousands of unloaded ticks.

## Repository Layout

- `mod/` — Self-contained single-package `pulse` server mod (`side: .Server`, `deps: []`), reproducibly generated from `packages/pulse_core` + `packages/pulse`.
- `packages/pulse_core/` — Pure-Blood `.Both` library (`pulse-core`) containing `WorldSimClock`, `FactoryGraph`, `SharedFactoryGraph`, `AutomationIsland`, `SharedIslandGraph`, `WakeScheduler`, and `SimTickLedger`.
- `packages/pulse/` — Modular `pulse` host adapter depending on `pulse-core`.
- `packages/pulse_client/` — Zero-dependency `.Server` `pulse-client` Kit (`FactoryBuilder` + `PulseClient`).
- `packages/pulse_vanilla/` — Optional `.Server` Vanilla Chest/Barrel/Hopper/Furnace bridge mod (`pulse-vanilla`).
- `packages/pulse_kit/` — Optional `.Server` host bridge kit (`pulse-kit`).
- `packages/pulse_governor/` — Optional load-adaptive TPS governor mod (`pulse-governor`).
- `docs/` — Architecture and wire-protocol specifications (`pulse-0.2.0-architecture.md`, `demand-driven-automation.md`, `tps-governor-and-scheduling.md`).
- `tools/` — Reproducible export, test, sandbox, `required_pack_hash` invariance, coexistence, and fuzz verification scripts.

## Building & Verifying

Requires Marrow `0.3.25+` (verified on `0.3.27` / Blood `0.0.27`):

```bash
./tools/export-standalone.sh   # regenerates mod/ and runs sandbox, pack, tests, required_pack_hash & coexistence checks
./tools/verify-pulse.sh        # verifies modular pulse-core + pulse
./tools/verify-suite.sh        # verifies full pulse-core + pulse-client + pulse-vanilla + pulse-kit + pulse-governor suite
```

## License

MIT — see [LICENSE](LICENSE).
