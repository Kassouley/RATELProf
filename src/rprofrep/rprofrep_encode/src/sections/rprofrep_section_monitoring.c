#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/file.h>
#include <stdbool.h>
#include <string.h>
#include <limits.h>
#include <sys/types.h>

#include "rprofrep_core.h"
#include "rprofrep_fwd.h"
#include "rprofrep_encode_type.h"

#include "rprofrep_concatenator.h"

#include "sections/rprofrep_section_monitoring.h"


/** The write_monitoring_section function is a not a real write function. 
 * It will wait for the monitoring data to be written by the monitoring process.
 * Then it will unblock the rest of the process and allow the report to be finalized.
 */
rprofrep_status_t rprofrep_write_monitoring_section(rprofrep_encode_context_t* ctx, void* data, const char* filename)
{
    (void) ctx;
    (void) data;
    (void) filename;

    const char* fname = getenv("RATELPROF_MONITORING_FILENAME");
    if (!fname) return RPROFREP_STATUS_BREAK;

    char gpu_monitoring_file[PATH_MAX];
    char* base = "/tmp/ratelmonitor_shared";

    unsigned int uid = (unsigned int)getuid();
    int n;

    n = snprintf(gpu_monitoring_file, sizeof(gpu_monitoring_file),
                 "%s.%u.worker.lock", base, uid);

    if (n < 0 || n >= (int)sizeof(gpu_monitoring_file))
        return RPROFREP_STATUS_FILE_ERROR("Cannot create path for gpu monitoring file\n");


    int fd = open(gpu_monitoring_file, O_RDONLY);
    if (fd < 0) {
        return RPROFREP_STATUS_FILE_ERROR("Cannot open file '%s' for reading\n", gpu_monitoring_file);
    }

    // Wait for the monitoring process to write the data and close the file
    if (flock(fd, LOCK_EX) < 0) {
        close(fd);
        return RPROFREP_STATUS_FILE_ERROR("Cannot lock file '%s'\n", gpu_monitoring_file);
    }

    close(fd);

    rprofrep_concatenator_t* concatenator = &ctx->concatenator;

    RPROFREP_CHECK_CALL(rprofrep_concatenator_concat_section(concatenator, fname, RPROFREP_SECTION_MONITORING));

    return RPROFREP_STATUS_BREAK;
}