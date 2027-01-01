# Pulse for Marrow

**Pulse** is an optional, server-only demand-driven simulation suite for [Marrow](https://marrowmc.com) (`^0.3.25` / Minecraft `26.4.1`).

It lets tech, automation, logistics, vanilla storage/smelting, and vanilla + modded crops/animals/villagers/auto-farms keep progressing accurately while chunks are unloaded — **interoperably across independent mods**, **without chunk loaders**, **without forcing chunks**, and **without changing client modpacks** (`side: .Server`, `deps: []`, `required_pack_hash` invariant).

## Highlights (`v0.3.4` — Multi-Player Scaling Polish & Conservation Hardening)

- **Zero Wire/Contract Changes (`v1` Frozen Drop-In Upgrade):** Byte-for-byte identical `pulse.sim.v1` / `pulse.activity.v1` protocols, `pulse-client` Kit, `caps: [.WorldRead, .Save]` on core `pulse`, and `required_pack_hash == 0x0000000000000000`. All existing consumers (`powah`, `charginggadgets`, `ranged-pumps`, `animal-feeding-trough`, `farmersdelight`) work unchanged.
- **Major Large-World, Wireless Mesh, and 27-Slot Factory Speedups (Measured on Marrow `0.3.31` / Blood `0.0.30 --release`):**
  - **3,600-chunk 8-player rolling churn:** `47.7 ms → 1.48 ms` p50 (**`32.1×`**), `74.9 ms → 1.81 ms` p95 (**`41.3×`**), dropping ticks over 50 ms from `87/200` to `0/200`.
  - **128-owner active wireless mesh (16,256 edges, 6,000 ticks):** `510.6 ms → 12.95 ms` (**`39.4×`**) via O(1)-amortized `record_edge_transfer`, 56-byte cache-line-packed `ResolvedFactoryEdge`, already-sorted edge prechecks, and zero-clone channel peer iteration.
  - **256-chunk 4-channel boundary churn:** `38.35 ms → 3.70 ms` p95 (**`10.4×`**), plus **1.7×–2.0×** faster cold physical-bus churn via single-tick lightweight finalization, dense stitched topology, reusable BFS scratch, and O(1) slot/rule writeback.
  - **200 four-chunk 27-slot 3-stage factories (24h catch-up):** `933.0 ms → 615.4 ms` (**`1.52×`**) via `std.u64.trailing_zeros` bitmask slot dispatch, `phase_ticks < h` horizon gating, and round-robin `compute_macro_period` folding.
- **Adversarial Conservation & Durability Hardening:**
  - Strict-interior `safe_factory_linear_steps` (`> margin_out`, `cap - v > margin_in`) closing mid-tick empty-slot selection flips; fresh quiescence resets across manual `step_one_tick()` / `advance_exact()`; 128-bit edge transfer totals + 192-bit (`U192`) opposing-flow cancellation before symmetric `[-i64::MAX, +i64::MAX]` `PortDelta` clamping; uncapped `remove_subgraph(..., settle_peers: true)` peer completion; same-tick failed-save retry throttling under `/save-off`; and per-tick `OP_WORLD_CLOCK` caching + deduplicated unload/reload tracking in `pulse-activity` and `pulse-vanilla`.
- **Formally Frozen `v1` Specification ([docs/pulse-v1-spec.md](docs/pulse-v1-spec.md)):** Strictly-additive byte-for-byte wire contract for `pulse.sim.v1` and `pulse.activity.v1`, aligned with Marrow canonical units (`marrow.PORT_ENERGY_RESOURCE_HASH`, `marrow.PORT_HEAT_RESOURCE_HASH`, `81,000` droplets/bucket / `81` per mB; legacy `0`/`1`/`2` keys remain accepted and normalized), `WorldWrite.tick_hold` + `/tick freeze` zero advancement, mid-session quarantine/hot-reload auto-recovery, and non-atomic save-skew / crash-replay conservation guarantees.
- **Core `pulse` Host (`side: .Server`, `deps: []`, `caps: [.WorldRead, .Save]`):** Minimal, strictly read-only simulation host with zero `.WorldWrite` privileges and zero client pack impact:
  - **Durable World Simulation Clock (`OP_WORLD_CLOCK`, op 6):** Persists `(world_epoch, world_sim_tick, settlement_seq)` across saves/restarts (`+0` offline or under `/tick freeze`).
  - **Multi-Domain Cross-Mod Factory Graphs (`ops 13–15`):** Unified resource model aligned 1:1 with Marrow `PORT_DOMAIN_*` (`Item`, `Fluid`, `Energy`, `Chemical`, `Heat`, `Internal`), supporting mixed multi-slot inventories, multi-input/output recipes, priority/round-robin/filtered/periodic pipes, staggered-join pre-settlement, **bit-for-bit O(1) single-tick & macro-period event-horizon jumping** (up to 72× faster on periodic pipes over 24h+), O(1) subgraph detach, and O(N) same-tick mass-park.
  - **Wireless Cross-Dimensional Channels & Half-Loaded Live Streaming (`OP_FACTORY_LIVE_TAP`, op 16):** Connect unloaded factories across distance/dimensions via `PORT_FACE_CHANNEL` and stream conserved resources into loaded bases without loading remote chunks.
  - **Legacy Compatibility (`ops 1–12`):** Retains full backwards compatibility for `pulse.sim.v1` / `pulse.sim.v2`, `blood_marrow.sim_sched_host.v1` / `.v2`, and virtual `marrow-sim-host`.
- **Optional `pulse-activity` World-Tick Catch-Up Mod (`side: .Server`, `deps: []`, `caps: [.WorldRead, .WorldWrite, .Save]`):**
  - *Unloaded Activity*-style O(1) Binomial / Negative-Binomial catch-up on chunk reload for vanilla crops (with real 3×3 farmland moisture & crowding), tall plants (sugar cane, cactus, bamboo, kelp with `kelp_plant` stems), saplings, oxidizing copper (preserving `waterlogged=true` grates), animal aging & breeding cooldowns (`AgeLocked` safe), egg/scute drop timers, curing zombie villagers, farmer villagers (collector-conserved harvesting/replanting/bread crafting), and verified observer+piston+hopper auto-farms — with 3-state `WorldRead.is_loaded` transition observation (detecting ticket-level unloads/reloads even when `ChunkMap` retains chunks without firing `ChunkUnload`) and mirror-drain retries.
  - Hosts the `pulse.activity.v1` service (`OP_PING`, `OP_REGISTER_CROP`, `OP_REGISTER_RT_BLOCK`) so modded crops and random-tick blocks opt in with 1–2 lines and zero chunk/save boilerplate.
  - Syncs automatically to Pulse's `OP_WORLD_CLOCK` when `pulse` is installed (or persists its own `PACT` v2 monotonic clock standalone), with admin controls via `/pulseact` (`/pact`).
- **Unified Zero-Dependency `pulse-client` Kit (`deps: []`, `caps: []`):**
  - `PulseClient` + `FactoryBuilder` for factories, wireless channels, and live taps.
  - **NEW `ActivityClient`** (`register_crop`, `register_rt_block`, `CropRegSpec.vanilla_crop`, `CropRegSpec.simple_crop`) for 1-line modded crop & random-tick opt-in.
- **Optional `pulse-vanilla` Server Bridge (`caps: [.WorldRead, .WorldWrite, .Save]`):** Bridges vanilla Chests, Trapped Chests, Barrels, Hoppers, Furnaces, Blast Furnaces, and Smokers into Pulse factories.

## Installing on a Server

Download the `.marrow` server artifacts you want from [Releases](https://github.com/FloorIsGround/marrow-pulse/releases):
- `pulse-0.3.4.marrow` — Core simulation host (factories, wireless channels, live taps, world clock)
- `pulse-activity-0.3.4.marrow` — Optional unloaded world-tick catch-up (vanilla + registered modded crops/blocks/animals/villagers/farms)
- `pulse-vanilla-0.3.4.marrow` — Optional vanilla chest/hopper/furnace factory bridge
- `pulse-client-0.3.4.marrow` — Zero-dependency client Kit for mod developers

Clients do **not** need to install any Pulse package (`required_pack_hash == 0x0000000000000000`).

## Integrating Pulse in a Mod

See the complete **[Mod Integration Guide](docs/mod-integration-guide.md)** for copy-paste Blood examples across all four adoption paths:
1. Boundary-only `OP_WORLD_CLOCK` (`op 6`) — zero loaded per-tick IPC
2. Cross-mod factories & live taps (`PulseClient` + `FactoryBuilder`)
3. 1-line modded crop / random-tick registration (`ActivityClient.register_crop` / `register_rt_block`)
4. Pure-Blood custom math (`pulse-core` `.Both` library)

## Repository Layout

- `mod/` — Self-contained single-package `pulse` server mod (`side: .Server`, `deps: []`), generated by `tools/export-standalone.sh`.
- `activity-mod/` — Self-contained single-package `pulse-activity` server mod (`side: .Server`, `deps: []`), generated by `tools/export-activity-standalone.sh`.
- `vanilla-mod/` — Self-contained single-package `pulse-vanilla` server mod (`side: .Server`, `deps: []`), generated by `tools/export-vanilla-standalone.sh`.
- `packages/pulse_core/` — Pure-Blood `.Both` library (`pulse-core`) containing `WorldSimClock`, `FactoryGraph`, `SharedFactoryGraph`, `AutomationIsland`, `SharedIslandGraph`, `WakeScheduler`, `SimTickLedger`, and `activity.blood` (Binomial/NegBinomial samplers, crop/plant/copper/entity/villager/farm math, `ChunkActivityLedger`).
- `packages/pulse/` — Modular `pulse` host adapter depending on `pulse-core`.
- `packages/pulse_activity/` — Modular `pulse-activity` world-tick catch-up mod depending on `pulse-core`.
- `packages/pulse_client/` — Zero-dependency `.Server` `pulse-client` Kit (`PulseClient`, `FactoryBuilder`, `ActivityClient`).
- `packages/pulse_vanilla/` — Optional `.Server` Vanilla Chest/Barrel/Hopper/Furnace bridge mod (`pulse-vanilla`).
- `packages/pulse_kit/` — Optional `.Server` host bridge kit (`pulse-kit`).
- `packages/pulse_governor/` — Optional load-adaptive TPS governor mod (`pulse-governor`).
- `docs/` — [Frozen `v1` Wire & Conservation Spec](docs/pulse-v1-spec.md), [Mod Integration Guide](docs/mod-integration-guide.md), [Pulse 0.3.0 World Activity Architecture](docs/pulse-0.3.0-world-activity.md), [Pulse 0.2.0 Factory Architecture](docs/pulse-0.2.0-architecture.md), [Demand-Driven Automation](docs/demand-driven-automation.md), and [TPS Governor & Scheduling](docs/tps-governor-and-scheduling.md).
- `tools/` — Reproducible export, test, sandbox, `required_pack_hash` invariance, coexistence, and fuzz verification scripts.

## Building & Verifying

Requires Marrow `0.3.25+` (verified on `0.3.27` / Blood `0.0.27`):

```bash
./tools/export-standalone.sh           # regenerates mod/ + sandbox, pack, tests, required_pack_hash & coexistence checks
./tools/export-activity-standalone.sh  # regenerates activity-mod/ + sandbox, pack, tests, fuse with pulse & fuzz checks
./tools/export-vanilla-standalone.sh   # regenerates vanilla-mod/ + sandbox, pack, tests, fuse with pulse & fuzz checks
./tools/verify-pulse.sh                # verifies modular pulse-core + pulse
./tools/verify-suite.sh                # verifies full 7-package Pulse suite + fuse + 40x40 fuzz
```

## License

MIT — see [LICENSE](LICENSE).
