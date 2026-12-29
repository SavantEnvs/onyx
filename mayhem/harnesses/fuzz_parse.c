// Onyx lexer + parser: inject the input as source and pump with PARSE_ONLY.
#include <stddef.h>
#include <stdint.h>
#include "onyx.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    onyx_context_t *ctx = onyx_context_create();
    onyx_set_option_int(ctx, ONYX_OPTION_PARSE_ONLY, 1);
    onyx_set_option_int(ctx, ONYX_OPTION_DISABLE_CORE, 1);
    onyx_inject_code(ctx, (uint8_t *) data, (int32_t) size);
    while (onyx_pump(ctx) == ONYX_PUMP_CONTINUE) {}
    onyx_context_free(ctx);
    return 0;
}
