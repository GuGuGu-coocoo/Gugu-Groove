#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "control_transport.h"

enum { MAX_DATAGRAM = 60000, MAX_REPLIES = 32 };
typedef struct { int64_t id; char *body; } CachedReply;
struct WinControl {
    SOCKET socket;
    struct sockaddr_in destination;
    HANDLE parent;
    char token[129];
    char *token_object;
    size_t token_suffix_length;
    // cJSON needs five spare bytes for an exact-sized print buffer.
    char event_body[MAX_DATAGRAM + 5];
    WinControlHandler handler;
    void *handler_context;
    WinControlClock clock;
    void *clock_context;
    double last_activity;
    CachedReply replies[MAX_REPLIES];
};
static double qpc_seconds(void *unused) {
    (void)unused; LARGE_INTEGER now, frequency;
    if (!QueryPerformanceCounter(&now) || !QueryPerformanceFrequency(&frequency) || !frequency.QuadPart) return NAN;
    return (double)now.QuadPart / (double)frequency.QuadPart;
}
static int32_t error_code(DWORD code) { return HRESULT_FROM_WIN32(code ? code : ERROR_GEN_FAILURE); }
WinControl *win_control_open(uint16_t client_port, const char *token, uint32_t parent_pid,
                             WinControlHandler handler, void *handler_context,
                             WinControlClock clock, void *clock_context, int32_t *error) {
    if (error) *error = E_INVALIDARG;
    if (!error || !client_port || !token || !handler) return NULL;
    size_t token_len = strlen(token);
    if (token_len < 16 || token_len > 128) return NULL;
    WSADATA data;
    int result = WSAStartup(MAKEWORD(2, 2), &data);
    if (result) { *error = error_code(result); return NULL; }
    WinControl *c = calloc(1, sizeof(*c));
    if (!c) { WSACleanup(); *error = E_OUTOFMEMORY; return NULL; }
    c->socket = INVALID_SOCKET; c->handler = handler; c->handler_context = handler_context;
    c->clock = clock ? clock : qpc_seconds; c->clock_context = clock_context;
    memcpy(c->token, token, token_len + 1);
    cJSON *identity = cJSON_CreateObject();
    if (identity && cJSON_AddStringToObject(identity, "token", c->token))
        c->token_object = cJSON_PrintUnformatted(identity);
    cJSON_Delete(identity);
    if (!c->token_object) { *error = E_OUTOFMEMORY; win_control_close(c); return NULL; }
    c->token_suffix_length = strlen(c->token_object + 1);
    c->last_activity = c->clock(c->clock_context);
    if (!isfinite(c->last_activity)) { *error = E_FAIL; win_control_close(c); return NULL; }
    if (parent_pid > 1) {
        c->parent = OpenProcess(SYNCHRONIZE, FALSE, parent_pid);
        if (!c->parent) { *error = error_code(GetLastError()); win_control_close(c); return NULL; }
    }
    c->socket = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (c->socket == INVALID_SOCKET) { *error = error_code(WSAGetLastError()); win_control_close(c); return NULL; }
    struct sockaddr_in local = {0}; local.sin_family = AF_INET;
    local.sin_addr.s_addr = htonl(INADDR_LOOPBACK); local.sin_port = 0;
    if (bind(c->socket, (struct sockaddr *)&local, sizeof(local)) == SOCKET_ERROR) {
        *error = error_code(WSAGetLastError()); win_control_close(c); return NULL;
    }
    u_long nonblocking = 1; int send_buffer = 262144, recv_buffer = 1048576;
    if (ioctlsocket(c->socket, FIONBIO, &nonblocking) == SOCKET_ERROR ||
        setsockopt(c->socket, SOL_SOCKET, SO_SNDBUF, (const char *)&send_buffer, sizeof(send_buffer)) == SOCKET_ERROR ||
        setsockopt(c->socket, SOL_SOCKET, SO_RCVBUF, (const char *)&recv_buffer, sizeof(recv_buffer)) == SOCKET_ERROR) {
        *error = error_code(WSAGetLastError()); win_control_close(c); return NULL;
    }
    c->destination.sin_family = AF_INET; c->destination.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    c->destination.sin_port = htons(client_port); *error = 0; return c;
}
uint16_t win_control_port(const WinControl *c) {
    if (!c) return 0;
    struct sockaddr_in local = {0}; int length = sizeof(local);
    return getsockname(c->socket, (struct sockaddr *)&local, &length) == 0 ? ntohs(local.sin_port) : 0;
}
static int32_t send_packet(WinControl *c, const char *data, size_t length) {
    if (length >= MAX_DATAGRAM) return error_code(WSAEMSGSIZE);
    int result = sendto(c->socket, data, (int)length, 0, (const struct sockaddr *)&c->destination, sizeof(c->destination));
    return result == (int)length ? 0 : error_code(result == SOCKET_ERROR ? WSAGetLastError() : ERROR_WRITE_FAULT);
}
static int32_t send_bytes(WinControl *c, const char *data) {
    return send_packet(c, data, strlen(data));
}
static char *encode_reply(WinControl *c, cJSON *object, int64_t request_id) {
    if (!cJSON_IsObject(object) || cJSON_GetObjectItemCaseSensitive(object, "token") ||
        cJSON_GetObjectItemCaseSensitive(object, "request_id")) return NULL;
    if (!cJSON_AddStringToObject(object, "token", c->token) ||
        !cJSON_AddNumberToObject(object, "request_id", (double)request_id)) return NULL;
    char *encoded = cJSON_PrintUnformatted(object);
    if (encoded && strlen(encoded) >= MAX_DATAGRAM) { cJSON_free(encoded); return NULL; }
    return encoded;
}
int32_t win_control_send_with_body(WinControl *c, const cJSON *event, WinEventBody *saved) {
    if (saved) *saved = (WinEventBody){0};
    if (!c || !cJSON_IsObject(event) || cJSON_GetObjectItemCaseSensitive(event, "token")) return E_INVALIDARG;
    // The same event may still go to the recording sidecar. Serialize its
    // borrowed tree without rebuilding it or adding transport fields to it.
    cJSON object = *event;
    char *body = c->event_body;
    if (!cJSON_PrintPreallocated(&object, body, sizeof(c->event_body), 0)) return E_INVALIDARG;
    size_t body_length = strlen(body);
    if (saved) *saved = (WinEventBody){body, (uint32_t)body_length};
    size_t append_at = body_length - 1; // Replace the object's closing brace.
    size_t length = append_at + (object.child != NULL) + c->token_suffix_length;
    if (length >= MAX_DATAGRAM) return E_INVALIDARG;
    if (object.child) body[append_at++] = ',';
    memcpy(body + append_at, c->token_object + 1, c->token_suffix_length + 1);
    int32_t result = send_packet(c, body, length);
    if (saved) {
        body[body_length - 1] = '}';
        body[body_length] = '\0';
    }
    return result;
}
int32_t win_control_send_event(WinControl *c, const cJSON *event) {
    return win_control_send_with_body(c, event, NULL);
}
int32_t win_control_poll(WinControl *c) {
    if (!c) return E_INVALIDARG;
    char bytes[MAX_DATAGRAM + 1]; struct sockaddr_in source = {0}; int source_size = sizeof(source);
    int count = recvfrom(c->socket, bytes, MAX_DATAGRAM, 0, (struct sockaddr *)&source, &source_size);
    if (count == SOCKET_ERROR) {
        int error = WSAGetLastError();
        return error == WSAEWOULDBLOCK || error == WSAEMSGSIZE ? 0 : error_code(error);
    }
    if (count <= 0 || count >= MAX_DATAGRAM || source.sin_family != AF_INET ||
        source.sin_addr.s_addr != htonl(INADDR_LOOPBACK) || source.sin_port != c->destination.sin_port ||
        memchr(bytes, '\0', count)) return 0;
    bytes[count] = '\0';
    const char *end = NULL;
    cJSON *message = cJSON_ParseWithLengthOpts(bytes, (size_t)count + 1, &end, 1);
    if (!cJSON_IsObject(message)) { cJSON_Delete(message); return 0; }
    const cJSON *token = cJSON_GetObjectItemCaseSensitive(message, "token");
    const cJSON *command = cJSON_GetObjectItemCaseSensitive(message, "command");
    if (!cJSON_IsString(token) || strcmp(token->valuestring, c->token) || !cJSON_IsString(command)) { cJSON_Delete(message); return 0; }
    double now = c->clock(c->clock_context);
    if (!isfinite(now)) { cJSON_Delete(message); return E_FAIL; }
    c->last_activity = now;
    if (!strcmp(command->valuestring, "ping")) {
        cJSON *reply = cJSON_CreateObject();
        const cJSON *client_usec = cJSON_GetObjectItemCaseSensitive(message, "client_usec");
        if (!reply || !cJSON_AddStringToObject(reply, "type", "pong") ||
            !cJSON_AddNumberToObject(reply, "client_usec", cJSON_IsNumber(client_usec) && isfinite(client_usec->valuedouble) ? client_usec->valuedouble : 0) ||
            !cJSON_AddNumberToObject(reply, "host_seconds", now)) {
            cJSON_Delete(reply); cJSON_Delete(message); return E_OUTOFMEMORY;
        }
        int32_t result = win_control_send_event(c, reply); cJSON_Delete(reply); cJSON_Delete(message);
        return result ? result : 1;
    }
    const cJSON *request = cJSON_GetObjectItemCaseSensitive(message, "request_id");
    if (!request && !strcmp(command->valuestring, "quit")) {
        cJSON *reply = c->handler(command->valuestring, message, c->handler_context);
        cJSON_Delete(reply); cJSON_Delete(message); return 1;
    }
    if (!cJSON_IsNumber(request) || !isfinite(request->valuedouble) || request->valuedouble < 1 ||
        request->valuedouble > 2147483647.0 || floor(request->valuedouble) != request->valuedouble) {
        cJSON_Delete(message); return 0;
    }
    int64_t id = (int64_t)request->valuedouble;
    for (int i = 0; i < MAX_REPLIES; ++i) if (c->replies[i].body && c->replies[i].id == id) {
        int32_t result = send_bytes(c, c->replies[i].body); cJSON_Delete(message); return result ? result : 1;
    }
    cJSON *reply = c->handler(command->valuestring, message, c->handler_context);
    char *body = encode_reply(c, reply, id); cJSON_Delete(reply);
    if (!body) {
        // Keep a bounded failure response so a retry cannot execute the command twice.
        reply = cJSON_CreateObject();
        if (reply && cJSON_AddStringToObject(reply, "type", "error") &&
            cJSON_AddStringToObject(reply, "message", "Command reply could not be encoded.")) body = encode_reply(c, reply, id);
        cJSON_Delete(reply);
    }
    cJSON_Delete(message);
    if (!body) return E_OUTOFMEMORY;
    int slot = 0;
    for (int i = 0; i < MAX_REPLIES; ++i) {
        if (!c->replies[i].body) { slot = i; break; }
        if (c->replies[i].id < c->replies[slot].id) slot = i;
    }
    cJSON_free(c->replies[slot].body); c->replies[slot].id = id; c->replies[slot].body = body;
    int32_t result = send_bytes(c, body); return result ? result : 1;
}
WinControlState win_control_state(const WinControl *c) {
    if (!c) return WIN_CONTROL_PARENT_ERROR;
    double now = c->clock(c->clock_context);
    if (!isfinite(now) || now < c->last_activity) return WIN_CONTROL_PARENT_ERROR;
    if (c->parent) {
        // A Godot main-thread load can block long enough to stop pings. The
        // parent process handle is the reliable liveness check; inactivity
        // alone must not kill a helper that a live game can still use.
        DWORD state = WaitForSingleObject(c->parent, 0);
        if (state == WAIT_OBJECT_0) return WIN_CONTROL_PARENT_EXITED;
        if (state != WAIT_TIMEOUT) return WIN_CONTROL_PARENT_ERROR;
        return WIN_CONTROL_RUNNING;
    }
    // Parentless helpers (manual probes/tests) still need an inactivity exit.
    if (now - c->last_activity > 60) return WIN_CONTROL_HEARTBEAT_EXPIRED;
    return WIN_CONTROL_RUNNING;
}
void win_control_close(WinControl *c) {
    if (!c) return;
    if (c->socket != INVALID_SOCKET) closesocket(c->socket);
    if (c->parent) CloseHandle(c->parent);
    for (int i = 0; i < MAX_REPLIES; ++i) cJSON_free(c->replies[i].body);
    cJSON_free(c->token_object);
    WSACleanup(); free(c);
}
