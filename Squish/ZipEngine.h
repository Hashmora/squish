#ifndef SQUISH_ZIP_ENGINE_H
#define SQUISH_ZIP_ENGINE_H
#include <stdint.h>
#include <stddef.h>
// Called by the coordinator thread; return zero to cancel. total==0 means scan.
typedef int (*sq_memory_pressure)(void *); // 0: normal, 1: warning, 2: critical
typedef struct {
    uint32_t peak_workers, created_workers;
    uint64_t peak_reserved_bytes, normal_budget_bytes;
    uint64_t deflate_jobs, store_jobs, inline_jobs;
    uint64_t admitted_at_pressure[3], peak_reserved_at_pressure[3];
} sq_metrics;
typedef int (*sq_progress)(void *, uint64_t processed, uint64_t total);
int sq_archive(const char *output, const char *const *paths, int count,
               int requested_workers, int fast, sq_progress progress,
               void *context, char *error, size_t error_cap);
int sq_archive_adaptive(const char *output, const char *const *paths, int count,
               int requested_workers, int fast, sq_progress progress,
               sq_memory_pressure pressure, void *context, sq_metrics *metrics,
               char *error, size_t error_cap);
#endif
