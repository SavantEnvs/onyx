// File loading path: the input is overlaid as an in-memory file `a.onyx` and included
// by name (the #load / #include_dir / path-handling code), parse only.
#include <stddef.h>
#include <stdint.h>
#include "onyx.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    onyx_context_t *ctx = onyx_context_create();
    onyx_set_option_int(ctx, ONYX_OPTION_PARSE_ONLY, 1);
    onyx_set_option_int(ctx, ONYX_OPTION_DISABLE_CORE, 1);
    onyx_overlay_file(ctx, "a.onyx", -1, (uint8_t *) data, (int32_t) size);
    onyx_include_file(ctx, "a.onyx", -1);
    while (onyx_pump(ctx) == ONYX_PUMP_CONTINUE) {}
    onyx_context_free(ctx);
    return 0;
}
