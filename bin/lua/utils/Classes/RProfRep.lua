-- RProfRep.lua
local c_rprofrep = require("rprofrep_decoder_lua")

local RProfRep = {}
RProfRep.__index = RProfRep


local function check_report_file(report_file, skip_on_check)
    local function error_and_handle(msg)
        if skip_on_check then
            Message:error(msg .. " (Skipping.)")
            return true
        else
            Message:error(msg)
            os.exit(1)
        end
    end

    if not ratelprof.fs.exists(report_file) then
        return error_and_handle("Report '" .. report_file .. "' doesn't exist.")
    end

    if not ratelprof.fs.has_extension(report_file, ratelprof.consts._REPORT_EXT) then
        return error_and_handle("Report '" .. report_file .. "' is not a ." .. ratelprof.consts._REPORT_EXT .. " file.")
    end
end


function RProfRep:new(rprofrep_files)
    local instance = setmetatable({}, RProfRep)

    if type(rprofrep_files) ~= "table" or #rprofrep_files == 0 then
        error("Invalid report file(s) provided. Expected a table with at least one file path.")
    end

    instance.basename = #rprofrep_files == 1 and ratelprof.fs.remove_extension(rprofrep_files[1]) or "aggregated_report"
    instance.basename = ratelprof.fs.basename(instance.basename)

    instance.rank_count = #rprofrep_files
    instance.reports_rprofrep = {}
    instance.reports_filename = {}
    instance.reports_per_machine = {}

    for _, filename in ipairs(rprofrep_files) do
        check_report_file(filename)

        local rprofrep_obj = c_rprofrep.new(filename)

        local rank = rprofrep_obj:get_rank()
        local hostname = rprofrep_obj:get_hostname()

        if not instance.reports_per_machine[hostname] then
            instance.reports_per_machine[hostname] = {}
        end
        table.insert(instance.reports_per_machine[hostname], rprofrep_obj)

        if instance.reports_filename[rank] then
            error(string.format("Duplicate MPI rank found in report file %s and %s: RANK %s", filename, instance.reports_filename[rank], rank))
        end
        instance.reports_rprofrep[rank] = rprofrep_obj
        instance.reports_filename[rank] = filename
    end

    for enum_name, enum_value in pairs(c_rprofrep.enum) do
        instance[enum_name] = enum_value
    end

    return instance
end


function RProfRep:get_run_exit_code()
    local _, report = next(self.reports_rprofrep)
    if report then
        return report:get_run_exit_code()
    end
    return "<unknown>"
end


function RProfRep:get_run_command_line()
    local _, report = next(self.reports_rprofrep)
    if report then
        return report:get_run_command_line()
    end
    return "<unknown>"
end


function RProfRep:get_run_date()
    local _, report = next(self.reports_rprofrep)
    if report then
        return report:get_run_date()
    end
    return "<unknown>"
end


function RProfRep:get_tool_version()
    local _, report = next(self.reports_rprofrep)
    if report then
        local v = report:get_tool_version()
        return string.format("%d.%d.%d", v.major, v.minor, v.patch)
    end
    return "<unknown>"
end


function RProfRep:for_each_rank(callback)
    self.__in_for_each_rank = true
    for rank, ctx in pairs(self.reports_rprofrep) do
        self.__current_rank = rank
        self.__current_rprofrep = ctx
        callback(rank)
    end
    self.__current_rank = nil
    self.__current_rprofrep = nil
    self.__in_for_each_rank = false
end


function RProfRep:__for_each_unit(fn, callback)
    if self.__in_for_each_rank then
        local ctx = self.__current_rprofrep
        ctx[fn](ctx, callback)
    else
        self:for_each_rank(function(_)
            local ctx = self.__current_rprofrep
            ctx[fn](ctx, callback)
        end)
    end
end

function RProfRep:for_each_pid(callback, filter)
    self.__in_for_each_pid = true
    self:__for_each_unit("for_each_pid", function (pid, node)
        if not filter or filter[pid] then
            self.__current_node = node
            callback(pid)
            self.__current_node = nil
        end
    end)
    self.__in_for_each_pid = false
