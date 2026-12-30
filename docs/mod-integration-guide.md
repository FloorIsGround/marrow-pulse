# Pulse Mod Integration Guide (`v0.3.0`)

This guide shows Marrow mod authors how to adopt **Pulse** (`pulse-0.3.0.marrow`) and **Pulse Activity** (`pulse-activity-0.3.0.marrow`) as **optional dependencies** with zero loaded per-tick IPC overhead and zero client pack changes.

---

## Which Integration Path Should My Mod Use?

| Mod Type | Recommended Path | Capabilities Needed |
| --- | --- | --- |
| **Simple timers / batteries / furnaces / chargers** (e.g., `charginggadgets`, `powah` standalone) | **Path 1:** Boundary-only `OP_WORLD_CLOCK` (`op 6`) via `PulseClient.read_world_clock()` | `optional_deps: ["pulse"]`, `deps: []` |
| **Tech / pipe / logistics / cross-mod factories & wireless energy/item/fluid/chemical setups** (e.g., Mekanism, XNet, Ender IO, Powah cables/reactors) | **Path 2:** `PulseClient` + `FactoryBuilder` (`ops 13..16`) | `optional_deps: ["pulse"]`, optional `pulse-client` Kit (`deps: []`, `caps: []`) |
| **Modded crops (`age` property) & random-tick blocks** (e.g., Farmer's Delight, Pam's, hemp/berries/trees) | **Path 3:** 1-line `ActivityClient.register_crop()` / `register_rt_block()` (`pulse.activity.v1`) | `optional_deps: ["pulse-activity"]`, `pulse-client` Kit (`deps: []`, `caps: []`) |
| **Custom unloaded world-tick simulation** (beehives, composters, custom entities) | **Path 4:** Pure-Blood `pulse-core` math (`sample_binomial`, `advance_crop_stage`, `ChunkActivityLedger`) + `OP_WORLD_CLOCK` | `deps: ["pulse-core"]` (`.Both`, `caps: []`) |

---

## Manifest Setup (`marrow.blood`)

Never require Pulse as a hard dependency unless your mod cannot function without it:

```blood
optional_deps: ["pulse", "pulse-activity"]
```

If using the zero-dependency `pulse-client` Kit (`deps: []`, `caps: []`), either depend on it in a workspace `package.blood` or inline its MIT files (`packages/pulse_client/client.blood` / `activity_client.blood`) into your mod so `package.blood` stays strictly within the sandboxed Marrow SDK allowlist (`marrow fuse --sandbox` / `MarrowMC/registry` CI):

```blood
deps: [
    Dep { name: "pulse_client", caps: [] },
    // ... your normal SDK deps
]
```

Or inline the 4–24 byte `service_bus` wire calls directly (see below) with zero extra packages.

---

## Path 1: Boundary-Only World Clock (`OP_WORLD_CLOCK`, op 6)

Best for single-block or independent unloaded catch-up (zero loaded per-tick IPC!).

1. Drive loaded blocks purely from your own in-memory scheduler (`0` `service_call` crossings per loaded tick).
2. On `HOOK_CHUNK_UNLOAD` (or when parking a block), query `PulseClient.read_world_clock()` to store `(world_epoch, world_sim_tick)`.
3. On `HOOK_CHUNK_LOAD` / `HOOK_BLOCK_INTERACT`, query `read_world_clock()` again. If `world_epoch` matches and `now > start`, apply exact catch-up for `delta = now - start`. If `world_epoch` changed or clock is absent, re-anchor cleanly with `0` retroactive credit.

```blood
let client: pulse_client.PulseClient = pulse_client.PulseClient.new()
if client.read_world_clock() is .Some(clk) {
    // clk.world_epoch, clk.world_sim_tick, clk.runs_normally, clk.frozen
}
```

**Wire contract (`pulse.sim.v1`, `op = 6`):**
- Request: `4 B` — `[0..2] u16 ver=1`, `[2..4] u16 reserved=0`
- Response: `32 B` — `[0..2] ver=1`, `[2..4] status=0`, `[4] tick_flags (bit 0 = frozen)`, `[5] clock_flags (bit 0 = PERSISTED_LOADED, bit 1 = RUNS_NORMALLY)`, `[6..8] pad`, `[8..16] u64 world_epoch`, `[16..24] u64 world_sim_tick`, `[24..32] u64 settlement_seq`.
- Always verify `status == 0`, `world_epoch != 0`, and `(clock_flags & 1) != 0` before using `world_sim_tick`.

---

## Path 2: Cross-Mod Multi-Domain Factories & Live Boundary Taps (`ops 13..16`)

Lets independent mods share an unloaded factory graph across chunk borders and dimensions — for example, a Powah reactor powering a Charging Gadgets charger or Mekanism machines piped via XNet/Ender IO — with bit-for-bit conservation across `Item`, `Fluid`, `Energy`, `Chemical`, `Heat`, and `Internal` domains.

