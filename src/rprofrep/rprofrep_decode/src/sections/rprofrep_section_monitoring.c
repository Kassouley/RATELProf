#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "rprofrep_status.h"

#include "utils/rprofrep_decode_type.h"
#include "utils/rprofrep_read_utils.h"

#include "sections/rprofrep_section_monitoring.h"
#include "sections/rprofrep_report_section.h"

// Free the sections
rprofrep_status_t rprofrep_free_monitoring_section(rprofrep_monitoring_data_t* data) {
    if (data->raw_buffer) {
        free(data->raw_buffer);
    }
    return RPROFREP_STATUS_SUCCESS;
}


// Decode the section
rprofrep_status_t rprofrep_decode_monitoring_section(
    rprofrep_decode_context_t* ctx, 
    uint8_t* buffer, 
    size_t size, 
    rprofrep_monitoring_data_t* out
) {
    RPROFREP_CHECK_VALID_PTR(ctx, buffer, out);

    out->raw_buffer = malloc(size);
    RPROFREP_CHECK_ALLOC(out->raw_buffer);
    memcpy(out->raw_buffer, buffer, size);
    out->raw_size = size;

    return RPROFREP_STATUS_SUCCESS;
}


rprofrep_status_t rprofrep_export_monitoring_to_json(rprofrep_decode_context_t* ctx, const char* json_filename)
{
    RPROFREP_CHECK_VALID_PTR(ctx);

    rprofrep_monitoring_data_t* data = NULL;
    RPROFREP_CHECK_CALL(rprofrep_get_section(ctx, RPROFREP_SECTION_MONITORING, (void**)&data));

    if (!data->raw_buffer || data->raw_size == 0) {
        printf("No monitoring data available to export.\n");
        return RPROFREP_STATUS_SUCCESS;
    }

    // Write raw buffer in JSON format
    // In this implementation, raw buffer contains JSON as string, so we can just write it to the file
    FILE* json_file = fopen(json_filename, "w");
    if (!json_file) {
        return RPROFREP_STATUS_FILE_ERROR("Cannot open file '%s' for writing\n", json_filename);
    }

    uint8_t* buffer = data->raw_buffer;
    size_t offset = 0;


	if (data->raw_size == 0) return RPROFREP_STATUS_SUCCESS;

    uint64_t nsample_type = __read_mp_int(buffer, &offset);

    fwrite("{\n\t\"labels\": [", 1, 14, json_file);

    for (uint64_t i = 0; i < nsample_type; i++) {
        char* label = __read_mp_string(buffer, &offset);
        char* unit  = __read_mp_string(buffer, &offset);
        fwrite("[\"", 1, 2, json_file);
        fwrite(label, 1, strlen(label), json_file);
        fwrite("\", \"", 1, 4, json_file);
        fwrite(unit, 1, strlen(unit), json_file);
        fwrite("\"]", 1, 2, json_file);
        if (i < nsample_type - 1) {
            fwrite(",", 1, 1, json_file);
        }
    }

    uint64_t ngpus = __read_mp_int(buffer, &offset);

    fwrite("],\n", 1, 3, json_file);
    fwrite("\t\"gpus\": {\n", 1, 11, json_file);

    for (uint64_t i = 0; i < ngpus; i++) {
        uint64_t gpu_id     = __read_mp_int(buffer, &offset);
        uint64_t vram_total = __read_mp_int(buffer, &offset);
        uint64_t power_cap  = __read_mp_int(buffer, &offset);

        fwrite("\t\t\"", 1, 3, json_file);
        fprintf(json_file, "%lu", gpu_id);
        fwrite("\": { \"vram_total\": ", 1, 19, json_file);
        fprintf(json_file, "%lu", vram_total);
        fwrite(", \"power_cap\": ", 1, 15, json_file);
        fprintf(json_file, "%lu", power_cap);
        fwrite(" }\n", 1, 3, json_file);
        if (i < ngpus - 1) {
            fwrite(",\n", 1, 2, json_file);
        }
    }
    fwrite("\t},\n", 1, 4, json_file);


    fwrite("\t\"samples\": {\n", 1, 14, json_file);
    while (offset < data->raw_size) {
        uint64_t timestamp = __read_mp_int(buffer, &offset);
        fwrite("\t\t\"", 1, 3, json_file);
        fprintf(json_file, "%lu", timestamp);
        fwrite("\": {", 1, 4, json_file);

        for (uint64_t i = 0; i < ngpus; i++) {
            uint64_t gpu_id = __read_mp_int(buffer, &offset);
            fwrite("\n\t\t\t\"", 1, 5, json_file);
            fprintf(json_file, "%lu", gpu_id);
            fwrite("\": [", 1, 4, json_file);
            for (uint64_t j = 0; j < nsample_type; j++) {
                uint64_t sample_value = __read_mp_int(buffer, &offset);
                fprintf(json_file, "%lu", sample_value);
                if (j < nsample_type - 1) {
                    fwrite(", ", 1, 2, json_file);
                }
            }
            fwrite("]", 1, 1, json_file);
            if (i < ngpus - 1) {
                fwrite(",", 1, 1, json_file);
            }
            fwrite("\n", 1, 1, json_file);
        }
        fwrite("\t\t}", 1, 3, json_file);
        if (offset < data->raw_size) {
            fwrite(",\n", 1, 2, json_file);
        }
    }

    fwrite("\n\t}\n", 1, 4, json_file);

    fwrite("}", 1, 1, json_file);

    fclose(json_file);
    return RPROFREP_STATUS_SUCCESS;
}
