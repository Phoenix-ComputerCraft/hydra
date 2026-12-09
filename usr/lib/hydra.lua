local expect = require "system.expect"
local ipc = require "system.ipc"
local process = require "system.process"
local sync = require "system.sync"
local util = require "system.util"

local hydra = {}
local pid
local atexitRegistered = false
local windows = setmetatable({}, {__mode = "k"})
local ipcguard = sync.mutex.new()

--- Connects to the Hydra service.
function hydra.connect()
    pid = ipc.lookup("hydra")
    if not pid then return false end
    if not atexitRegistered then
        process.atexit(function()
            for k in pairs(windows) do k.close() end
        end)
    end
    return true
end

--- Returns the PID of the Hydra server.
function hydra.pid()
    return pid
end

--- Creates a new window.
function hydra.create(x, y, width, height, title, options)
    expect(1, x, "number", "nil")
    expect(2, y, "number", "nil")
    expect(3, width, "number")
    expect(4, height, "number")
    expect(5, title, "string", "nil")
    expect(6, options, "table", "nil")
    if not pid and not hydra.connect() then return nil, "Could not find Hydra service" end
    return sync.lockGuard(ipcguard, function()
        local id = math.random()
        ipc.sendEvent(pid, "hydra.create", {id = id, x = x, y = y, width = width, height = height, title = title, options = options})
        local event, param = ipc.receiveEvent(pid, "hydra.response", 5)
        if not event then return nil, "Timed out" end
        while param.type ~= "hydra.create" or param.id ~= id do
            event, param = ipc.receiveEvent(pid, "hydra.response", 5)
            if not event then return nil, "Timed out" end
        end
        if not param.ok then return nil, param.error end
        local win = param.window
        local close = param.window.close
        function win.close()
            windows[win] = nil
            return close()
        end
        windows[win] = true
        return win
    end)
end

function hydra.pullEvent(yielder)
    yielder = expect(1, yielder, "function", "nil") or coroutine.yield
    local event, param = yielder()
    if event == "remote_event" and param.sender == pid and param.type == "hydra.window_closed" then return param.type, param.data
    elseif event == "remote_event" and param.sender == pid and param.type:match "^hydra.event." then return param.type:sub(13), param.data
    else return event, param end
end

function hydra.registerMetaClient()
    if not pid and not hydra.connect() then return nil, "Could not find Hydra service" end
    ipc.sendEvent(pid, "hydra.register_meta_client", {})
end

function hydra.getWindowList()
    if not pid and not hydra.connect() then return nil, "Could not find Hydra service" end
    return sync.lockGuard(ipcguard, function()
        local id = math.random()
        ipc.sendEvent(pid, "hydra.window_list", {})
        local event, param = ipc.receiveEvent(pid, "hydra.response", 5)
        if not event then return nil, "Timed out" end
        while param.type ~= "hydra.window_list" or param.id ~= id do
            event, param = ipc.receiveEvent(pid, "hydra.response", 5)
            if not event then return nil, "Timed out" end
        end
        if not param.ok then return nil, param.error end
        return param.windows
    end)
end

return hydra
