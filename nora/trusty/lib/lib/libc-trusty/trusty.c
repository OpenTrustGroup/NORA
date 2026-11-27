// Copyright 2026 Open Trust Group. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// NORA has no TEE: what garnet calls of the Trusty library, answering that
// there is no Trusty. The _trusty_ calls return ERR_NOT_SUPPORTED, or
// INVALID_IPC_HANDLE where they return a handle, and the zx_trusty_ calls
// return ZX_ERR_NOT_SUPPORTED. No call writes to its output arguments, with
// two exceptions: _trusty_ioctl() reports the board the build is for, and a
// connection to Nebula's license port is answered here (below).

#include <pal/platform_defs.h>
#include <pthread.h>
#include <stdbool.h>
#include <string.h>
#include <trusty_std.h>
#include <uapi/err.h>
#include <zircon/errors.h>

// LICENSE_FILE_PORT, the license service's port, from that service's own
// header in hee-trusty.
#include "nbl_license_srv/command.h"

// Nebula's license service, which NORA does not have (it is a TEE service).
// The hypervisor's VMM asks it, before it creates a user VM, how many VMs
// the license allows (nbl_act_feature(NMT_ACT_FEAT_MAX_VM) in hee-trusty's
// libnbl_nmt_tee). A connection to its port is served here, in the caller's
// process: that one request is answered with the value of Nebula's default
// rules (nbl_license_srv/default_rules/hyp_license.json, "max_vm": 4), and
// every other request with ERR_NOT_SUPPORTED, as before.
//
// The wire format is nbl_fwk's stream (nbl_fwk/src/_stream.h): a 16-byte
// header, then the parameters packed in order, an int as 4 bytes and a
// buffer as its 4-byte size and its bytes. The request is
//   int LICENSE_SEND_NMT_DATA, buffer nmt_cmd_req_t
// and the answer
//   int status, buffer nmt_cmd_rsp_t (its error field carries the value).
#define LICENSE_SEND_NMT_DATA 2                               // command.h
#define NMT_API_VERSION 0x2                                   // _nmt.h
#define NMT_CMD_ACT_FEATURE 11                                // _nmt.h
#define NMT_ACT_FEAT_MAX_VM 2                                 // nmt_tee.h
#define LICENSE_MAX_VM 4                                      // hyp_license.json

#define NBL_STM_HEADER_MAGIC 0x3d61e8e7  // _stream.h
#define NBL_STM_VERSION 1

typedef struct {
    uint32_t magic;
    uint16_t version;
    uint16_t handle_table;
    uint32_t reserves[2];
} stm_header_t;

typedef struct {  // nmt_cmd_req_v2
    uint32_t version;
    uint32_t cmd;
    uint32_t payload_offset;
    uint32_t payload_size;
    uint32_t product;
    uint32_t reserve[2];
} nmt_req_t;

typedef struct {  // nmt_cmd_rsp_v2
    uint32_t version;
    int32_t error;
    uint32_t payload_offset;
    uint32_t payload_size;
    uint32_t reserve[2];
} nmt_rsp_t;

// The answer: header, status, then the response buffer's size and bytes.
typedef struct {
    stm_header_t header;
    int32_t status;
    uint32_t rsp_size;
    nmt_rsp_t rsp;
} __attribute__((packed)) license_answer_t;

// Handles of license connections: a range no Trusty handle takes here, as
// no other call ever returns one.
#define LICENSE_HANDLE_BASE 0x4e4f5200  // "NOR\0"
#define LICENSE_SLOTS 8

typedef struct {
    bool open;
    bool ready_reported;
    bool answer_pending;
    license_answer_t answer;
} license_chan_t;

static pthread_mutex_t license_lock = PTHREAD_MUTEX_INITIALIZER;
static license_chan_t license_chans[LICENSE_SLOTS];

// The connection behind |handle|, or NULL; license_lock held.
static license_chan_t* license_chan(uint32_t handle) {
    uint32_t i = handle - LICENSE_HANDLE_BASE;
    if (handle < LICENSE_HANDLE_BASE || i >= LICENSE_SLOTS || !license_chans[i].open) {
        return NULL;
    }
    return &license_chans[i];
}

