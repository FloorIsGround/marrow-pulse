# Pulse 0.2.0 — Cross-Mod Multi-Resource Factories, Mixed Inventories, Wireless Channels & Half-Loaded Live Streaming

## Overview

Pulse `0.2.0` extends Pulse's demand-driven, chunk-loader-free simulation engine (`pulse_core` + `pulse`) with four capabilities required by real Marrow tech and automation modpacks (**Powah!**, **Charging Gadgets**, **Mekanism**, **XNet**, **Ender IO**, and **Vanilla**):

1. **Multi-Ingredient, Multi-Output, Multi-Domain Recipes (`pulse_core/factory.blood`):**
   - Arbitrary `N` typed inputs + `M` typed outputs + continuous per-tick `tick_inputs` / `tick_outputs` across all 5 Marrow `PortBus` domains (`0=Item`, `1=Fluid`, `2=Energy`, `3=Chemical`, `4=Heat`, plus `255=Internal` burn buffers).
   - Supports Mekanism Electrolytic Separators (`Water + FE -> H2 + O2`), Pressurized Reaction Chambers (`Item + Fluid + Chemical + FE -> Item + Chemical`), Metallurgic Infusers, Ender IO 3-input Alloy Smelters, Powah Reactors/Furnators, and exact Vanilla Furnace fuel ignition + `litTime` decay.
2. **Mixed Multi-Slot Inventories & Unsorted/Filtered/Periodic Pipes (`pulse_core/factory.blood`):**
   - Dynamic unlocked multi-slot containers (Vanilla Chests, Barrels, Hoppers, Storage Drawers) holding mixed `(resource_key, meta_id)` stacks with exact Pass-1 stack merging + Pass-2 empty-slot allocation.
   - Priority-ordered, round-robin, whitelist/blacklist filtered, slot-masked, and periodic (`interval_ticks`: `8t` Hoppers, `20t` Ender IO Conduits, `N`-tick XNet channels) transfer edges.
   - **Exactness Theorem:** `FactoryGraph.advance_exact(delta_ticks, max_events)` is 100% bit-for-bit equivalent to running `step_one_tick()` `delta_ticks` times while collapsing idle intervals in `O(1)` (even across mixed periodic intervals via `edge_fired_since_change` fixed-point detection) and constant-rate interior regimes in `O(events)`.
3. **Cross-Mod Port Stitching + Wireless Channels + Half-Loaded Live Streaming (`pulse_core/factory_stitch.blood`):**
   - **Physical face stitching (`face 0..=5`):** Opposite-face `SimPortKey` stitching across independent mods and chunk seams with exact filter-algebra intersection and per-`(domain, resource_key, meta_id)` zero-sum `PortDelta`s (`Σ net_delta == 0`).
   - **Many-to-many Logical Channel Ports (`face = PORT_FACE_CHANNEL = 255`):** Keyed by `(channel_ns, channel_id, domain)` for Powah Ender Gates/Cells, Mekanism Quantum Entangloporters, Ender IO Dimensional Transceivers, and XNet Wireless Routers across any dimensions.
   - **Half-Loaded Live Boundary Tap (`OP_FACTORY_LIVE_TAP`, `op16`):** Loaded chunks (border cables or wireless receivers) can pull from or push into unloaded distant/cross-dimensional parked factories (batched at e.g. 1 Hz) with exact rate/interval anti-spam budgeting, fractional hopper tick carry, strict `/tick freeze` respect, and single-unit conservation.
4. **Low-Invasiveness Adoption (`mods/pulse_client` + `mods/pulse_vanilla`):**
   - **`pulse-client` Kit (`mods/pulse_client/client.blood`):** Zero-dependency client helper (`deps: []`, copy-in or Marrow Kit) wrapping probing, durable world-clock queries, declarative builders, binary codecs, two-step settlement, `CLAIM_ONLY` break guards, and `live_tap_*` behind ~5 methods — shrinking mod integration from ~500+ lines to **~60–110 lines**.
   - **`pulse-vanilla` Optional Server Mod (`mods/pulse_vanilla/`):** Keeps core `pulse` strictly `caps: [.WorldRead, .Save]` (no `.WorldWrite`), while bridging vanilla Chests, Trapped Chests, Barrels, Hoppers, Furnaces, Blast Furnaces, and Smokers into Pulse's `SharedFactoryGraph` so vanilla + modded automation stitches seamlessly out of the box.

---

## Additive Wire ABI (`pulse.sim.v1` / `pulse.sim.v2`)

All v1 ops `1..5`, v2 ops `6..9`, and scalar shared-port ops `10..12` remain 100% backwards-compatible.

| Feature Bit | Value | Meaning |
|---|---|---|
| `FEAT_TYPED_FACTORY_ISLANDS` | `1 << 7` (`0x0080`) | `op13` / `op14` / `op15` typed multi-resource shared factory subgraphs |
| `FEAT_LIVE_BOUNDARY_TAP` | `1 << 8` (`0x0100`) | `op16` half-loaded live↔unloaded streaming + wireless channel ports |

| Op | Name | Request | Response | Purpose |
|---|---|---|---|---|
| `13` | `OP_FACTORY_SUBGRAPH_UPSERT` | Variable `<= 256 KiB` | `20 B` | Upsert typed multi-slot/multi-recipe subgraph + physical/channel ports; pre-settles touched peers |
| `14` | `OP_FACTORY_SUBGRAPH_SETTLE` | `32 B` | Variable `<= 256 KiB` | Settle (or `CLAIM_ONLY`) component; returns settled slots, rule progress, edge phases, and exact per-resource `PortDelta`s |
| `15` | `OP_FACTORY_SUBGRAPH_REMOVE` | `16 B` | `4 B` | Idempotent removal (`REMOVE_FLAG_SETTLE_PEERS` optional) |
| `16` | `OP_FACTORY_LIVE_TAP` | `56 B` | `48 B` | Half-loaded `EXTRACT` (specific or wildcard `key=0`) / `INSERT` across physical seam or wireless channel |
