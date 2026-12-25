#ifndef ORT_BRIDGE_H
#define ORT_BRIDGE_H
#include <stdint.h>

/// Тонкая обёртка над ONNX Runtime: открыть модель, посчитать, закрыть.
typedef struct {
    const char *name;
    int32_t kind; // 0: int64, 1: float, 2: bool
    const void *data;
    int64_t dims[3];
    int32_t rank;
} TVInput;

void *tv_open(const char *path, int32_t threads);
/// Возвращает 0 при успехе. Первый выход копируется в out, память освобождает tv_free.
int32_t tv_run(void *model, const TVInput *inputs, int32_t count, float **out, int64_t *size, int64_t *dims);
void tv_free(float *data);
void tv_close(void *model);
#endif