// The answer to the request in |buf|.
static void license_answer(const uint8_t* buf, size_t len, license_answer_t* answer) {
    int32_t status = ERR_NOT_SUPPORTED;
    int32_t value = ERR_NOT_SUPPORTED;
    const size_t req_at = sizeof(stm_header_t) + 2 * sizeof(uint32_t);
    if (len >= req_at + sizeof(nmt_req_t)) {
        stm_header_t header;
        int32_t cmd;
        uint32_t req_size;
        nmt_req_t req;
        memcpy(&header, buf, sizeof(header));
        memcpy(&cmd, buf + sizeof(header), sizeof(cmd));
        memcpy(&req_size, buf + sizeof(header) + sizeof(cmd), sizeof(req_size));
        memcpy(&req, buf + req_at, sizeof(req));
        // Only an NMT request is handled at all; of those, only max_vm is
        // answered with a value.
        if (header.magic == NBL_STM_HEADER_MAGIC && cmd == LICENSE_SEND_NMT_DATA &&
            req_size >= sizeof(nmt_req_t)) {
            status = NO_ERROR;
            if (req.cmd == NMT_CMD_ACT_FEATURE && req.product == NMT_ACT_FEAT_MAX_VM) {
                value = LICENSE_MAX_VM;
            }
        }
    }
    memset(answer, 0, sizeof(*answer));
    answer->header.magic = NBL_STM_HEADER_MAGIC;
    answer->header.version = NBL_STM_VERSION;
    answer->status = status;
    answer->rsp_size = sizeof(nmt_rsp_t);
    answer->rsp.version = NMT_API_VERSION;
    answer->rsp.error = value;
    answer->rsp.payload_offset = sizeof(nmt_rsp_t);
}

long _trusty_port_create(const char* path, uint32_t num_recv_bufs,
                         uint32_t recv_buf_size, uint32_t flags) {
    return ERR_NOT_SUPPORTED;
}

long _trusty_connect(const char* path, uint32_t flags) {
    if (path == NULL || strcmp(path, LICENSE_FILE_PORT) != 0) {
        return ERR_NOT_SUPPORTED;
    }
    pthread_mutex_lock(&license_lock);
    for (uint32_t i = 0; i < LICENSE_SLOTS; i++) {
        if (!license_chans[i].open) {
            memset(&license_chans[i], 0, sizeof(license_chans[i]));
            license_chans[i].open = true;
            pthread_mutex_unlock(&license_lock);
            return LICENSE_HANDLE_BASE + i;
        }
    }
    pthread_mutex_unlock(&license_lock);
    return ERR_NO_RESOURCES;
}

long _trusty_accept(uint32_t handle_id, uuid_t* peer_uuid) {
    return ERR_NOT_SUPPORTED;
}

long _trusty_close(uint32_t handle_id) {
    pthread_mutex_lock(&license_lock);
    license_chan_t* chan = license_chan(handle_id);
    if (chan != NULL) {
        chan->open = false;
    }
    pthread_mutex_unlock(&license_lock);
    return chan != NULL ? NO_ERROR : ERR_NOT_SUPPORTED;
}

long _trusty_set_cookie(uint32_t handle, void* cookie) {
    return ERR_NOT_SUPPORTED;
}

long _trusty_handle_set_create(void) {
    return ERR_NOT_SUPPORTED;
}

long _trusty_handle_set_ctrl(uint32_t handle, uint32_t cmd, uevent_t* evt) {
    return ERR_NOT_SUPPORTED;
}

// A license connection is ready at once, and has a message once it has been
// sent a request. It never blocks: nothing else would ever arrive.
long _trusty_wait(uint32_t handle_id, uevent_t* event, uint32_t timeout_msecs) {
    long rc = ERR_NOT_SUPPORTED;
    pthread_mutex_lock(&license_lock);
    license_chan_t* chan = license_chan(handle_id);
    if (chan != NULL && event != NULL) {
        rc = NO_ERROR;
        event->handle = (handle_t)handle_id;
        event->cookie = NULL;
        if (!chan->ready_reported) {
            chan->ready_reported = true;
            event->event = IPC_HANDLE_POLL_READY;
        } else if (chan->answer_pending) {
            event->event = IPC_HANDLE_POLL_MSG;
        } else {
            rc = ERR_TIMED_OUT;
        }
    } else if (chan != NULL) {
        rc = ERR_INVALID_ARGS;
    }
    pthread_mutex_unlock(&license_lock);
    return rc;
}

long _trusty_wait_any(uevent_t* event, uint32_t timeout_msecs) {
    return ERR_NOT_SUPPORTED;
}

long _trusty_get_msg(uint32_t handle, ipc_msg_info_t* msg_info) {
    long rc = ERR_NOT_SUPPORTED;
    pthread_mutex_lock(&license_lock);
    license_chan_t* chan = license_chan(handle);
    if (chan != NULL) {
        rc = ERR_NOT_FOUND;
        if (chan->answer_pending && msg_info != NULL) {
            msg_info->len = sizeof(license_answer_t);
            msg_info->id = 1;
            msg_info->num_handles = 0;
            rc = NO_ERROR;
        }
    }
    pthread_mutex_unlock(&license_lock);
    return rc;
}

