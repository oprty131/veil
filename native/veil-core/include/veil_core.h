#ifndef VEIL_CORE_H
#define VEIL_CORE_H

#ifdef __cplusplus
extern "C" {
#endif

#include <stdint.h>

typedef void (*veil_event_cb)(void *context, const char *json);

void *veil_core_create(const char *app_dir, veil_event_cb callback, void *context);
char *veil_core_command(void *core, const char *request);
void veil_core_free_string(char *value);
void veil_core_destroy(void *core);

#ifdef __cplusplus
}
#endif

#endif
