#!/usr/bin/env bash
# Reproducibly exports the self-contained single-package `pulse-vanilla` server mod
# (`side: .Server`, `deps: []`, `optional_deps: ["pulse"]`, `required_pack_hash == 0x0`)
# to `vanilla-mod/` from canonical MIT sources in `packages/pulse_client/client.blood`
# and `packages/pulse_vanilla/`, keeping `package.blood` strictly within the sandboxed
# Marrow SDK allowlist (`prim`, `wire`, `marrow`).
#
# Usage:
#   ./tools/export-vanilla-standalone.sh [--out DIR] [--no-verify]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/vanilla-mod"
DO_VERIFY=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out) OUT="$2"; shift 2 ;;
        --no-verify) DO_VERIFY=0; shift ;;
        *) echo "usage: $0 [--out DIR] [--no-verify]" >&2; exit 2 ;;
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
import pathlib, shutil, sys

root = pathlib.Path(sys.argv[1])
dst = pathlib.Path(sys.argv[2])
client_dir = root / "packages" / "pulse_client"
van_dir = root / "packages" / "pulse_vanilla"

shutil.copyfile(van_dir / "LICENSE", dst / "LICENSE")

(dst / "marrow.blood").write_text(
"""Mod {
    id: "pulse-vanilla"
    name: "Pulse Vanilla Bridge"
    version: "0.3.0"
    description: "Optional server-only bridge connecting vanilla Chests, Barrels, Hoppers, Furnaces, Blast Furnaces, and Smokers into Pulse's cross-mod unloaded automation islands."
    license: "MIT"
    authors: ["FloorIsGround"]
    repo: "https://github.com/FloorIsGround/marrow-pulse"
    namespaces: ["pulse_vanilla"]
    side: .Server
    sdk: "^0.3.25"
    mc: ["26.4.1"]
    caps: [.WorldRead, .WorldWrite, .Save]
    hooks: [
        .Init,
        .Shutdown,
        .WorldLoad,
        .WorldSave,
        .ChunkUnload,
        .ChunkLoad,
        .BlockPlace,
        .BlockInteract,
        .BlockBreak,
        .BlockBreakCommitted,
        .ServerTick,
    ]
    provides: ["pulse.vanilla.v1"]
    optional_deps: ["pulse"]
    exports: []
    deps: []
}
""",
    encoding="utf-8",
)

(dst / "package.blood").write_text(
"""Package {
    name: "pulse_vanilla"
    caps: []
    unloaded: ["marrow.blood"]
    deps: [
        Dep { name: "prim", caps: [] },
        Dep { name: "wire", caps: [] },
        Dep { name: "marrow", caps: [] },
    ]
}
""",
    encoding="utf-8",
)

raw_client = (client_dir / "client.blood").read_text(encoding="utf-8")
assert raw_client.startswith("namespace pulse_client\n"), "unexpected namespace in client.blood"
body_client = raw_client[len("namespace pulse_client\n"):]
header = (
    "namespace pulse_vanilla\n"
    "// Reproducibly exported from canonical `packages/pulse_client/client.blood` (MIT License).\n"
    "// Copyright (c) 2026 FloorIsGround. Do not edit by hand; re-run `tools/export-vanilla-standalone.sh`.\n"
)
(dst / "pulse_client_inline.blood").write_text(header + body_client, encoding="utf-8")

for src_name in ("planner.blood", "lib.blood", "tests.blood"):
    raw = (van_dir / src_name).read_text(encoding="utf-8")
    (dst / src_name).write_text(raw.replace("pulse_client.", ""), encoding="utf-8")
PY
}

echo "==> Exporting self-contained pulse-vanilla to $OUT"
generate_export "$OUT"
if [[ "$DO_VERIFY" -eq 0 ]]; then
    echo "==> Export complete (--no-verify)."
    exit 0
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/pulse-vanilla-standalone.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

echo "==> 1. Reproducibility check"
generate_export "$TMP/regen"
diff -ru "$OUT" "$TMP/regen"
echo "ok: pulse-vanilla standalone export is byte-for-byte reproducible"

echo "==> 2. Sandbox check & standalone pack"
"$MARROW_BIN" check "$OUT" --sandbox
"$MARROW_BIN" pack "$OUT" -o "$TMP/pack_van" --json

echo "==> 3. Standalone Blood check, lint, tests & strict-wiring"
WS="$TMP/ws"
mkdir -p "$WS/mods"
cp -R "$MARROW_SDK"/* "$WS/"
cp -R "$OUT" "$WS/mods/pulse_vanilla"
sed -i 's|unloaded: \["marrow.blood"\]|unloaded: ["mods/pulse_vanilla/marrow.blood"]|' "$WS/mods/pulse_vanilla/package.blood"
python3 - "$WS/workspace.blood" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text()
idx = t.rfind("]")
before = t[:idx].rstrip()
if not before.endswith(","): before += ","
p.write_text(before + '\n        "mods/pulse_vanilla"\n    ]\n}\n')
PY

(cd "$WS" && "$BLOOD_BIN" --no-color --db "$TMP/db" check pulse_vanilla \
    && "$BLOOD_BIN" --no-color --db "$TMP/db" lint pulse_vanilla \
    && "$BLOOD_BIN" --no-color --db "$TMP/db" test pulse_vanilla)
"$MARROW_BIN" check "$WS" --strict-wiring

echo "==> 4. Sandboxed fuse with standalone pulse, inspect (required_pack_hash == 0x0), and fuzz"
FUSE_DIR="$TMP/fuse_mods"
mkdir -p "$FUSE_DIR"
cp -R "$OUT" "$FUSE_DIR/pulse_vanilla"
if [[ -d "$ROOT/mod" ]]; then
    cp -R "$ROOT/mod" "$FUSE_DIR/pulse"
fi
"$MARROW_BIN" fuse "$FUSE_DIR" -o "$TMP/pulse_vanilla.clot" --mc 26.4.1 --sandbox --check-sides --compile --release --db "$TMP/fuse-db"
"$MARROW_BIN" inspect "$TMP/pulse_vanilla.clot"
RPH="$("$MARROW_BIN" inspect "$TMP/pulse_vanilla.clot" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["required_pack_hash"])')"
echo "pulse + pulse-vanilla required_pack_hash = $RPH"
[[ "$RPH" == "0x0000000000000000" ]] || { echo "ERROR: expected 0x0000000000000000, got $RPH" >&2; exit 1; }
"$MARROW_BIN" fuzz --clot "$TMP/pulse_vanilla.clot" --dll "$MARROW_LIB" --runs 40 --steps 40 --fault-rate 0.1
echo "==> All Pulse Vanilla standalone, sandbox, required_pack_hash == 0x0, and fuzz gates passed."
