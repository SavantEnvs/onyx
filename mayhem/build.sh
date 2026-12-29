#!/usr/bin/env bash
#
# mayhem/build.sh — build this repo's fuzz harness(es). EDIT per repo.
#
# Runs inside the commit image (mayhem/Dockerfile) as `mayhem` in /mayhem. The base image
# (ghcr.io/savantenvs/base) already exports the build contract — use these, don't redefine:
#   CC, CXX             stock clang / clang++
#   LIB_FUZZING_ENGINE  -fsanitize=fuzzer   (link into each harness that has a LLVMFuzzer entry)
#   SANITIZER_FLAGS     -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer
#                       (ASan + UBSan, both set to HALT — so Mayhem catches memory AND UB defects)
#   DEBUG_FLAGS         -g -gdwarf-3   (DWARF debug info — always on for fuzz/standalone builds,
#                       independent of the sanitizer off-switch; DWARF version must be < 4)
#   RUST_DEBUG_FLAGS    -C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3
#                       (thread through RUSTFLAGS on every cargo-fuzz build)
#   GO_DEBUG_FLAGS      -gcflags=all=-N -l
#                       (thread through go build / go-fuzz-build so the linked ELF keeps symbols)
#   SRC                 /mayhem (the repo source)
#
# Contract: build EVERYTHING here — one runnable binary per fuzz harness, AND the project's test
# suite (so mayhem/test.sh only has to RUN it, never compile). Keep it ADDITIVE (build upstream as
# upstream documents; don't edit upstream files). IMPORTANT: build the PROJECT ITSELF with
# $SANITIZER_FLAGS and $DEBUG_FLAGS (not just the harness) so the fuzzed code is instrumented
# AND carries DWARF < 4 symbols — otherwise ASan/UBSan only see the harness, not the library
# you're trying to find bugs in, and backtraces won't resolve project source lines. Build the TEST
# suite with the project's NORMAL flags (a clean, independent build) so test.sh stays an honest
# functional oracle and won't false-fail on benign UB. Leave the test binary/runner where test.sh
# expects it.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' (empty) — it must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

# Build knobs come from the ENVIRONMENT (overridable), with sane defaults — no if-statements,
# just parameter-expansion fallbacks. Default sanitizers are the base's ASan+UBSan (halting); override
# per build via the Dockerfile's `--build-arg SANITIZER_FLAGS="..."`.
# NB: SANITIZER_FLAGS uses `=` (no colon) on purpose — `=` only fills when the var is UNSET, so an
# explicit EMPTY value (`--build-arg SANITIZER_FLAGS=`) is honored and builds with NO sanitizers
# (useful when you want the program's natural crash / full backtrace, not an ASan report). The other
# knobs use `:=` (default on empty too). MAYHEM_JOBS sets build parallelism (falls back to nproc).
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
# DEBUG_FLAGS carries DWARF debug info INDEPENDENTLY of the sanitizer off-switch (so an empty
# SANITIZER_FLAGS still yields DWARF symbols). DWARF MUST be < 4 (Mayhem triage can't read >=4); clang-19's
# plain `-g` emits DWARF-5, so `-gdwarf-3` is explicit. Apply $DEBUG_FLAGS to the fuzz/harness/standalone
# builds (NOT the test/oracle build). Rust/Go carry the same intent via their language flags below.
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${RUST_DEBUG_FLAGS:=-C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3}"
: "${GO_DEBUG_FLAGS:=-gcflags=all=-N -l}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
# COVERAGE_FLAGS: empty by default → no effect on the normal oracle build. Set it via the Dockerfile's
# `--build-arg COVERAGE_FLAGS="-fprofile-instr-generate -fcoverage-mapping"` to instrument the TEST
# build for source-coverage measurement (how much of the project the test suite actually exercises —
# a quality signal for the oracle; complements the anti-reward-hack sabotage check). APPEND it to the
# test build's compile+link flags in step 3 (NOT the fuzz build); after `test.sh` runs, merge with
# `llvm-profdata` and report with `llvm-cov`. Empty value is honored (`=`, not `:=`).
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS RUST_DEBUG_FLAGS GO_DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

ARCH="$(uname | tr '[:upper:]' '[:lower:]')_$(uname -m)"
DYN="$SRC/shared/lib/$ARCH/lib"
B="$SRC/mayhem/build-fuzz"
mkdir -p "$B"

