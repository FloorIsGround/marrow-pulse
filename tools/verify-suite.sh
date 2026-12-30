#!/usr/bin/env bash
# End-to-end verification of the full Pulse suite (`pulse-core`, `pulse`, `pulse-client`, `pulse-vanilla`, `pulse-activity`, `pulse-kit`, `pulse-governor`).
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

TMP="$(mktemp -d "${TMPDIR:-/tmp}/pulse-suite.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

"$MARROW_BIN" tree "$ROOT/packages"
"$MARROW_BIN" check "$ROOT/packages/pulse_core" --sandbox
"$MARROW_BIN" pack "$ROOT/packages/pulse_core" -o "$TMP/pack_core" --json
"$MARROW_BIN" pack "$ROOT/packages/pulse_client" -o "$TMP/pack_client" --json
"$MARROW_BIN" pack "$ROOT/packages/pulse_vanilla" -o "$TMP/pack_vanilla" --json
"$MARROW_BIN" pack "$ROOT/packages/pulse_activity" -o "$TMP/pack_activity" --json
"$MARROW_BIN" pack "$ROOT/packages/pulse_kit" -o "$TMP/pack_kit" --json
"$MARROW_BIN" pack "$ROOT/packages/pulse_governor" -o "$TMP/pack_gov" --json

WS="$TMP/ws"
mkdir -p "$WS/mods"
cp -R "$MARROW_SDK"/* "$WS/"
for pkg in pulse_core pulse_client pulse_vanilla pulse_activity pulse_kit pulse_governor; do
    cp -R "$ROOT/packages/$pkg" "$WS/mods/$pkg"
    sed -i "s|unloaded: \[\"marrow.blood\"\]|unloaded: [\"mods/$pkg/marrow.blood\"]|" "$WS/mods/$pkg/package.blood"
done
python3 - "$WS/workspace.blood" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
t = p.read_text()
idx = t.rfind("]")
before = t[:idx].rstrip()
if not before.endswith(","): before += ","
p.write_text(before + '\n        "mods/pulse_core",\n        "mods/pulse_client",\n        "mods/pulse_vanilla",\n        "mods/pulse_activity",\n        "mods/pulse_kit",\n        "mods/pulse_governor"\n    ]\n}\n')
PY

for pkg in pulse_core pulse_client pulse_vanilla pulse_activity pulse_kit pulse_governor; do
    (cd "$WS" && "$BLOOD_BIN" --no-color --db "$TMP/db" check "$pkg" && "$BLOOD_BIN" --no-color --db "$TMP/db" lint "$pkg" && "$BLOOD_BIN" --no-color --db "$TMP/db" test "$pkg")
done

"$MARROW_BIN" check "$WS" --strict-wiring
"$MARROW_BIN" fuse "$ROOT/packages" -o "$TMP/pulse-suite.clot" --mc 26.4.1 --compile --release --db "$TMP/fuse-db"
"$MARROW_BIN" inspect "$TMP/pulse-suite.clot"
"$MARROW_BIN" fuzz --clot "$TMP/pulse-suite.clot" --dll "$MARROW_LIB" --runs 40 --steps 40 --fault-rate 0.1
echo "==> All Pulse suite checks passed."
