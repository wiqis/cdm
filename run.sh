#!/usr/bin/env bash
# ChemicalDM build & run helper.
#
# Usage:
#   ./run.sh              build the fast app (LLVM, release_fast) and launch it
#   ./run.sh --build      build only (do not run)
#   ./run.sh --test       build with the test suite (TCC, debug_quick) and run it
#   ./run.sh --debug      quick development build (TCC, debug_quick)
#   ./run.sh --tcc        use the TCC backend instead of LLVM
#   ./run.sh --llvm       use the LLVM/Clang backend (the default)
#   ./run.sh --release    force release_fast (the default for the app)
#   ./run.sh --debug_quick | --debug_complete
#   ./run.sh --clean      remove build artifacts
#
# The app is built for speed by default: the LLVM backend at release_fast, which
# is roughly 6x faster per frame than the TCC debug build. The first LLVM build
# is slow, but the binary is reused until a source file changes. Use --debug for
# the fast-to-compile development build.
#
# Compiler discovery: CHEMICAL_ROOT wins when set; otherwise the historical
# relative layouts and this machine's checkout are tried.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

find_compiler() {
    local roots=()
    if [ -n "${CHEMICAL_ROOT:-}" ]; then roots+=("$CHEMICAL_ROOT"); fi
    roots+=("$HERE/../../../" "$HERE/../../../Chemical/chemical" "$HOME/work/Chemical/chemical" "/home/wakaztahir/work/Chemical/chemical")
    for root in "${roots[@]}"; do
        for dir in "$root/cmake-build-debug" "$root/out/build"; do
            if [ -x "$dir/TCCCompiler" ] || [ -x "$dir/TCCCompiler.exe" ]; then
                printf '%s' "$dir"
                return 0
            fi
        done
    done
    return 1
}

BACKEND="llvm"
MODE="release_fast"
ONLY_BUILD=false
TEST_MODE=false
CLEAN=false
OUT="bin/cdm"

for arg in "$@"; do
    case "$arg" in
        --llvm) BACKEND="llvm";;
        --tcc) BACKEND="tcc";;
        --build) ONLY_BUILD=true;;
        --test) TEST_MODE=true; BACKEND="tcc"; MODE="debug_quick"; OUT="bin/cdm-test";;
        --debug) BACKEND="tcc"; MODE="debug_quick"; OUT="bin/cdm-debug";;
        --release) MODE="release_fast";;
        --clean) CLEAN=true;;
        --debug_quick) MODE="debug_quick";;
        --debug_complete) MODE="debug_complete";;
        *) echo "run.sh: unknown option: $arg" >&2; exit 1;;
    esac
done

if [ "$CLEAN" = true ]; then
    rm -rf build bin
    echo "==> cleaned"
    exit 0
fi

# An explicit compiler wins (CI downloads a Chemical release package and
# points CHEMICAL_COMPILER at its binary). Otherwise discover a local build.
if [ -n "${CHEMICAL_COMPILER:-}" ]; then
    COMPILER="$CHEMICAL_COMPILER"
    BUILD_DIR="$(dirname "$CHEMICAL_COMPILER")"
else
    BUILD_DIR="$(find_compiler || true)"
    if [ -z "$BUILD_DIR" ]; then
        echo "run.sh: compiler not found (set CHEMICAL_ROOT to the chemical checkout)" >&2
        echo "        build the chemical compiler first: scripts/build.sh --tcc" >&2
        exit 1
    fi
    if [ "$BACKEND" = "llvm" ]; then
        COMPILER="$BUILD_DIR/Compiler"
    else
        COMPILER="$BUILD_DIR/TCCCompiler"
    fi
fi
if [ ! -x "$COMPILER" ]; then
    echo "run.sh: $COMPILER not found (build it with scripts/build.sh --$BACKEND)" >&2
    exit 1
fi

mkdir -p bin
STAMP="bin/.build-$(basename "$OUT")"
# The stamp includes the Chemical revision and compiler mtime: a library fix
# upstream must force a rebuild even when no cdm source changed.
CHEM_ROOT="$(dirname "$BUILD_DIR")"
CHEM_REV="$(git -C "$CHEM_ROOT" rev-parse --short HEAD 2>/dev/null || echo -)"
COMPILER_MTIME="$(stat -c %Y "$COMPILER" 2>/dev/null || echo -)"
WANT="$BACKEND $MODE $CHEM_REV $COMPILER_MTIME"

# Reuse the binary when nothing changed: same backend/mode stamp and no source
# newer than the output. Keeps the slow LLVM release build a one-time cost.
if [ -x "$OUT" ] && [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$WANT" ]; then
    if [ -z "$(find chemical.mod src cdmlib/src cdmlib/tests -type f -newer "$OUT" -print -quit 2>/dev/null)" ]; then
        echo "==> up to date: $OUT ($WANT)"
        if [ "$TEST_MODE" = true ]; then exec "./$OUT" --test; fi
        if [ "$ONLY_BUILD" = true ]; then exit 0; fi
        exec "./$OUT"
    fi
fi

echo "==> compiling chemicaldm ($BACKEND backend, mode=$MODE -> $OUT)"
if [ "$TEST_MODE" = true ]; then
    "$COMPILER" "chemical.mod" -o "$OUT" --mode "$MODE" --no-cache --test
else
    "$COMPILER" "chemical.mod" -o "$OUT" --mode "$MODE" --no-cache
fi
printf '%s' "$WANT" > "$STAMP"

if [ "$TEST_MODE" = true ]; then
    echo "==> running test suite"
    exec "./$OUT" --test
fi

if [ "$ONLY_BUILD" = true ]; then
    echo "==> built: $OUT"
    exit 0
fi

echo "==> launching chemicaldm"
exec "./$OUT"
