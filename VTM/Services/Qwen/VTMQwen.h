#ifndef VTM_QWEN_H
#define VTM_QWEN_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct VTMQwen VTMQwen;

// Each session is used on one serial queue.
VTMQwen *vtm_qwen_open(const char *path, bool prefer_metal);
void vtm_qwen_close(VTMQwen *session);

// Returns the UTF-8 byte count, or a negative error code.
// -1 input budget, -2 inference error, -3 generation limit, -4 output buffer.
int32_t vtm_qwen_generate(VTMQwen *session, const char *prompt, char *output, size_t capacity,
                          int32_t output_limit);

#endif
