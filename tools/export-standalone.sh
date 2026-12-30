#!/usr/bin/env bash
# Reproducibly exports the self-contained single-package `pulse` server mod
# (`side: .Server`, `deps: []`) to `mod/` from canonical MIT sources in
# `packages/pulse_core/` and `packages/pulse/`, keeping the canonical `.Both`
# `pulse-core` library and modular package layout completely untouched.
#
# Usage:
#   ./tools/export-standalone.sh [--out DIR] [--no-verify]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/mod"
DO_VERIFY=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out)
            OUT="$2"
            shift 2
            ;;
        --no-verify)
            DO_VERIFY=0
            shift
            ;;
        *)
            echo "usage: $0 [--out DIR] [--no-verify]" >&2
            exit 2
            ;;
    esac
done

RT_LATEST="$HOME/.local/share/marrow/runtimes/0.3.27"
if [[ -z "${MARROW_BIN:-}" && -x "$RT_LATEST/bin/marrow" ]]; then
    MARROW_BIN="$RT_LATEST/bin/marrow"
    export MARROW_SDK="${MARROW_SDK:-$RT_LATEST/sdk}"
    export MARROW_LIB="${MARROW_LIB:-$RT_LATEST/lib/libmarrow.so}"
    if [[ -z "${MARROW_BLOOD:-}" && -x "$HOME/.blood/toolchains/v0.0.27/blood" ]]; then
        export MARROW_BLOOD="$HOME/.blood/toolchains/v0.0.27/blood"
        export BLOOD_TOOLCHAIN="${BLOOD_TOOLCHAIN:-0.0.27}"
    fi
else
    MARROW_BIN="${MARROW_BIN:-marrow}"
    export MARROW_SDK="${MARROW_SDK:-$HOME/.local/share/marrow/sdk}"
    export MARROW_LIB="${MARROW_LIB:-$HOME/.local/share/marrow/lib/libmarrow.so}"
fi

export PATH="$HOME/.blood/bin:$HOME/.local/bin:$PATH"
export BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/clang-blood}"
BLOOD_BIN="${MARROW_BLOOD:-blood}"

generate_export() {
    local dst="$1"
    rm -rf "$dst"
    mkdir -p "$dst"

    python3 - "$ROOT" "$dst" <<'PY'
import pathlib, re, shutil, sys

root = pathlib.Path(sys.argv[1])
dst = pathlib.Path(sys.argv[2])
core_dir = root / "packages" / "pulse_core"
host_dir = root / "packages" / "pulse"

shutil.copyfile(host_dir / "LICENSE", dst / "LICENSE")

(dst / "marrow.blood").write_text(
"""Mod {
    id: "pulse"
    name: "Pulse"
    version: "0.3.0"
    description: "Optional server-only demand-driven simulation host for Marrow: durable world clock, multi-domain cross-mod factory graphs (Item/Fluid/Energy/Chemical/Heat), wireless channels, half-loaded live boundary streaming, and wake scheduling without chunk loaders or client pack changes."
    license: "MIT"
    authors: ["FloorIsGround"]
    repo: "https://github.com/FloorIsGround/marrow-pulse"
    namespaces: ["pulse"]
    side: .Server
    sdk: "^0.3.25"
    mc: ["26.4.1"]
    caps: [.WorldRead, .Save]
    hooks: [
        .Init,
        .Shutdown,
        .WorldLoad,
        .ServerTick,
    ]
    has_services: true
    provides: [
        "pulse.sim.v1",
        "pulse.sim.v2",
        "blood_marrow.sim_sched_host.v1",
        "blood_marrow.sim_sched_host.v2",
        "marrow-sim-host",
    ]
    exports: []
    deps: []
}
""",
    encoding="utf-8",
)

(dst / "package.blood").write_text(
"""Package {
    name: "pulse"
    caps: []
    unloaded: ["marrow.blood"]
    deps: [
        Dep { name: "wire", caps: [] },
        Dep { name: "marrow", caps: [] },
    ]
}
""",
    encoding="utf-8",
)

core_files = [
    ("wheel.blood", "core_wheel.blood"),
    ("ledger.blood", "core_ledger.blood"),
    ("pressure.blood", "core_pressure.blood"),
    ("protocol.blood", "core_protocol.blood"),
    ("world_clock.blood", "core_world_clock.blood"),
    ("island.blood", "core_island.blood"),
    ("stitch.blood", "core_stitch.blood"),
    ("factory.blood", "core_factory.blood"),
    ("factory_stitch.blood", "core_factory_stitch.blood"),
]

proto_renames = [
    ("HDR_BYTES", "GOV_HDR_BYTES"),
    ("STATUS_OK", "GOV_STATUS_OK"),
    ("STATUS_BAD_VERSION", "GOV_STATUS_BAD_VERSION"),
    ("STATUS_BAD_LENGTH", "GOV_STATUS_BAD_LENGTH"),
    ("STATUS_UNKNOWN_OP", "GOV_STATUS_UNKNOWN_OP"),
]

for src_name, dst_name in core_files:
    raw = (core_dir / src_name).read_text(encoding="utf-8")
    assert raw.startswith("namespace pulse_core\n"), f"unexpected namespace in {src_name}"
    body = raw[len("namespace pulse_core\n"):]
    if src_name == "protocol.blood":
        for old, new in proto_renames:
            body = re.sub(rf"\b{old}\b", new, body)
    header = (
        "namespace pulse\n"
        "// Reproducibly exported from canonical `packages/pulse_core/" + src_name + "` (MIT License).\n"
        "// Copyright (c) 2026 FloorIsGround. Do not edit by hand; re-run `tools/export-standalone.sh`.\n"
    )
    (dst / dst_name).write_text(header + body, encoding="utf-8")

for host_name in ("protocol.blood", "factory_wire.blood", "engine.blood", "lib.blood", "tests.blood"):
    raw = (host_dir / host_name).read_text(encoding="utf-8")
    rewritten = raw.replace("pulse_core.", "")
    (dst / host_name).write_text(rewritten, encoding="utf-8")
PY
}

