#include <regex.h>
// glibc's regex_t has bit fields and is opaque to Zig's C importer.
enum { amem_regex_size = sizeof(regex_t), amem_regex_align = _Alignof(regex_t) };
