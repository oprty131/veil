#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "veil_core.h"

static void on_event(void *ctx, const char *json) {
    (void)ctx;
    printf("EVENT %s\n", json);
}

int main(void) {
    void *core = veil_core_create("/tmp/veil-abi-test", on_event, NULL);
    if (!core) { fprintf(stderr, "core create failed\n"); return 1; }
    const char *login = "{\"id\":\"1\",\"cmd\":\"auth.login\",\"args\":{\"baseUrl\":\"https://8080-agqv2zoicohhkuiewqaxqlarxq.instabox.tech\",\"username\":\"ui_alice_0cq9\",\"password\":\"password-123\",\"device\":{\"id\":\"6d0c53c1-1e79-4cc5-9c6f-9f8f5f4f6a10\",\"name\":\"C ABI test\",\"platform\":\"unknown\"}}}";
    char *reply = veil_core_command(core, login);
    if (!reply) { fprintf(stderr, "command failed\n"); return 1; }
    printf("REPLY %.240s\n", reply);
    veil_core_free_string(reply);
    const char *ping = "{\"id\":\"2\",\"cmd\":\"app.ping\",\"args\":{}}";
    reply = veil_core_command(core, ping);
    printf("PING %s\n", reply);
    veil_core_free_string(reply);
    veil_core_destroy(core);
    return 0;
}
