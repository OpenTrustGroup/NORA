// SPDX-License-Identifier: BSD-3-Clause

// Copyright 2026 Open Trust Group. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// nora_license_srv: Nebula's license port (LICENSE_FILE_PORT) for a NORA
// image on a Trusty that has IPC, where the license service itself is left
// out with the TEE. It answers the hypervisor's max_vm request as NORA's
// Trusty stand-in does (license_answer.h); sysmgr starts it.

#include <nbl_fwk/err.h>
#include <nbl_fwk/service.h>
#include <stdio.h>

#include "license_answer.h"
#include "nbl_license_srv/command.h"

static int handle(nbl_chn_t* chan, void* msg, size_t size) {
    nora_license_answer_t answer;
    nora_license_answer(msg, size, &answer);
    int rc = nbl_chn_write_buf(chan, &answer, sizeof(answer));
    return rc < 0 ? rc : NBL_NO_ERROR;
}

int main(void) {
    nbl_srv_desc_t desc = {
        .name = LICENSE_FILE_PORT,
        .flags = NBL_SRV_FLAG_SCOPE_HEE,
        .buf_num = NBL_SRV_DEFAULT_BUF_NUM,
        .buf_size = NBL_SRV_MAX_BUF_SIZE,
        .buf_handler = handle,
    };
    nbl_srv_t* srv = NULL;
    int rc = nbl_srv_create(&desc, &srv);
    if (rc != NBL_NO_ERROR) {
        fprintf(stderr, "nora_license_srv: nbl_srv_create: %d\n", rc);
        return 1;
    }
    nbl_app_t* app = nbl_app_create();
    if (app == NULL) {
        fprintf(stderr, "nora_license_srv: nbl_app_create failed\n");
        return 1;
    }
    rc = nbl_app_reg_srv(app, srv);
    if (rc != NBL_NO_ERROR) {
        fprintf(stderr, "nora_license_srv: nbl_app_reg_srv: %d\n", rc);
        return 1;
    }
    printf("nora_license_srv: serving %s\n", LICENSE_FILE_PORT);
    return nbl_app_main_loop(app);
}
