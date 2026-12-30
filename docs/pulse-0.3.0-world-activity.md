# Pulse `0.3.0` — Unloaded World-Tick & Activity Catch-Up Architecture

## Goal

Extend Pulse beyond machine/pipe `FactoryGraph`s to cover **in-world unloaded activity** — crops, saplings, tall plants, copper oxidation, farmland hydration, modded `randomTick` blocks, animal baby growth & breeding cooldowns, chicken/armadillo drop timers, zombie-villager curing, villager restocks & farmer crop harvesting/replanting/bread crafting, and recognized passive/observer-piston farms — **without chunk loaders**, **without client pack changes**, and **without adding `.WorldWrite` to core `pulse`**.

## Package Split & Privilege Separation

| Package | Kind | Side | Caps | Role |
|---|---|---|---|---|
| `pulse` | `Mod` | `.Server` | `[.WorldRead, .Save]` | Unchanged minimal read-only simulation host & authoritative `WorldSimClock` (`OP_WORLD_CLOCK`). |
| `pulse-core` | `Library` | `.Both` | `[]` | Adds pure-Blood `activity.blood`: deterministic `SplitMix64` PRNG, exact Binomial & Negative-Binomial samplers, vanilla crop/tall-plant/sapling/copper/entity/villager/farm catch-up models, and `ChunkActivityLedger` persistence codecs. |
| `pulse-activity` | `Mod` | `.Server` | `[.WorldRead, .WorldWrite, .Save]` | Optional server-only mod (`optional_deps: ["pulse"]`, `required_pack_hash == 0x0000000000000000`) applying budgeted world-tick catch-up on chunk reload using `Mcs1Reader`, `set_blocks`, `random_tick_block`, `apply_bonemeal_ex`, `entity_set_age`, `entity_merge_nbt`, and `storage_transfer_ex`. |

## Mathematical Foundation (Unloaded Activity Equivalence)

### 1. Random-Tick Sampling (`ServerLevel.tickChunk`)
In vanilla Minecraft, each `16×16×16` chunk section picks `randomTickSpeed` positions uniformly with replacement out of `4,096` blocks per tick. Over $\Delta t$ unloaded running ticks, a block experiences:
$$H \sim \text{Binomial}\!\left(\Delta t \cdot \text{randomTickSpeed},\; \frac{1}{4096}\right)$$

`sample_binomial(rng, n, p_num, p_den)` uses three exact/O(1) regimes:
- **Exact Bernoulli** for $n \le 64$.
- **Exact Geometric Waiting-Time** when $\mu = np \le 64.0$ (exact distribution in $O(\mu)$ steps; for `randomTickSpeed = 3`, this is **100% exact** up to ~87,000 ticks / 3.6 Minecraft days per block!).
- **Normal with continuity correction** (Box-Muller, clamped to $[0, n]$) when $\mu > 64.0$, giving O(1) runtime even for millions of unloaded ticks.

### 2. Multi-Stage Negative Binomial Transitions
For multi-stage processes with heterogeneous per-stage probabilities (e.g., farmland hydration → crop growth, sapling `stage 0 → stage 1 → tree`, or multi-stage copper oxidation), `sample_negative_binomial_stages` samples exact geometric inter-arrival times per stage until either the target stage completes or the random-tick hit budget is exhausted.

### 3. Chunk Scanning & Budgeted Reload Queue
- On `ChunkUnload`, `pulse-activity` records `(dim, cx, cz) -> world_sim_tick` in `ChunkActivityLedger` (persisted via `Save.save_blob` under `PACT` v1).
- On `ChunkLoad`, elapsed ticks are computed from Pulse's `OP_WORLD_CLOCK` (`+0` while offline or `/tick freeze`d; fallback to `WorldRead.server_tick_state` when `pulse` is absent) and scaled by configurable `simulation_speed_bps` (default `10_000` = `1.0×`).
- Chunks are processed through a **per-tick budgeted queue** (default `2` chunks / `64` generic `random_tick_block` calls per tick) using `WorldRead.chunk_snapshot` (`Mcs1Reader`) with **palette-level section skipping**, skipping any 16×16×16 section whose palette contains no tracked growable blocks in $O(|\text{palette}|)$ time.

### 4. Entities, Villagers, and Recognized Farm Contraptions
- **Animals**: `entity_age_ticks` → `entity_set_age` advances baby `age < 0` to `0` and drains breeding cooldown `age > 0` to `0` in O(1); `entity_drop_timer` + `entity_merge_nbt` drains chicken `EggLayTime` / armadillo `scuteTime`; `zombie_villager_conversion_ticks` drains curing time toward `1`.
- **Villagers**: Computes elapsed daytime work ticks (`[2000, 9000)` per 24,000-tick day), restocks trades, and for `minecraft:farmer` villagers (when `mobGriefing` is enabled) runs bounded grow → harvest → replant → `3 wheat -> 1 bread` cycles.
- **Recognized Farm Contraptions**: Detects safe observer+piston sugarcane/bamboo or cactus columns feeding a collection hopper/chest and deposits binomial yield directly into the collection container (which can seamlessly chain into `pulse-vanilla` / `pulse` `FactoryGraph` tech setups).
- **Explicit Safety Boundary**: Arbitrary general redstone circuits (flying machines, piston doors, comparator clocks, TNT dupers) are **excluded by default** rather than approximated unsafely.