end


function RProfRep:for_each_gpu(callback, filter)
    self.__in_for_each_gpu = true
    self:__for_each_unit("for_each_gpu", function (gpu_id, node)
        local gpu_node_id = self:get_gpu_id(gpu_id)
        if not filter or filter[gpu_node_id] then
            self.__current_node = node
            callback(gpu_node_id)
            self.__current_node = nil
        end
    end)
    self.__in_for_each_gpu = false
end


local function _for_each(self, guard_flag, err_msg, iter_fn, callback)
    if not self[guard_flag] then
        error(err_msg)
    end

    local node = self.__current_node
    local rep = self.__current_rprofrep

    rep[iter_fn](rep, node, function (id, sub_node)
        self.__current_node = sub_node
        callback(id)
        self.__current_node = node
    end)
end


function RProfRep:for_each_tid(callback)
    return _for_each(
        self,
        "__in_for_each_pid",
        "The method for_each_tid must be call in a for_each_pid callback.",
        "for_each_tid",
        callback
    )
end


function RProfRep:for_each_queue(callback)
    return _for_each(
        self,
        "__in_for_each_gpu",
        "The method for_each_queue must be call in a for_each_gpu callback.",
        "for_each_queue",
        callback
    )
end


function RProfRep:for_each_sdma(callback)
    return _for_each(
        self,
        "__in_for_each_gpu",
        "The method for_each_sdma must be call in a for_each_gpu callback.",
        "for_each_sdma",
        callback
    )
end

function RProfRep:for_each_domain(callback)
    -- TODO: 14/04/2026 This function must be only called inside a for each subunit function (so need to check it)
    local node = self.__current_node
    self.__current_rprofrep:for_each_domain(node, function (domain, nevents)
        callback(domain, ratelprof.consts._DOMAIN_NAME[domain], nevents)
    end)
end



function RProfRep:next_event()
    if self.__current_it then
        return self.__current_it:next()
    end
    return nil
end

function RProfRep:get_iterator(domains, filter)
    return self.__current_rprofrep:get_iterator(self.__current_node, domains, filter)
end

function RProfRep:for_each_event(domains, callback, filter, progress_message)
    if not self.__current_node then
        error("for_each_event must be called at least inside a for_each_pid/gpu method.")
    end

    self.__current_it = self:get_iterator(domains, filter)
    if not self.__current_it then return end
    local event_count = self.__current_it:count_events()
    local curr_event = self.__current_it:next()

    local progress = ratelprof.utils.Progress:new{
        total        = event_count,
        show_percent = true,
        show_count   = true,
        prefix       = progress_message or "Process events: ",
        percent_step = 1
    }

    while curr_event do
        if callback(curr_event, event_count) then break end
        progress:update()
        curr_event = self.__current_it:next()
    end

    progress:finish(true)
    self.__current_it = nil
end

function RProfRep:get_source_location(event)
    if not event then return "<unknown>", {} end
    local loc = self.reports_rprofrep[event:rank()]:get_location(event)
    if not loc then return "<unknown>", {} end
    return string.format("%s in %s:%d", loc.func, loc.filename, loc.line), loc
end


function RProfRep:get_object_location(event)
    if not event then return "<unknown>", {} end
    local loc = self.reports_rprofrep[event:rank()]:get_location(event)
    if not loc then return "<unknown>", {} end
    return string.format("in %s at 0x%X", loc.objfile, loc.address), loc
end

function RProfRep:get_correlated_event(event)
    return self.reports_rprofrep[event:rank()]:get_correlated_event(event)
end

function RProfRep:find_entry_point(event, from)
    return self.reports_rprofrep[event:rank()]:find_entry_point_event(event, from)
end

function RProfRep:get_entry_point_location(event)
    local entry_point_event = self:find_entry_point(event)
    return self:get_source_location(entry_point_event)
end