long _trusty_read_msg(uint32_t handle, uint32_t msg_id, uint32_t offset,
                      ipc_msg_t* msg) {
    long rc = ERR_NOT_SUPPORTED;
    pthread_mutex_lock(&license_lock);
    license_chan_t* chan = license_chan(handle);
    if (chan != NULL) {
        rc = ERR_INVALID_ARGS;
        if (chan->answer_pending && msg_id == 1 && msg != NULL &&
            offset <= sizeof(license_answer_t)) {
            const uint8_t* src = (const uint8_t*)&chan->answer + offset;
            size_t left = sizeof(license_answer_t) - offset;
            size_t copied = 0;
            for (uint32_t i = 0; i < msg->num_iov && left > 0; i++) {
                size_t n = msg->iov[i].len < left ? msg->iov[i].len : left;
                memcpy(msg->iov[i].base, src, n);
                src += n;
                left -= n;
                copied += n;
            }
            rc = (long)copied;
        }
    }
    pthread_mutex_unlock(&license_lock);
    return rc;
}

long _trusty_put_msg(uint32_t handle, uint32_t msg_id) {
    long rc = ERR_NOT_SUPPORTED;
    pthread_mutex_lock(&license_lock);
    license_chan_t* chan = license_chan(handle);
    if (chan != NULL) {
        rc = ERR_INVALID_ARGS;
        if (chan->answer_pending && msg_id == 1) {
            chan->answer_pending = false;
            rc = NO_ERROR;
        }
    }
    pthread_mutex_unlock(&license_lock);
    return rc;
}

// A request sent on a license connection is answered at once; the answer
// waits to be read.
long _trusty_send_msg(uint32_t handle, ipc_msg_t* msg) {
    long rc = ERR_NOT_SUPPORTED;
    pthread_mutex_lock(&license_lock);
    license_chan_t* chan = license_chan(handle);
    if (chan != NULL) {
        rc = ERR_INVALID_ARGS;
        if (msg != NULL && msg->num_iov >= 1 && msg->iov[0].base != NULL &&
            !chan->answer_pending) {
            license_answer(msg->iov[0].base, msg->iov[0].len, &chan->answer);
            chan->answer_pending = true;
            rc = (long)msg->iov[0].len;
        }
    }
    pthread_mutex_unlock(&license_lock);
    return rc;
}

// Garnet asks the TEE which board it runs on; with no TEE to ask, the build
// says (NORA_BOARD_PRODUCT_ID, from the nora_board_product_id argument).
long _trusty_ioctl(uint32_t fd, uint32_t req, void* buf) {
    if (fd == SYS_PLATFORM_FD && req == SYS_PLATFORM_GET_PRODUCT_ID && buf != NULL) {
        uint32_t product_id = NORA_BOARD_PRODUCT_ID;
        memcpy(buf, &product_id, sizeof(product_id));
        return NO_ERROR;
    }
    return ERR_NOT_SUPPORTED;
}

long _trusty_mmap(void* uaddr, uint32_t size, uint32_t flags, uint32_t handle) {
    // Callers treat a zero address as failure.
    return 0;
}

long _trusty_munmap(void* uaddr, uint32_t size) {
    return ERR_NOT_SUPPORTED;
}

handle_t _trusty_mref_create_handle(const struct iovec* iov, uint32_t iov_cnt,
                                    uint64_t flags) {
    return INVALID_IPC_HANDLE;
}

handle_t _trusty_mref_create_child(handle_t parent, size_t offset, size_t size,
                                   uint64_t flags) {
    return INVALID_IPC_HANDLE;
}

zx_status_t zx_trusty_create_heap_vmo(bool ion, uint64_t base, uint64_t size,
                                      zx_handle_t* out_vmo) {
    return ZX_ERR_NOT_SUPPORTED;
}

zx_status_t zx_trusty_destroy_heap_vmo(zx_handle_t vmo) {
    return ZX_ERR_NOT_SUPPORTED;
}

zx_status_t zx_trusty_set_config(zx_handle_t process, const void* uuid,
                                 size_t uuid_len, const void* configs,
                                 size_t config_len, int32_t irq) {
    return ZX_ERR_NOT_SUPPORTED;
}

// Nebula's C library can trace heap allocations to find leaks in a Trusty
// service; the C library here cannot, so these do nothing and report no
// leaks.
void nbl_start_trace_heap(void) {}

int nbl_end_trace_heap(int try_fix) {
    return 0;
}
