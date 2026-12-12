// Native half operands with FP32 output. Descriptor layout follows the SDK BNNS headers.
#include <Accelerate/Accelerate.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>

#if defined(__x86_64__)
// One contiguous weight tile, with no internal worker fan-out.
int si_half_widen(const uint16_t *source, float *destination, size_t count) {
    vImage_Buffer input = { (void *)source, 1, count, count * sizeof(*source) };
    vImage_Buffer output = { destination, 1, count, count * sizeof(*destination) };
    return vImageConvert_Planar16FtoPlanarF(&input, &output, kvImageDoNotTile) == kvImageNoError;
}
#else
struct HalfContext {
    __fp16 *input;
    size_t input_capacity;
    void *workspace;
    size_t workspace_capacity;
};

int si_half_pack(const float *source, uint16_t *destination, size_t count) {
    __fp16 *half = (__fp16 *)destination;
    unsigned invalid = 0;
    for (size_t i = 0; i < count; i++) {
        half[i] = source[i];
        invalid |= !isfinite((float)half[i]);
    }
    return invalid ? -1 : 0;
}

void *si_half_context_create(void) {
    return calloc(1, sizeof(struct HalfContext));
}

void si_half_context_destroy(void *pointer) {
    struct HalfContext *context = pointer;
    if (!context) return;
    free(context->input);
    free(context->workspace);
    free(context);
}

// The direct CPU API is available on macOS 14. Its newer BNNSGraph replacement
// has a different graph lifecycle; keep this SDK-checked bridge narrowly scoped.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
int si_half_multiply(void *pointer, size_t m, size_t n, size_t k,
                     const float *input, const uint16_t *weights, float *output) {
    struct HalfContext *context = pointer;
    if (!context) return -1;
    size_t count = m * k;
    if (context->input_capacity < count) {
        void *next = realloc(context->input, count * sizeof(__fp16));
        if (!next) return -1;
        context->input = next;
        context->input_capacity = count;
    }
    if (si_half_pack(input, (uint16_t *)context->input, count)) return -1;
    BNNSNDArrayDescriptor a = {
        .layout = BNNSDataLayoutRowMajorMatrix, .size = {k, m},
        .data = context->input, .data_type = BNNSDataTypeFloat16,
    };
    BNNSNDArrayDescriptor b = {
        .layout = BNNSDataLayoutRowMajorMatrix, .size = {k, n},
        .data = (void *)weights, .data_type = BNNSDataTypeFloat16,
    };
    BNNSNDArrayDescriptor c = {
        .layout = BNNSDataLayoutRowMajorMatrix, .size = {n, m},
        .data = output, .data_type = BNNSDataTypeFloat32,
    };
    BNNSFilterParameters parameters = {0};
    parameters.n_threads = 1;
    ssize_t size = BNNSMatMulWorkspaceSize(false, true, 1, &a, &b, &c, &parameters);
    if (size < 0) return -1;
    if (context->workspace_capacity < (size_t)size) {
        void *next = realloc(context->workspace, (size_t)size);
        if (!next) return -1;
        context->workspace = next;
        context->workspace_capacity = (size_t)size;
    }
    return BNNSMatMul(false, true, 1, &a, &b, &c, context->workspace, &parameters);
}
#pragma clang diagnostic pop
#endif