function RProfRep:get_gpu_id(handle)
    return self.__current_rprofrep:get_gpu_id_from_agent(handle)
end

function RProfRep:node_is_gpu(node_id)
    for _, ctx in pairs(self.reports_rprofrep) do
        local is_gpu = ctx:node_is_gpu(node_id)
        if is_gpu then
            return true
        end
    end
    return false
end


function RProfRep:get_max_application_time()
    local max_time = 0
    for _, ctx in pairs(self.reports_rprofrep) do
        local time = ctx:get_application_time()
        if time > max_time then
            max_time = time
        end
    end
    return max_time
end

function RProfRep:get_application_time(unit)
    local dur = 0
    if self.__current_rprofrep then
        dur = self.__current_rprofrep:get_application_time()
    else
        dur = self:get_max_application_time()
    end
    return ratelprof.utils.get_duration(dur, unit)
end


function RProfRep:get_analyzed_interval_dur(unit)
    local start = math.max(self.start or 0, 0)
    local stop  = math.min(self.stop or math.huge, self:get_application_time())
    local dur = stop - start
    return ratelprof.utils.get_duration(dur, unit)
end


function RProfRep:is_domain_traced(id)
    for _, rprofrep in pairs(self.reports_rprofrep) do
        if rprofrep:is_domain_traced(id) then
            return true
        end
    end
    return false
end

function RProfRep:get_reports_filename(rank)
    rank = rank or self._current_rank
    if not rank then
        local arr = {}
        for _, filename in pairs(self.reports_filename) do
            table.insert(arr, filename)
        end
        return arr
    end
    return { self.reports_filename[rank] }
end

function RProfRep:get_reports_filename_str(rank, max_len)
    max_len = max_len or 64
    local arr = self:get_reports_filename(rank)
    local s = table.concat(arr, ", ")

    if max_len ~= 0 and #s > max_len then
        s = s:sub(1, max_len - 3) .. "..."
    end

    return s
end

function RProfRep:get_hostname_concat()
    local hostname_list = {}
    for hostname, _ in pairs(self.reports_per_machine) do
        table.insert(hostname_list, hostname)
    end

    return table.concat(hostname_list, ", ")
end


function RProfRep:get_current_rank()
    return self._current_rank or -1
end


function RProfRep:topology_get_profiled_gpu()
    local gpu_list = {}
    self:for_each_gpu(function (gpu_id)
        table.insert(gpu_list, gpu_id)
    end)
    return gpu_list
end


function RProfRep:topology_get_profiled_process()
    local pid_list = {}
    self:for_each_pid(function (pid)
        table.insert(pid_list, pid)
    end)
    return pid_list
end


function RProfRep:export_section(id, filename, mode, rank)
    if rank then
        return self.reports_rprofrep[rank]:export_section(id, filename, mode)
    elseif self.__current_rprofrep then
        return self.__current_rprofrep:export_section(id, filename, mode)
    else
        error("export_section must be called inside a for_each_rank callback or with a rank argument.")
    end
end


function RProfRep:string_section_to_json(filename, mode, need_demangled, rank)
    if rank then
        return self.reports_rprofrep[rank]:string_section_to_json(filename, mode, need_demangled)
    elseif self.__current_rprofrep then
        return self.__current_rprofrep:string_section_to_json(filename, mode, need_demangled)
    else
        error("string_section_to_json must be called inside a for_each_rank callback or with a rank argument.")
    end
end


function RProfRep:get_main_time(rank)
    if rank then
        return self.reports_rprofrep[rank]:get_main_time()
    elseif self.__current_rprofrep then
        return self.__current_rprofrep:get_main_time()
    else
        error("get_main_time must be called inside a for_each_rank callback or with a rank argument.")
    end
end


function RProfRep:for_each_report_file(callback)
    for rank, rprofrep in pairs(self.reports_rprofrep) do
        callback(rank, rprofrep)
    end
end

function RProfRep:for_each_host(callback)
    for hostname, reports in pairs(self.reports_per_machine) do
        callback(hostname, reports)
    end
end

return RProfRep