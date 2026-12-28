#ifndef SQUISH_ZIP_ENGINE_H
#define SQUISH_ZIP_ENGINE_H
#include <stdint.h>
#include <stddef.h>
// Called by the coordinator thread; return zero to cancel. total==0 means scan.
typedef int (*sq_progress)(void *, uint64_t processed, uint64_t total);
int sq_archive(const char *output, const char *const *paths, int count,
               int requested_workers, int fast, sq_progress progress,
               void *context, char *error, size_t error_cap);
#endif
