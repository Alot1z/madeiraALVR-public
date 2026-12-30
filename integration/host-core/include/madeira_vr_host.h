/* SPDX-License-Identifier: GPL-3.0-only */

#ifndef MADEIRA_VR_HOST_H
#define MADEIRA_VR_HOST_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MadeiraVrHostCore MadeiraVrHostCore;
typedef struct MadeiraVrAlvrHost MadeiraVrAlvrHost;

typedef enum MadeiraVrHostState {
    MADEIRA_VR_HOST_IDLE = 0,
    MADEIRA_VR_HOST_DISCOVERING = 1,
    MADEIRA_VR_HOST_PAIRING = 2,
    MADEIRA_VR_HOST_READY = 3,
    MADEIRA_VR_HOST_STREAMING = 4,
    MADEIRA_VR_HOST_STOPPING = 5,
    MADEIRA_VR_HOST_FAILED = 6
} MadeiraVrHostState;

typedef enum MadeiraVrHostEventKind {
    MADEIRA_VR_EVENT_START_DISCOVERY = 1,
    MADEIRA_VR_EVENT_CLIENT_DISCOVERED = 2,
    MADEIRA_VR_EVENT_PAIRING_ACCEPTED = 3,
    MADEIRA_VR_EVENT_TRANSPORT_READY = 4,
    MADEIRA_VR_EVENT_GAME_SESSION_STARTED = 5,
    MADEIRA_VR_EVENT_STREAM_STARTED = 6,
    MADEIRA_VR_EVENT_CLIENT_DISCONNECTED = 7,
    MADEIRA_VR_EVENT_STOP_REQUESTED = 8,
    MADEIRA_VR_EVENT_STOP_COMPLETED = 9,
    MADEIRA_VR_EVENT_OPERATION_FAILED = 10,
    MADEIRA_VR_EVENT_RETRY_REQUESTED = 11
} MadeiraVrHostEventKind;

typedef struct MadeiraVrHostEvent {
    uint32_t kind;
    uint64_t value;
    uint32_t code;
    uint32_t flags; /* bit 0: retryable for OPERATION_FAILED */
} MadeiraVrHostEvent;

enum {
    MADEIRA_VR_HOST_OK = 0,
    MADEIRA_VR_HOST_NULL_POINTER = 1,
    MADEIRA_VR_HOST_UNKNOWN_EVENT = 2,
    MADEIRA_VR_HOST_INVALID_TRANSITION = 3,
    MADEIRA_VR_HOST_INVALID_IDENTIFIER = 4,
    MADEIRA_VR_HOST_WRONG_CLIENT = 5,
    MADEIRA_VR_HOST_MISSING_GAME_SESSION = 6,
    MADEIRA_VR_HOST_NOT_RETRYABLE = 7
};

enum {
    MADEIRA_VR_EFFECT_START_DISCOVERY = 1u << 0,
    MADEIRA_VR_EFFECT_BEGIN_PAIRING = 1u << 1,
    MADEIRA_VR_EFFECT_AUTHENTICATE_CLIENT = 1u << 2,
    MADEIRA_VR_EFFECT_START_TRANSPORT = 1u << 3,
    MADEIRA_VR_EFFECT_START_STREAM = 1u << 4,
    MADEIRA_VR_EFFECT_STOP_STREAM = 1u << 5,
    MADEIRA_VR_EFFECT_CLEAR_SESSION = 1u << 6,
    MADEIRA_VR_EFFECT_RETRY_DISCOVERY = 1u << 7
};

MadeiraVrHostCore *madeira_vr_host_create(void);
void madeira_vr_host_destroy(MadeiraVrHostCore *host);
uint32_t madeira_vr_host_state(const MadeiraVrHostCore *host, uint32_t *out_state);
uint32_t madeira_vr_host_dispatch(
    MadeiraVrHostCore *host,
    MadeiraVrHostEvent event,
    uint32_t *out_state,
    uint32_t *out_effects,
    uint32_t *out_error
);

/* ALVR transport bridge. Serialize all calls on a single Swift queue. */
enum {
    MADEIRA_VR_ALVR_OK = 0,
    MADEIRA_VR_ALVR_NULL_POINTER = 1,
    MADEIRA_VR_ALVR_BUFFER_TOO_SMALL = 2,
    MADEIRA_VR_ALVR_INVALID_ARGUMENT = 3,
    MADEIRA_VR_ALVR_NO_SESSION = 4,
    MADEIRA_VR_ALVR_OPERATION_FAILED = 5
};

MadeiraVrAlvrHost *madeira_vr_alvr_host_create(void);
void madeira_vr_alvr_host_destroy(MadeiraVrAlvrHost *host);
uint32_t madeira_vr_alvr_discover(
    MadeiraVrAlvrHost *host,
    uint32_t timeout_ms,
    char *output,
    uint32_t capacity,
    uint32_t *out_length
);
uint32_t madeira_vr_alvr_connect(MadeiraVrAlvrHost *host, const char *client_json);
/* packet_kind: 0 = KeepAlive, 1 = Restarting. */
uint32_t madeira_vr_alvr_send_control(MadeiraVrAlvrHost *host, uint32_t packet_kind);
/* codec: 0 = H.264, 1 = HEVC, 2 = AV1; config bytes carry codec parameter sets. */
uint32_t madeira_vr_alvr_send_decoder_config(
    MadeiraVrAlvrHost *host,
    uint32_t codec,
    const uint8_t *configuration,
    uint32_t length
);
uint32_t madeira_vr_alvr_send_haptics(MadeiraVrAlvrHost *host, const char *haptics_json);
uint32_t madeira_vr_alvr_send_video(
    MadeiraVrAlvrHost *host,
    const char *header_json,
    const uint8_t *payload,
    uint32_t payload_length
);
uint32_t madeira_vr_alvr_receive_control(
    MadeiraVrAlvrHost *host,
    uint32_t timeout_ms,
    char *output,
    uint32_t capacity,
    uint32_t *out_length
);
uint32_t madeira_vr_alvr_receive_tracking(
    MadeiraVrAlvrHost *host,
    uint32_t timeout_ms,
    char *output,
    uint32_t capacity,
    uint32_t *out_length
);
uint32_t madeira_vr_alvr_last_error(
    MadeiraVrAlvrHost *host,
    char *output,
    uint32_t capacity,
    uint32_t *out_length
);
uint32_t madeira_vr_alvr_disconnect(MadeiraVrAlvrHost *host);

#ifdef __cplusplus
}
#endif

#endif /* MADEIRA_VR_HOST_H */
