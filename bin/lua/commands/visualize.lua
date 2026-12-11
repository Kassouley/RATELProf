-- visualize.lua
local summary   = require ("commands.visualize.summary")
local csv       = require ("commands.visualize.csv")
local breakdown = require ("commands.visualize.breakdown")
local summarize = require ("commands.summarize")
local export    = require ("commands.export")

local RProfRep  = require ("utils.Classes.RProfRep")
local RProfVis  = require ("commands.visualize.RProfVis")
local FileStructure = require ("utils.Classes.FileStructure")
local options_helper = require ("options_helper")

local visualize = {}

function visualize.process(positional_args, options_values)
    local rprofrep = RProfRep:new(positional_args)

    local output = ratelprof.get_opt_val(options_values, "output") or rprofrep.basename
    local bucket_size = options_helper.parse_number_option(options_values, "bucket-size") or 100000
    local start = options_helper.parse_number_option(options_values, "start")
    local stop = options_helper.parse_number_option(options_values, "stop")
    local pids = options_helper.parse_mask_option(options_values, "pids")
    local gpus = options_helper.parse_mask_option(options_values, "gpus")
    

    local fs = FileStructure.new(output, {
        data = {
            csv = {},
            gpus = {},
            monitoring_per_host = {},
            traces = {},
            stats = "statistics.js",
            cpu_breakdown = "cpu_breakdown.js",
            gpu_breakdown = "gpu_breakdown.js",
            analyze = "analyze.js",
            summary = "summary.js",
            timeline = "timeline.js",
            monitoring = "monitoring.js",
            misc = "misc.js"
        }
    })

    ratelprof.fs.cpdir(ratelprof.consts._HTML_DIR, output)
    ratelprof.fs.rmdirrf(output.."/data")

    fs:generate()

    local rprofvis = RProfVis:new(rprofrep, fs.data.traces:path(), bucket_size, start, stop, pids, gpus)
    rprofvis:generate()

    options_values["save-json"] = fs.data.csv:path()
    local summary_data = summarize.get_summary(rprofrep, options_values)
    local summary_dataset = breakdown.get_summary_datasets(summary_data)
    summary.process_summary_data(rprofrep, fs, summary_data, summary_dataset)
    csv.process_csv_data(fs, summary_data)
    breakdown.process_breakdown_report(fs, summary_data)

    local _, filelist = export.export_monitoring(rprofrep, {
        output = fs.data.monitoring_per_host:path().."/"
    })
    local __MONITORING_DATA__ = {}
    for _, file in ipairs(filelist) do
        local new_file = ratelprof.utils.json_to_js(file, "window.currentMonitoring")
        if new_file then
            -- Remove first dir if exists (e.g., "test/data/monitoring_per_host/" => "data/monitoring_per_host/")
            new_file = new_file:gsub("^[^/]+/", "", 1)
            table.insert(__MONITORING_DATA__, new_file)
        end
    end
    fs.data.monitoring:write("const __MONITORING_DATA__=", JSON:encode(__MONITORING_DATA__))


    rprofvis:write_jsfile(fs)

    fs.data.misc:write([[document.title = document.title + " - ]], ratelprof.fs.basename(output), [[";]])

    Message:print("RPROF: HTML report written in '" .. output .. "' dir.")
    Message:print("RPROF: Index file can be found at '" .. output .. "/index.html'.")
end

return visualize