echo "==> Exporting self-contained pulse to $OUT"
generate_export "$OUT"

if [[ "$DO_VERIFY" -eq 0 ]]; then
    echo "==> Export complete (--no-verify)."
    exit 0
fi

echo "==> Toolchain: $("$MARROW_BIN" --version) | $("$BLOOD_BIN" --version)"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/pulse-standalone.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

echo "==> 1. Reproducibility check"
generate_export "$TMP/regen"
diff -ru "$OUT" "$TMP/regen"
echo "ok: export is byte-for-byte reproducible"

echo "==> 2. Sandbox check & standalone pack"
"$MARROW_BIN" check "$OUT" --sandbox
"$MARROW_BIN" pack "$OUT" -o "$TMP/pack_standalone" --json

echo "==> 3. Standalone Blood check, lint, tests & strict-wiring"
WS="$TMP/ws_standalone"
mkdir -p "$WS/mods"
cp -R "$MARROW_SDK"/* "$WS/"
cp -R "$OUT" "$WS/mods/pulse"
sed -i 's|unloaded: \["marrow.blood"\]|unloaded: ["mods/pulse/marrow.blood"]|' "$WS/mods/pulse/package.blood"
python3 - "$WS/workspace.blood" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text()
idx = t.rfind("]")
before = t[:idx].rstrip()
if not before.endswith(","): before += ","
p.write_text(before + '\n        "mods/pulse"\n    ]\n}\n')
PY

(cd "$WS" && "$BLOOD_BIN" --no-color --db "$TMP/db_solo" check pulse \
    && "$BLOOD_BIN" --no-color --db "$TMP/db_solo" lint pulse \
    && "$BLOOD_BIN" --no-color --db "$TMP/db_solo" test pulse)
"$MARROW_BIN" check "$WS" --strict-wiring

echo "==> 4. Standalone fuse, inspect (required_pack_hash == 0x0), and fuzz"
SOLO_MODS="$TMP/solo_mods"
mkdir -p "$SOLO_MODS"
cp -R "$OUT" "$SOLO_MODS/pulse"
"$MARROW_BIN" tree "$SOLO_MODS"
"$MARROW_BIN" fuse "$SOLO_MODS" -o "$TMP/solo.clot" --mc 26.4.1 --compile --release --db "$TMP/fuse_solo"
"$MARROW_BIN" inspect "$TMP/solo.clot"
SOLO_RPH="$("$MARROW_BIN" inspect "$TMP/solo.clot" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["required_pack_hash"])')"
echo "standalone required_pack_hash = $SOLO_RPH"
[[ "$SOLO_RPH" == "0x0000000000000000" ]] || { echo "ERROR: expected 0x0000000000000000, got $SOLO_RPH" >&2; exit 1; }
"$MARROW_BIN" fuzz --clot "$TMP/solo.clot" --dll "$MARROW_LIB" --runs 40 --steps 40 --fault-rate 0.1

echo "==> 5. required_pack_hash invariance check with a .Both consumer mod"
PROBE_A="$TMP/probe_client"
PROBE_B="$TMP/probe_server_plus_pulse"
mkdir -p "$PROBE_A/probe_consumer" "$PROBE_B/probe_consumer"
cat > "$PROBE_A/probe_consumer/marrow.blood" <<'EOF'
Mod {
    id: "probe-consumer"
    name: "Probe Consumer"
    version: "0.1.0"
    description: "Minimal .Both probe mod to verify server-only required_pack_hash invariance."
    license: "MIT"
    authors: ["FloorIsGround"]
    namespaces: ["probe_consumer"]
    side: .Both
    sdk: "^0.3.25"
    mc: ["26.4.1"]
    caps: []
    hooks: [.Init]
    optional_deps: ["pulse", "marrow-sim-host"]
    exports: []
    deps: []
}
EOF
cat > "$PROBE_A/probe_consumer/package.blood" <<'EOF'
Package {
    name: "probe_consumer"
    caps: []
    unloaded: ["marrow.blood"]
    deps: [
        Dep { name: "marrow", caps: [] },
    ]
}
EOF
cat > "$PROBE_A/probe_consumer/lib.blood" <<'EOF'
namespace probe_consumer
pub fn on_init() needs { marrow.Core } {}
EOF
cp -R "$PROBE_A/probe_consumer" "$PROBE_B/"
cp -R "$OUT" "$PROBE_B/pulse"

"$MARROW_BIN" fuse "$PROBE_A" -o "$TMP/probe_a.clot" --mc 26.4.1 --compile --release --db "$TMP/fuse_pa"
"$MARROW_BIN" fuse "$PROBE_B" -o "$TMP/probe_b.clot" --mc 26.4.1 --compile --release --db "$TMP/fuse_pb"
H_A="$("$MARROW_BIN" inspect "$TMP/probe_a.clot" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["required_pack_hash"])')"
H_B="$("$MARROW_BIN" inspect "$TMP/probe_b.clot" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["required_pack_hash"])')"
echo "probe_consumer alone required_pack_hash   = $H_A"
echo "probe_consumer + pulse required_pack_hash = $H_B"
[[ "$H_A" == "$H_B" ]] || { echo "ERROR: required_pack_hash drifted ($H_A vs $H_B)" >&2; exit 1; }
echo "ok: required_pack_hash invariant when server adds standalone pulse"

echo "==> 6. Coexistence check (standalone pulse + canonical .Both pulse-core + pulse-kit + pulse-governor)"
COEX="$TMP/coex_mods"
mkdir -p "$COEX"
cp -R "$OUT" "$COEX/pulse"
cp -R "$ROOT/packages/pulse_core" "$COEX/pulse_core"
cp -R "$ROOT/packages/pulse_kit" "$COEX/pulse_kit"
cp -R "$ROOT/packages/pulse_governor" "$COEX/pulse_governor"
"$MARROW_BIN" tree "$COEX"
"$MARROW_BIN" fuse "$COEX" -o "$TMP/coex.clot" --mc 26.4.1 --compile --release --db "$TMP/fuse_coex"
"$MARROW_BIN" inspect "$TMP/coex.clot"
"$MARROW_BIN" fuzz --clot "$TMP/coex.clot" --dll "$MARROW_LIB" --runs 40 --steps 40 --fault-rate 0.1

echo "==> All Pulse standalone export, sandbox, required_pack_hash invariance, and coexistence gates passed."
