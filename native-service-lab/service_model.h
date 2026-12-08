#ifndef SWAPFIX_SERVICE_MODEL_H
#define SWAPFIX_SERVICE_MODEL_H
#include <stddef.h>
typedef enum {
    MODEL_BAD_EVENT, MODEL_VALID, MODEL_CHANGED, MODEL_INVALID, MODEL_MISSING, MODEL_STOP
} ModelEvent;
typedef ModelEvent (*ModelClassifier)(const char *, size_t);
typedef int (*ModelStatusSink)(const char *, size_t);
/* Host test runner: bounded input and sample count, no real device access. */
int service_model_run(size_t max_line, ModelClassifier classify, ModelStatusSink sink);
#endif
