#ifndef RATELMON_SUPPORT_H
#define RATELMON_SUPPORT_H

#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>

#include <ratelmonitor.h>

#include "memory_structure/msgpack.h"

static atomic_bool worker_stopped = ATOMIC_VAR_INIT(false);

static void stop_worker(void *user_data)
{
    (void)user_data;
    atomic_store(&worker_stopped, true);
}

static bool worker_should_stop(ratelmonitor_sampling_context_t *ctx)
{
    (void)ctx;
    return atomic_load(&worker_stopped);
}


static void write_sample(ratelmonitor_sample_t *sample, size_t index, void *user_data)
{
    msgpack_buffer_t *buffer = (msgpack_buffer_t *) user_data;
    if (sample == NULL || sample->gpu == NULL || buffer == NULL)
        return;

    if (index == 0) {
        msgpack_encode_uint(buffer, sample->timestamp);
    }
    msgpack_encode_uint(buffer, sample->gpu->node_id);
    msgpack_encode_int(buffer, sample->gpu_usage_percent);
    msgpack_encode_int(buffer, sample->gpu_vram_used);
    msgpack_encode_int(buffer, sample->gpu_power_watts);
}

static ratelmonitor_status_t monitor_worker(void *user_data)
{
    ratelmonitor_status_t status = RATELMONITOR_STATUS_SUCCESS;

    const char *output_path = (const char *)user_data;
    if (output_path == NULL) {
        return RATELMONITOR_STATUS_INVALID_PTR;
    }

    const char *interval_text = getenv("RATELMONITOR_INTERVAL_MS");
    uint64_t interval_ms = 1000;
    if (interval_text != NULL) {
        char *end = NULL;
        interval_ms = strtoull(interval_text, &end, 10);
        if (end == interval_text || *end != '\0' || interval_ms == 0)
            status = RATELMONITOR_STATUS_INVALID_VALUE;
    }

    ratelmonitor_gpu_t *gpus = NULL;
    size_t gpu_count = 0;
    status = ratelmonitor_discover_gpus(&gpus, &gpu_count);

    if (status == RATELMONITOR_STATUS_SUCCESS && gpu_count > 0) {
        msgpack_buffer_t *buffer = malloc(sizeof(msgpack_buffer_t));
        if (buffer == NULL) {
            return RATELMONITOR_STATUS_OUT_OF_MEMORY;
        }
        int res = msgpack_init(buffer, 0xffff, MSGPACK_OVERFLOW_WRITE_TO_FILE, output_path);
        if (res != 0) {
            free(buffer);
            return RATELMONITOR_STATUS_ERROR;
        }

        msgpack_encode_uint(buffer, 3); // Number of sample type
        msgpack_encode_string(buffer, "GPU Usage");
        msgpack_encode_string(buffer, "%");
        msgpack_encode_string(buffer, "VRAM Used");
        msgpack_encode_string(buffer, "bytes");
        msgpack_encode_string(buffer, "Power Usage");
        msgpack_encode_string(buffer, "watts");

        msgpack_encode_uint(buffer, gpu_count);
        for(int i = 0; i < gpu_count; ++i) {
            ratelmonitor_gpu_t *gpu = &gpus[i];
            msgpack_encode_uint(buffer, gpu->node_id);
            msgpack_encode_uint(buffer, gpu->vram_total);
            msgpack_encode_uint(buffer, gpu->power_cap);
        }

        ratelmonitor_sampling_context_t ctx = {0};
        if (status == RATELMONITOR_STATUS_SUCCESS)
            status = ratelmonitor_sampling_init(
                &ctx, gpus, gpu_count, interval_ms, write_sample, buffer,
                (bool[]){true, true, true});
        if (status == RATELMONITOR_STATUS_SUCCESS)
            status = ratelmonitor_sampling_loop(&ctx, worker_should_stop);

        msgpack_free(buffer);
        free(buffer);
    }

    if (gpus != NULL)
        ratelmonitor_fini(gpus, gpu_count);
    return status;
}


static void ratelmonitor_start(const char *output_path)
{
    ratelmonitor_worker_on_exit_t *on_exit_data = malloc(sizeof(ratelmonitor_worker_on_exit_t));
    if (on_exit_data == NULL) {
        fprintf(stderr, "ratelmonitor: failed to allocate memory for on_exit_data\n");
        return;
    }
    on_exit_data->on_exit = stop_worker;
    on_exit_data->user_data = NULL;

    ratelmonitor_status_t status = ratelmonitor_daemon_start(monitor_worker, (void *)output_path, on_exit_data);
    if (status != RATELMONITOR_STATUS_SUCCESS)
        fprintf(stderr, "ratelmonitor: daemon start failed: %s\n", ratelmonitor_status_string(status));
}

static void ratelmonitor_stop(void)
{
    ratelmonitor_status_t status = ratelmonitor_daemon_stop();
    if (status != RATELMONITOR_STATUS_SUCCESS)
        fprintf(stderr, "ratelmonitor: daemon stop failed: %s\n", ratelmonitor_status_string(status));
}

#endif // RATELMON_SUPPORT_H