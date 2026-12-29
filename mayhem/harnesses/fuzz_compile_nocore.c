// Full compile of the input with core disabled (checker, polymorphism, entities, clone, wasm emit).
//
// A real caller that disables core (ONYX_OPTION_DISABLE_CORE, the CLI's --no-core) adds its source with
// onyx_include_file, a normal `#load` (library_main.c), and the compiler still loads `core:builtin` and
// `core:runtime/build_opts` from the mapped `core` directory (prime_pump). Real core/builtin.onyx
// imports the rest of core, which is not loaded, so we map a core directory holding a self-contained
// builtin.onyx (mayhem/core-stub, plus upstream's own build_opts.onyx, assembled by build.sh). The builtins the
// checker needs (any, str, Optional, ...) are then present for every input.
// The input is served as an overlay of `fuzz_input.onyx` (no disk I/O) and loaded with onyx_include_file.
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include "onyx.h"


static char core_dir[4096];

int LLVMFuzzerInitialize(int *argc, char ***argv) {
    const char *root = getenv("SRC");
    snprintf(core_dir, sizeof core_dir, "%s/mayhem/build-fuzz/core-stub", root && *root ? root : "/mayhem");
    return 0;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    onyx_context_t *ctx = onyx_context_create();
    onyx_set_option_int(ctx, ONYX_OPTION_DISABLE_CORE, 1);
    onyx_add_mapped_dir(ctx, "core", -1, core_dir, -1);
    onyx_overlay_file(ctx, "fuzz_input.onyx", -1, (uint8_t *) data, (int32_t) size);
    onyx_include_file(ctx, "fuzz_input.onyx", -1);
    onyx_pump_t r;
    while ((r = onyx_pump(ctx)) == ONYX_PUMP_CONTINUE) {}
    if (r == ONYX_PUMP_DONE) {
        int32_t len = onyx_output_length(ctx, ONYX_OUTPUT_TYPE_WASM);
        if (len > 0) {
            void *buf = malloc(len);
            onyx_output_write(ctx, ONYX_OUTPUT_TYPE_WASM, buf);
            free(buf);
        }
    }
    onyx_context_free(ctx);
    return 0;
}
