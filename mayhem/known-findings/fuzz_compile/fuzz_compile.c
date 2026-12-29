// Full compile (checker, polymorphism, entities, clone, wasm emit) of the input as a program,
// with the real `core` library mapped in, then serialise the produced wasm.
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include "onyx.h"

static char core_dir[4096];

int LLVMFuzzerInitialize(int *argc, char ***argv) {
    const char *root = getenv("ONYX_PATH");
    snprintf(core_dir, sizeof core_dir, "%s/core", root && *root ? root : "/mayhem");
    return 0;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    onyx_context_t *ctx = onyx_context_create();
    onyx_set_option_int(ctx, ONYX_OPTION_PLATFORM, ONYX_PLATFORM_ONYX);
    onyx_add_mapped_dir(ctx, "core", -1, core_dir, -1);
    onyx_inject_code(ctx, (uint8_t *) data, (int32_t) size);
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
