// WebAssembly binary decoder + OVM bytecode compiler + interpreter: load the input as a
// module and, when it loads, initialize and run it with all I/O discarded.
#include <stdint.h>
#include <stddef.h>
#include "onyx_execution.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    onyx_run_options_t opts;
    onyx_run_options_init(&opts);
    opts.jit = 0;
    opts.in = ONYX_IO_DISCARD;
    opts.out = ONYX_IO_DISCARD;
    opts.err = ONYX_IO_DISCARD;
    onyx_vm_t *vm = onyx_vm_create(&opts);
    if (!vm) return 0;
    if (onyx_vm_load(vm, data, (uint32_t) size) == ONYX_RUN_OK) {
        onyx_run_result_t res = {0};
        if (onyx_vm_initialize(vm, &res) == ONYX_RUN_OK) {
            onyx_run_result_free(&res);
            onyx_run_result_t res2 = {0};
            onyx_vm_run(vm, &res2);
            onyx_run_result_free(&res2);
        } else {
            onyx_run_result_free(&res);
        }
    }
    onyx_vm_destroy(vm);
    return 0;
}
