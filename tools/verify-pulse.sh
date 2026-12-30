#!/usr/bin/env bash
# End-to-end verification of modular `pulse` + `pulse-core`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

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

TMP="$(mktemp -d "${TMPDIR:-/tmp}/pulse-mod-verify.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

MODS_ONLY="$TMP/mods_only"
mkdir -p "$MODS_ONLY"
cp -R "$ROOT/packages/pulse_core" "$MODS_ONLY/pulse_core"
cp -R "$ROOT/packages/pulse" "$MODS_ONLY/pulse"

"$MARROW_BIN" tree "$MODS_ONLY"
"$MARROW_BIN" pack "$MODS_ONLY/pulse" -o "$TMP/pack_pulse" --json

WS="$TMP/ws"
mkdir -p "$WS/mods"
cp -R "$MARROW_SDK"/* "$WS/"
cp -R "$MODS_ONLY/pulse_core" "$WS/mods/pulse_core"
cp -R "$MODS_ONLY/pulse" "$WS/mods/pulse"
sed -i 's|unloaded: \["marrow.blood"\]|unloaded: ["mods/pulse_core/marrow.blood"]|' "$WS/mods/pulse_core/package.blood"
sed -i 's|unloaded: \["marrow.blood"\]|unloaded: ["mods/pulse/marrow.blood"]|' "$WS/mods/pulse/package.blood"
python3 - "$WS/workspace.blood" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text()
idx = t.rfind("]")
before = t[:idx].rstrip()
if not before.endswith(","): before += ","
p.write_text(before + '\n        "mods/pulse_core",\n        "mods/pulse"\n    ]\n}\n')
PY

for pkg in pulse_core pulse; do
    (cd "$WS" && "$BLOOD_BIN" --no-color --db "$TMP/db" check "$pkg" && "$BLOOD_BIN" --no-color --db "$TMP/db" lint "$pkg" && "$BLOOD_BIN" --no-color --db "$TMP/db" test "$pkg")
done

"$MARROW_BIN" check "$WS" --strict-wiring
"$MARROW_BIN" fuse "$MODS_ONLY" -o "$TMP/pulse.clot" --mc 26.4.1 --compile --release --db "$TMP/fuse-db"
"$MARROW_BIN" inspect "$TMP/pulse.clot"
"$MARROW_BIN" fuzz --clot "$TMP/pulse.clot" --dll "$MARROW_LIB" --runs 40 --steps 40 --fault-rate 0.1
echo "==> All modular Pulse checks passed."