```blood
let b: pulse_client.FactoryBuilder = pulse_client.FactoryBuilder.new(owner_id, subgraph_id)
let n: u64 = b.add_node(node_id, pulse_client.NODE_ENABLED)
let _ = b.add_slot(n, 0u16, pulse_client.SLOT_ENERGY, pulse_client.DOMAIN_ENERGY,
    pulse_client.RES_ENERGY, 0u32, stored_fe, max_fe)
let _ = b.add_slot(n, 1u16, pulse_client.SLOT_INPUT, pulse_client.DOMAIN_ITEM,
    iron_ore_hash, 0u32, ore_count, 64u64)
let _ = b.add_slot(n, 2u16, pulse_client.SLOT_OUTPUT, pulse_client.DOMAIN_ITEM,
    iron_ingot_hash, 0u32, ingot_count, 64u64)

let r: u64 = b.add_rule(n, 100u32, 0u32, pulse_client.RULE_ENABLED)
b.rule_input(n, r, 0u16, pulse_client.RES_ENERGY, 0u32, 2_000u64)
b.rule_input(n, r, 1u16, iron_ore_hash, 0u32, 1u64)
b.rule_output(n, r, 2u16, iron_ingot_hash, 0u32, 1u64)

// Expose an adjacent block face (0..5) OR a cross-dimensional wireless channel (`PORT_FACE_CHANNEL = 255`):
let _ = b.add_port(node_id, dim, x, y, z, pulse_client.PORT_FACE_CHANNEL,
    pulse_client.PORT_RECEIVE, pulse_client.DOMAIN_ENERGY, 2_000u64)

let _ = client.park_factory(b)
```

### Safe Settlement Lifecycle (Zero Duplication on Crash/Break)
1. **On `HOOK_CHUNK_LOAD` / `HOOK_BLOCK_INTERACT`:**
   - Call `client.settle_factory_claim(owner_id, subgraph_id)` (`CLAIM_ONLY`) to get exact settled slot balances + per-port deltas.
   - Apply balances to your world/block-entity state.
   - Call `client.settle_factory_remove(owner_id, subgraph_id)` (`REMOVE`) only after your write succeeds.
2. **On `HOOK_BLOCK_BREAK`:** Settle and remove the subgraph before dropping block contents.
3. **Half-loaded bases (`OP_FACTORY_LIVE_TAP`, op 16):** While a player's local machine is loaded and its remote supplier is unloaded, call `client.live_tap(...)` at ~1 Hz (`20` ticks) to extract/insert exact conserved resources across a boundary port or wireless channel without loading the remote chunk.

Full wire spec and conservation invariants: [pulse-0.2.0-architecture.md](pulse-0.2.0-architecture.md).

---

## Path 3: 1-Line Modded Crop & Random-Tick Registration (`pulse.activity.v1`)

When `pulse-activity-0.3.0.marrow` is installed on the server, vanilla crops, tall plants, saplings, oxidizing copper, animals, curing zombie villagers, farmer villagers, and verified observer+piston+hopper auto-farms automatically catch up on chunk reload.

Third-party crop or world-tick mods can opt in during `on_init()` in **2 lines** via `pulse_client.ActivityClient` (zero chunk hooks, zero save blobs, zero PRNG code):

```blood
pub fn on_init() needs { marrow.Core } {
    let act: pulse_client.ActivityClient = pulse_client.ActivityClient.new()
    // 1) Fast Binomial age-stage advancement for any `age`-property crop:
    let _ = act.register_crop(
        "farmersdelight:tomatoes",
        pulse_client.CropRegSpec.vanilla_crop(3u16), // max_age=3, p=1/4, min_light=9, needs_farmland=true
    )
    // Or light/soil-custom crop:
    let _ = act.register_crop(
        "mymod:cave_shroom",
        pulse_client.CropRegSpec.simple_crop(4u16, 1u32, 6u32, 0u8),
    )
    // 2) Generic random-tick block (`WorldWrite.random_tick_block` dispatch, capped per reload):
    let _ = act.register_rt_block("immersive:hemp", 16u16)
}
```

### Raw Wire Contract (`pulse.activity.v1`, no `pulse-client` required)
- `OP_PING = 1`: `4 B` `[u16 ver=1, u16 0]` → `16 B` `[u16 ver=1, u16 status=0, u32 flags, u32 speed_bps, u32 registered_count]`
- `OP_REGISTER_CROP = 2`: `24 B` `[u16 ver=1, u16 flags (bit 0 = needs_farmland), u64 block_hash, u16 max_age (1..=25), u8 min_light, u8 pad, u32 p_num, u32 p_den]` → `4 B` `[u16 ver=1, u16 status]`
- `OP_REGISTER_RT_BLOCK = 3`: `16 B` `[u16 ver=1, u16 max_ticks_per_reload (0->16, max 64), u64 block_hash, u32 reserved=0]` → `4 B` `[u16 ver=1, u16 status]`

Notes:
- Registrations persist for the process lifetime (surviving `on_world_load`), never pollute world saves, cannot override vanilla blocks, and respect admin `/pulseact blacklist add <block_id>` overrides.
- If `pulse-activity` is not installed on the server, `register_crop` / `register_rt_block` safely return `false` with zero side effects.

Full architecture and mathematical details: [pulse-0.3.0-world-activity.md](pulse-0.3.0-world-activity.md).
