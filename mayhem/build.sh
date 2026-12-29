#!/usr/bin/env bash
#
# mayhem/build.sh — build this repo's go-fuzz harness(es) as sanitized libFuzzer
# binaries (OSS-Fuzz Go path: go-fuzz-build -libfuzzer + clang link). EDIT per repo.
#
# Runs inside the commit image (GO mayhem/Dockerfile) as `mayhem` in /mayhem.
# GOROOT/GOPATH/GOMODCACHE are pinned by the Dockerfile ENV (under /opt/toolchains —
# absolute, $HOME-independent).
#
# AIR-GAPPED CONTRACT (SPEC §6.5): the PATCH tier re-runs THIS script OFFLINE.
#   - This FIRST build (in CI, online) populates the module cache under $GOMODCACHE.
#   - The module cache doubles as a FILE PROXY at $GOMODCACHE/cache/download. We set
#     GOPROXY to that file proxy FIRST, network LAST: the offline re-run resolves
#     entirely from the cache, and the network fallback only fills cache-misses on
#     this first online build. -mod=mod lets go-fuzz-build's `go get` of go-fuzz-dep
#     update go.mod from the cache. (GOPROXY=off is NOT enough — it blocks reading
#     the version list from the cache, which `go get` needs.)
#   - For a FULLY self-contained tree instead: `go mod vendor` and build -mod=vendor.
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
# OSS-Fuzz Go path is ASan-only for the libFuzzer link (keep ASan regardless of base default).
: "${SANITIZER_FLAGS=-fsanitize=address}"
: "${MAYHEM_JOBS:=$(nproc)}"
export CC CXX LIB_FUZZING_ENGINE SANITIZER_FLAGS MAYHEM_JOBS
# DWARF < 4 (SPEC §6.2 item 10); .
: "${GO_DEBUG_FLAGS:=-g -gdwarf-3}"

# Resolve modules offline-first from the in-image cache; network only as a fallback.
# $(go env GOMODCACHE) reads the pinned ENV, so it is correct under ANY $HOME.
export GOFLAGS="${GOFLAGS:--mod=mod}"
export GOPROXY="${GOPROXY:-file://$(go env GOMODCACHE)/cache/download,https://proxy.golang.org,direct}"

cd "$SRC"
go version

# The harness is its own module (mayhem/fuzz, replace => ../..) so upstream's go.mod is untouched.
# go-fuzz-build needs go-fuzz-dep on that module's graph; with -mod=mod + the file-proxy GOPROXY
# this resolves from the cache offline (no-op if already present).
(cd "$SRC/mayhem/fuzz" && go get github.com/dvyukov/go-fuzz/go-fuzz-dep)

# EDIT: the package dir holding the legacy `func Fuzz(data []byte) int` harness, and
# the output binary name (preserve the old Mayhemfile `target:` for corpus continuity).
HARNESS_DIR="mayhem/fuzz"
TARGET="cmd_execute"

mkdir -p "$SRC/mayhem-build"

# No go_runtime_ready.c shim: the pinned go-fuzz-build already exports LLVMFuzzerInitialize in its
# archive (cgo wrapper that waits for the Go runtime); linking the template shim too is a duplicate symbol.
# A DWARF-3 anchor unit is linked first instead (Go's own units are DWARF 4+; see dwarf3_first.c).
SHIM_O="$SRC/mayhem-build/dwarf3_first.o"
LSAN_O="$SRC/mayhem-build/lsan_off.o"
$CXX $SANITIZER_FLAGS $GO_DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$LSAN_O"
$CC $GO_DEBUG_FLAGS -c "$SRC/mayhem/dwarf3_first.c" -o "$SHIM_O"

echo "=== building $TARGET (go-fuzz-build -libfuzzer) ==="
(
  cd "$SRC/$HARNESS_DIR"
  go-fuzz-build -libfuzzer -o "$SRC/mayhem-build/$TARGET.a"
)
# Link the shim + go-fuzz archive into a libFuzzer binary with clang (ASan).
$CXX $SANITIZER_FLAGS $LIB_FUZZING_ENGINE $GO_DEBUG_FLAGS "$SHIM_O" "$LSAN_O" \
    "$SRC/mayhem-build/$TARGET.a" -o "/mayhem/$TARGET"
# No `grep -q`: under pipefail nm would die of SIGPIPE.
nm "/mayhem/$TARGET" | grep ' T LLVMFuzzerInitialize$' >/dev/null \
  || { echo "build.sh: LLVMFuzzerInitialize init-ordering shim missing from /mayhem/$TARGET" >&2; exit 1; }
echo "built /mayhem/$TARGET"

# Project's own test suite, built with NORMAL flags (no sanitizer) from upstream's vendor/ dir
# (offline by construction); mayhem/test.sh only RUNS the binary.
(cd "$SRC" && GOFLAGS=-mod=vendor go test -c -o "$SRC/mayhem-build/cmd.test" .)
echo "build.sh complete"