# 1) Project itself, sanitized. -fsanitize=fuzzer-no-link adds SanCov edge counters to the project
#    objects so Mayhem sees coverage in the compiler/VM, not just in the harness.
COV=""
case "$LIB_FUZZING_ENGINE" in *fuzzer*) COV="-fsanitize=fuzzer-no-link" ;; esac
DEFS="-DENABLE_DEBUG_INFO -DONYX_RUNTIME_LIBRARY=ovmwasm -DONYX_USE_OVM -DUSE_DYNCALL"
# Relaxed UBSan checks (project objects only), both fire on every ordinary compile and would abort every input:
#  - pointer-overflow: bh_arr_each() on an empty (NULL) array, e.g. context->extensions in
#    compiler/src/extensions.c:434, does `NULL + 0`.
#  - alignment: the compiler's bump/arena allocators hand out byte-aligned memory that bh_arr_new()
#    (shared/include/bh.h:2915) then reads as a `bh__arr` header (benign on x86).
# ASan and every other UBSan check stay halting.
RELAX="-fno-sanitize=pointer-overflow,alignment"
CF="-O1 $SANITIZER_FLAGS $RELAX $COV $DEBUG_FLAGS -fno-stack-protector -w -fPIC $DEFS"
INC="-I$SRC/compiler/include -I$SRC/shared/include -I$SRC/shared/include/dyncall -I$SRC/interpreter/include -I$SRC/interpreter/src/jit"

rm -f "$B"/*.o "$B"/*.a
srcs=""
for u in library_main astnodes builtins checker clone doc entities errors lex parser types utils wasm_emit wasm_obj wasm_obj_write extensions pb compilation_data; do
  srcs="$srcs compiler/src/$u.c"
done
for u in embedding wasm_runtime native_library; do srcs="$srcs execution/src/$u.c"; done
srcs="$srcs interpreter/src/ovmwasm.c $(ls interpreter/src/vm/*.c interpreter/src/wasm/*.c interpreter/src/debug/*.c interpreter/src/jit/*.c | tr '\n' ' ')"
printf '%s\n' $srcs | xargs -P "$MAYHEM_JOBS" -I{} sh -c '
  f={}; o="'"$B"'/$(echo "$f" | tr / _).o"
  '"$CC"' '"$CF"' '"$INC"' -c "$f" -o "$o"' 

$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/lsan_off.cc -x c++ -o "$B/lsan_off.o" 2>/dev/null \
  || $CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/lsan_off.cc -o "$B/lsan_off.o"
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$B/standalone_main.o"

# Like upstream, the interpreter is an archive linked after the compiler objects (both embed stb_ds).
ar crs "$B/libovmwasm.a" "$B"/interpreter_*.o
rm -f "$B"/interpreter_*.o

# fuzz_compile_nocore maps this as `core`: a self-contained builtin.onyx plus upstream's runtime build options.
rm -rf "$B/core-stub"; mkdir -p "$B/core-stub/runtime"
cp mayhem/core-stub/*.onyx "$B/core-stub/"
cp core/runtime/build_opts.onyx "$B/core-stub/runtime/"

# 2) Harnesses, each linked as fuzzer and as standalone reproducer.
LIBS="$DYN/libdyncall_s.a $DYN/libdyncallback_s.a -lpthread -ldl -lm"
for h in fuzz_parse fuzz_overlay fuzz_compile_nocore fuzz_wasm; do
  $CC $CF $INC -c "mayhem/harnesses/$h.c" -o "$B/$h.o"
  $CC $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE "$B/$h.o" "$B"/{compiler,execution}_*.o "$B/lsan_off.o" "$B/libovmwasm.a" $LIBS -o "/mayhem/$h"
  $CC $SANITIZER_FLAGS $DEBUG_FLAGS "$B/$h.o" "$B/standalone_main.o" "$B"/{compiler,execution}_*.o "$B/lsan_off.o" "$B/libovmwasm.a" $LIBS -o "/mayhem/$h-standalone"
done

# 3) Test build: the upstream CLI + runtime with the project's NORMAL flags (clang, -O3, no sanitizers),
#    laid out as an ONYX_PATH install under mayhem/build-test for test.sh.
(
  . ./settings.sh
  export ONYX_CC=clang
  (cd interpreter && ./build.sh) >/dev/null
  (cd compiler && ./build.sh) >/dev/null
  (cd runtime && ./build.sh) >/dev/null
)
T="$SRC/mayhem/build-test"
rm -rf "$T"; mkdir -p "$T/lib"
ln -s "$SRC/core" "$T/core"
cp compiler/onyx "$T/onyx"
cp compiler/libonyx.so compiler/onyx_autocompiler.so runtime/onyx_runtime.so "$T/lib/"
