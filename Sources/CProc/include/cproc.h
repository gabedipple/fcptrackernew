#ifndef CPROC_H
#define CPROC_H
#include <stddef.h>

/// Writes the paths of every regular file the process `pid` has open into `out`,
/// separated by newlines. Returns the number of bytes written.
size_t cproc_open_paths(int pid, char *out, size_t outsize);

#endif
