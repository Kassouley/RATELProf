#ifndef RPROFREP_SECTION_MONITORING_H
#define RPROFREP_SECTION_MONITORING_H


#include <stdint.h>

#include "rprofrep_status.h"

#include "utils/rprofrep_decode_type.h"

typedef struct rprofrep_monitoring_data_s {
    uint8_t* raw_buffer;
    size_t   raw_size;
} rprofrep_monitoring_data_t;

rprofrep_status_t rprofrep_decode_monitoring_section(
    rprofrep_decode_context_t* ctx, 
    uint8_t* buffer, 
    size_t size, 
    rprofrep_monitoring_data_t* out);
rprofrep_status_t rprofrep_export_monitoring_to_json(rprofrep_decode_context_t* ctx, const char* json_filename);
rprofrep_status_t rprofrep_free_monitoring_section(rprofrep_monitoring_data_t* data);

#endif // RPROFREP_SECTION_MONITORING_H