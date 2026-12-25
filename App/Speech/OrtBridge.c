#include "OrtBridge.h"
#include <stdlib.h>
#include <string.h>
#if __has_include(<onnxruntime/onnxruntime_c_api.h>)
#include <onnxruntime/onnxruntime_c_api.h>
#else
#include <onnxruntime_c_api.h>
#endif

typedef struct { OrtSession *session; char *output; } Model;

static const OrtApi *api(void) {
    static const OrtApi *a;
    if (!a) a = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    return a;
}

static int bad(OrtStatus *s) {
    if (!s) return 0;
    api()->ReleaseStatus(s);
    return 1;
}

static OrtEnv *env(void) {
    static OrtEnv *e;
    if (!e && bad(api()->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "tembr", &e))) e = NULL;
    return e;
}

void *tv_open(const char *path, int32_t threads) {
    if (!api() || !env()) return NULL;
    OrtSessionOptions *o = NULL;
    if (bad(api()->CreateSessionOptions(&o))) return NULL;
    int failed = bad(api()->SetIntraOpNumThreads(o, threads));
    failed |= bad(api()->SetSessionGraphOptimizationLevel(o, ORT_ENABLE_ALL));
    Model *m = calloc(1, sizeof(Model));
    failed = failed || !m || bad(api()->CreateSession(env(), path, o, &m->session));
    api()->ReleaseSessionOptions(o);
    OrtAllocator *al = NULL;
    char *name = NULL;
    if (!failed) failed = bad(api()->GetAllocatorWithDefaultOptions(&al)) || bad(api()->SessionGetOutputName(m->session, 0, al, &name));
    if (failed) { tv_close(m); return NULL; }
    m->output = strdup(name);
    bad(api()->AllocatorFree(al, name));
    return m;
}

int32_t tv_run(void *model, const TVInput *in, int32_t count, float **out, int64_t *size, int64_t *dims) {
    static const ONNXTensorElementDataType kinds[] = {ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, ONNX_TENSOR_ELEMENT_DATA_TYPE_BOOL};
    static const size_t widths[] = {8, 4, 1};
    Model *m = model;
    OrtValue *values[12] = {0}, *result = NULL;
    const char *names[12];
    OrtMemoryInfo *info = NULL;
    OrtTensorTypeAndShapeInfo *shape = NULL;
    int32_t code = 1;
    *out = NULL;
    if (!m || count > 12 || bad(api()->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &info))) return 1;
    for (int32_t i = 0; i < count; i++) {
        size_t n = widths[in[i].kind];
        for (int32_t k = 0; k < in[i].rank; k++) n *= (size_t)in[i].dims[k];
        names[i] = in[i].name;
        if (bad(api()->CreateTensorWithDataAsOrtValue(info, (void *)in[i].data, n, in[i].dims, (size_t)in[i].rank, kinds[in[i].kind], &values[i]))) goto done;
    }
    const char *outputs[1] = {m->output};
    if (bad(api()->Run(m->session, NULL, names, (const OrtValue *const *)values, (size_t)count, outputs, 1, &result))) goto done;
    size_t total = 0, rank = 0;
    float *data = NULL;
    if (bad(api()->GetTensorTypeAndShape(result, &shape)) || bad(api()->GetTensorShapeElementCount(shape, &total)) || bad(api()->GetDimensionsCount(shape, &rank))) goto done;
    if (rank > 4 || bad(api()->GetDimensions(shape, dims, rank)) || bad(api()->GetTensorMutableData(result, (void **)&data))) goto done;
    *out = malloc(total * sizeof(float) + 1);
    if (!*out) goto done;
    memcpy(*out, data, total * sizeof(float));
    *size = (int64_t)total;
    code = 0;
done:
    if (shape) api()->ReleaseTensorTypeAndShapeInfo(shape);
    if (result) api()->ReleaseValue(result);
    for (int32_t i = 0; i < count; i++) if (values[i]) api()->ReleaseValue(values[i]);
    api()->ReleaseMemoryInfo(info);
    return code;
}

void tv_free(float *data) { free(data); }

void tv_close(void *model) {
    Model *m = model;
    if (!m) return;
    if (m->session) api()->ReleaseSession(m->session);
    free(m->output);
    free(m);
}
