// Loopback protocol transport; audio commands are implemented by the server.
// Handler takes ownership of no input and must return an owned JSON object.
#pragma once
#include <stdint.h>
#include "../third_party/cjson/cJSON.h"

typedef struct WinControl WinControl;
typedef struct { const char *json; uint32_t length; } WinEventBody;
typedef cJSON *(*WinControlHandler)(const char *command, const cJSON *message, void *context);
typedef double (*WinControlClock)(void *context);
typedef enum { WIN_CONTROL_RUNNING, WIN_CONTROL_HEARTBEAT_EXPIRED, WIN_CONTROL_PARENT_EXITED, WIN_CONTROL_PARENT_ERROR } WinControlState;

// client_port is the caller's pre-bound 127.0.0.1 UDP socket. parent_pid 0/1
// disables parent liveness checking. clock can be NULL to use QPC seconds.
WinControl *win_control_open(uint16_t client_port, const char *token, uint32_t parent_pid,
                             WinControlHandler handler, void *handler_context,
                             WinControlClock clock, void *clock_context, int32_t *error);
uint16_t win_control_port(const WinControl *control);
// Polls at most one datagram: 0 empty/rejected, 1 handled, negative HRESULT error.
int32_t win_control_poll(WinControl *control);
// Sends a JSON object with the session token added; does not mutate event.
int32_t win_control_send_event(WinControl *control, const cJSON *event);
// Also exposes the untagged JSON until the next event send on this control.
// The body can be available on a network error, but is empty if it cannot be encoded.
int32_t win_control_send_with_body(WinControl *control, const cJSON *event, WinEventBody *body);
WinControlState win_control_state(const WinControl *control);
void win_control_close(WinControl *control);
