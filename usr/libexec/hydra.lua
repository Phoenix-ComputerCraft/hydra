local expect = require "system.expect"
local framebuffer = require "system.framebuffer"
local ipc = require "system.ipc"
local logger = require "system.log"
local process = require "system.process"
local sync = require "system.sync"
local terminal = require "system.terminal"
local util = require "system.util"

local log = logger.create("hydra", true, "/var/log/hydra.log")
log.info("Starting Hydra.")

local rootterm, termerr = terminal.openterm()
if not rootterm then
    log.critical("Could not open terminal:", termerr)
    error("Failed to open terminal: " .. termerr)
end
local term = framebuffer.framebuffer(rootterm, 1, 1, rootterm.getSize())
term.setVisible(false)
-- TODO: handle monitors
-- TODO: graphics mode
-- TODO: palette handling

local layers = {
    [-4] = sync.synctab(),
    [-3] = sync.synctab(),
    [-2] = sync.synctab(),
    [-1] = sync.synctab(),
    [0] = sync.synctab(),
    sync.synctab(),
    sync.synctab(),
    sync.synctab(),
}
for z = -4, 3 do layers[z](function(windows) windows.dirtyLevel = math.huge end) end
local selectedWindow, draggingWindow
local dirtyZ = math.huge
local defaultWinPosX, defaultWinPosY = 1, 1
local screenWidth, screenHeight = term.getSize()
local activeTitleBarColor = terminal.colors.yellow
local inactiveTitleBarColor = terminal.colors.lightGray
local activeTitleColor = terminal.colors.black
local inactiveTitleColor = terminal.colors.black
local serverPID = process.getpid()
local metaClients = {}
local minWinPosY = 1

local function createWindow(pid, x, y, width, height, title, options)
    if not x then
        x = defaultWinPosX
        defaultWinPosX = defaultWinPosX + 2
        if x + width + 2 > screenWidth then
            x = 1
            defaultWinPosX = 3
        end
    end
    if not y then
        y = defaultWinPosY
        defaultWinPosY = defaultWinPosY + 1
        if y + height + 2 > screenHeight then
            y = 1
            defaultWinPosY = 2
        end
    end
    y = math.max(y, minWinPosY)
    options.z = options.z or 0
    local win = {}
    if options.borderless then
        win.borderWin = framebuffer.framebuffer(term, x, y, width, height, false, true)
        win.renderWin = win.borderWin
    elseif options.utility then
        win.borderWin = framebuffer.framebuffer(term, x, y, width, height + 1, false, true)
        win.renderWin = framebuffer.window(win.borderWin, 1, 2, width, height)
    else
        win.borderWin = framebuffer.framebuffer(term, x, y, width + 2, height + 2, false, true)
        win.renderWin = framebuffer.window(win.borderWin, 2, 2, width, height)
    end
    win.visible = true
    win.enabled = true
    win.lock = sync.mutex.new()
    win.owner = pid
    win.title = title or "Window"
    win.options = options
    win.handle = setmetatable({}, {__name = "hydra.Window"})
    win.borderColor = terminal.colors.white
    win.created = os.time()
    -- TODO: we should probably enhance locking - allow processes to manually lock the window
    function win.__close(windows, i)
        table.remove(windows, i)
        for j = i, #windows do windows[windows[j]] = j end
        if win.options.z == -4 then
            windows.dirtyLevel = 1
            dirtyZ = -4
        else
            layers[-4](function(windows) windows.dirtyLevel = 1 dirtyZ = -4 end)
        end
        if selectedWindow == win then
            selectedWindow = windows[#windows]
            if selectedWindow then
                ipc.sendEvent(selectedWindow.owner, "hydra.window_activated", {window = selectedWindow.handle})
                if selectedWindow.owner ~= win.owner then
                    for p in pairs(metaClients) do
                        ipc.sendEvent(p, "hydra.active_application", {pid = selectedWindow.owner})
                    end
                end
            end
        end -- TODO: decide whether to make next window front
        for p in pairs(metaClients) do
            ipc.sendEvent(p, "hydra.window_destroyed", {pid = win.owner})
        end
        win = nil
    end
    function win.handle.close()
        if win == nil then return end
        layers[win.options.z](function(windows)
            win.__close(windows, windows[win])
            ipc.sendEvent(serverPID, "hydra.update", {})
        end)
    end
    function win.handle.getSize()
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then return win.renderWin.getSize()
        elseif win.gfxRenderWin then
            local w, h = win.gfxRenderWin.getSize()
            return math.floor(w / 6), math.floor(h / 9)
        else error("invalid state") end
    end
    function win.handle.getPosition()
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then return win.borderWin.getPosition()
        elseif win.gfxRenderWin then
            local x, y = win.gfxBorderWin.getPosition()
            return math.floor((x - 1) / 6) + 1, math.floor((y - 1) / 9) + 1
        else error("invalid state") end
    end
    function win.handle.getPaletteColor(color)
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then return win.renderWin.getPaletteColor(color)
        elseif win.gfxRenderWin then return win.gfxRenderWin.getPaletteColor(color)
        else error("invalid state") end
    end
    function win.handle.setPaletteColor(color, r, g, b)
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then win.renderWin.setPaletteColor(color, r, g, b)
        elseif win.gfxRenderWin then win.gfxRenderWin.setPaletteColor(color, r, g, b)
        else error("invalid state") end
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.reposition(x, y)
        if win == nil then error("attempt to use a closed window", 2) end
        y = math.max(y, minWinPosY)
        if win.renderWin then win.borderWin.reposition(x, y)
        elseif win.gfxRenderWin then win.gfxBorderWin.reposition((x - 1) * 6 + 1, (y - 1) * 9 + 1)
        else error("invalid state") end
        layers[-4](function(windows) windows.dirtyLevel = 1 dirtyZ = -4 end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.resize(w, h)
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if options.borderless then
                if win.renderWin then
                    win.borderWin.resize(w, h)
                elseif win.gfxRenderWin then
                    win.gfxBorderWin.resize(w * 6, h * 9)
                else error("invalid state") end
            elseif options.utility then
                if win.renderWin then
                    win.borderWin.resize(w, h + 1)
                    win.renderWin.resize(w, h)
                elseif win.gfxRenderWin then
                    win.gfxBorderWin.resize(w * 6, h * 9 + 9)
                    win.gfxRenderWin.resize(w * 6, h * 9)
                else error("invalid state") end
            else
                if win.renderWin then
                    win.borderWin.resize(w + 2, h + 2)
                    win.renderWin.resize(w, h)
                elseif win.gfxRenderWin then
                    win.gfxBorderWin.resize(w * 6 + 12, h * 9 + 18)
                    win.gfxRenderWin.resize(w * 6, h * 9)
                else error("invalid state") end
            end
        end)
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.write(text)
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then win.renderWin.write(text)
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.blit(text, fgs, bgs)
        if win == nil then error("attempt to use a closed window", 2) end
        if #text ~= #fgs or #fgs ~= #bgs then error("Arguments must be the same length", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then win.renderWin.blit(text, fgs, bgs)
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.clear()
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then win.renderWin.clear()
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.clearLine()
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then win.renderWin.clearLine()
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.getCursorPos()
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then return win.renderWin.getCursorPos()
        elseif win.gfxRenderWin then
            -- TODO: implement GFX text
        else error("invalid state") end
    end
    function win.handle.setCursorPos(x, y)
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then win.renderWin.setCursorPos(x, y)
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.getCursorBlink()
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then return win.renderWin.getCursorBlink()
        elseif win.gfxRenderWin then
            -- TODO: implement GFX text
        else error("invalid state") end
    end
    function win.handle.setCursorBlink(blink)
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then win.renderWin.setCursorBlink(blink)
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.isColor()
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then return win.renderWin.isColor()
        elseif win.gfxRenderWin then return true
        else error("invalid state") end
    end
    function win.handle.scroll(lines)
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then win.renderWin.scroll(lines)
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.getTextColor()
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then return win.renderWin.getTextColor()
        elseif win.gfxRenderWin then
            -- TODO: implement GFX text
        else error("invalid state") end
    end
    function win.handle.setTextColor(color)
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then return win.renderWin.setTextColor(color)
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
    end
    function win.handle.getBackgroundColor()
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then return win.renderWin.getBackgroundColor()
        elseif win.gfxRenderWin then
            -- TODO: implement GFX text
        else error("invalid state") end
    end
    function win.handle.setBackgroundColor(color)
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then return win.renderWin.setBackgroundColor(color)
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
    end
    function win.handle.getLine(y)
        if win == nil then error("attempt to use a closed window", 2) end
        if win.renderWin then return win.renderWin.getLine(y)
        elseif win.gfxRenderWin then return nil
        else error("invalid state") end
    end
    function win.handle.restoreCursor()
        if win == nil then error("attempt to use a closed window", 2) end
        sync.lockGuard(win.lock, function()
            if win.renderWin then win.renderWin.restoreCursor()
            elseif win.gfxRenderWin then
                -- TODO: implement GFX text
            else error("invalid state") end
        end)
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    -- TODO: *real* isVisible/setVisible
    function win.handle.isVisible()
        return win.visible
    end
    function win.handle.setVisible(visible)
        expect(1, visible, "boolean")
        sync.lockGuard(win.lock, function() win.visible = visible end)
        if visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.redraw()
        if win == nil then error("attempt to use a closed window", 2) end
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    win.handle.isColour = win.handle.isColor
    win.handle.getTextColour = win.handle.getTextColor
    win.handle.setTextColour = win.handle.setTextColor
    win.handle.getBackgroundColour = win.handle.getBackgroundColor
    win.handle.setBackgroundColour = win.handle.setBackgroundColor

    function win.handle.sendFront()
        if win == nil then error("attempt to use a closed window", 2) end
        layers[win.options.z](function(windows)
            local i = windows[win]
            table.remove(windows, i)
            for j = i, #windows do windows[windows[j]] = j end
            windows[#windows+1] = win
            windows[win] = #windows
            windows.dirtyLevel = math.min(windows.dirtyLevel, i)
            dirtyZ = math.min(dirtyZ, win.options.z)
            if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
        end)
    end
    function win.handle.sendBack()
        if win == nil then error("attempt to use a closed window", 2) end
        layers[win.options.z](function(windows)
            local i = windows[win]
            table.remove(windows, i)
            table.insert(windows, 1, win)
            for j = 2, i do windows[windows[j]] = j end
            windows[win] = 1
            windows.dirtyLevel = math.min(windows.dirtyLevel, 1)
            dirtyZ = math.min(dirtyZ, win.options.z)
            if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
        end)
    end
    function win.handle.sendFrontAndFocus()
        if win == nil then error("attempt to use a closed window", 2) end
        layers[win.options.z](function(windows)
            if selectedWindow ~= win then
                local i = windows[win]
                table.remove(windows, i)
                for j = i, #windows do windows[windows[j]] = j end
                windows[#windows+1] = win
                windows[win] = #windows
                windows.dirtyLevel = math.min(windows.dirtyLevel, i, selectedWindow and windows[selectedWindow] or math.huge)
                dirtyZ = math.min(dirtyZ, win.options.z, selectedWindow and selectedWindow.options.z or math.huge)
                if selectedWindow then ipc.sendEvent(selectedWindow.owner, "hydra.window_deactivated", {window = selectedWindow.handle}) end
                if not selectedWindow or selectedWindow.owner ~= win.owner then
                    for p in pairs(metaClients) do
                        ipc.sendEvent(p, "hydra.active_application", {pid = win.owner})
                    end
                end
                selectedWindow = win
                ipc.sendEvent(win.owner, "hydra.window_activated", {window = win.handle})
                if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
            end
        end)
    end
    function win.handle.getBorderColor()
        if win == nil then error("attempt to use a closed window", 2) end
        return win.borderColor
    end
    function win.handle.setBorderColor(color)
        if win == nil then error("attempt to use a closed window", 2) end
        expect(1, color, "number")
        win.borderColor = color
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.setTitle(str)
        if win == nil then error("attempt to use a closed window", 2) end
        expect(1, str, "string")
        win.title = str
        layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        if win.visible then ipc.sendEvent(serverPID, "hydra.update", {}) end
    end
    function win.handle.isWindowVisible()
        return win.enabled
    end
    function win.handle.setWindowVisible(visible)
        expect(1, visible, "boolean")
        win.enabled = visible
        if visible then
            layers[win.options.z](function(windows) windows.dirtyLevel = math.min(windows.dirtyLevel, windows[win]) dirtyZ = math.min(dirtyZ, win.options.z) end)
        else
            layers[-4](function(windows) windows.dirtyLevel = 1 dirtyZ = -4 end)
        end
        ipc.sendEvent(serverPID, "hydra.update", {})
    end

    win.renderWin.setBackgroundColor(terminal.colors.white)
    win.renderWin.setTextColor(terminal.colors.black)
    if options.transparent then
        local sp = (" "):rep(width)
        for yy = 1, height do
            win.renderWin.setCursorPos(1, yy)
            win.renderWin.blit(sp, sp, sp)
        end
    else win.renderWin.clear() end

    for p in pairs(metaClients) do
        ipc.sendEvent(p, "hydra.window_created", {pid = win.owner})
    end

    layers[win.options.z](function(windows)
        windows[#windows+1] = win
        windows[win] = #windows
        windows.dirtyLevel = math.min(windows.dirtyLevel, #windows)
        dirtyZ = math.min(dirtyZ, win.options.z)
    end)
    return win
end

local function redraw()
    --log.debug("Redraw start: dirtyZ = " .. dirtyZ)
    local dz = dirtyZ
    dirtyZ = math.huge
    local fullrender = false
    for z = dz, 3 do
        layers[z](function(windows)
            --log.debug("layers[" .. z .. "].dirtyLevel = " .. windows.dirtyLevel)
            if windows.dirtyLevel == 1 and z == -4 then fullrender = true term.setBackgroundColor(terminal.colors.black) term.clear() end
            for i = z == dz and windows.dirtyLevel or 1, #windows do
                local win = windows[i]
                if win.enabled then
                    sync.lockGuard(win.lock, function()
                        if win.borderWin then
                            if win.options.utility then
                                local w, h = win.borderWin.getSize()
                                win.borderWin.setCursorPos(1, 1)
                                win.borderWin.setBackgroundColor(selectedWindow == win and activeTitleBarColor or inactiveTitleBarColor)
                                win.borderWin.setTextColor(selectedWindow == win and activeTitleColor or inactiveTitleColor)
                                win.borderWin.clearLine()
                                win.borderWin.setTextColor(win.options.closable and terminal.colors.red or terminal.colors.lightGray)
                                win.borderWin.write("\7")
                                win.borderWin.setTextColor(win.options.minimizable and terminal.colors.orange or terminal.colors.lightGray)
                                win.borderWin.write("\7")
                                win.borderWin.setTextColor(win.options.resizable and terminal.colors.green or terminal.colors.lightGray)
                                win.borderWin.write("\7")
                                local title = win.title
                                if #win.title > w - 8 then title = win.title:sub(1, w - 11) .. "..." end
                                win.borderWin.setCursorPos(math.floor((w - #title) / 2) + 1, 1)
                                win.borderWin.setTextColor(selectedWindow == win and activeTitleColor or inactiveTitleColor)
                                win.borderWin.write(title)
                            elseif not win.options.borderless then
                                local w, h = win.borderWin.getSize()
                                win.borderWin.setCursorPos(1, 1)
                                win.borderWin.setBackgroundColor(selectedWindow == win and activeTitleBarColor or inactiveTitleBarColor)
                                win.borderWin.setTextColor(selectedWindow == win and activeTitleColor or inactiveTitleColor)
                                win.borderWin.clearLine()
                                -- TODO: fully fix transparency
                                win.borderWin.blit("\x81", fullrender and "!" or " ", ("%x"):format(win.borderWin.getBackgroundColor()))
                                win.borderWin.setTextColor(win.options.closable and terminal.colors.red or terminal.colors.lightGray)
                                win.borderWin.write("\7")
                                win.borderWin.setTextColor(win.options.minimizable and terminal.colors.orange or terminal.colors.lightGray)
                                win.borderWin.write("\7")
                                win.borderWin.setTextColor(win.options.resizable and terminal.colors.green or terminal.colors.lightGray)
                                win.borderWin.write("\7")
                                win.borderWin.setCursorPos(w, 1)
                                win.borderWin.blit("\x82", fullrender and "!" or " ", ("%x"):format(win.borderWin.getBackgroundColor()))
                                local title = win.title
                                if #win.title > w - 10 then title = win.title:sub(1, w - 13) .. "..." end
                                win.borderWin.setCursorPos(math.floor((w - #title) / 2) + 1, 1)
                                win.borderWin.setTextColor(selectedWindow == win and activeTitleColor or inactiveTitleColor)
                                win.borderWin.write(title)
                                win.borderWin.setBackgroundColor(win.borderColor)
                                for y = 2, h - 1 do
                                    win.borderWin.setCursorPos(1, y)
                                    win.borderWin.write(" ")
                                    win.borderWin.setCursorPos(w, y)
                                    win.borderWin.write(" ")
                                end
                                win.borderWin.setCursorPos(1, h)
                                win.borderWin.setBackgroundColor(terminal.colors.black)
                                win.borderWin.setTextColor(win.borderColor)
                                win.borderWin.blit("\x8B" .. ("\x8F"):rep(w - 2) .. "\x87", ("%x"):format(win.borderColor):rep(w), (" "):rep(w))
                            end
                            --log.debug("Redrawing window [" .. z .. ":" .. i .. "]")
                            win.borderWin.setVisible(true, false)
                            win.borderWin.redraw(true)
                            win.renderWin.restoreCursor()
                            win.borderWin.setTextColor(win.renderWin.getTextColor())
                            win.borderWin.setVisible(false)
                        elseif win.gfxBorderWin then
                            -- TODO: draw border
                            win.gfxBorderWin.redraw()
                        end
                    end)
                end
            end
            windows.dirtyLevel = math.huge
        end)
    end
    if selectedWindow and selectedWindow.borderWin then
        selectedWindow.borderWin.setVisible(true, false)
        selectedWindow.renderWin.restoreCursor()
        selectedWindow.borderWin.setVisible(false)
        term.setTextColor(selectedWindow.renderWin.getTextColor())
    else term.setCursorBlink(false) end
    term.setVisible(true)
    term.setVisible(false)
end

local function handleWindowMouseEvent(windows, event, param)
    for i = #windows, 1, -1 do
        local win = windows[i]
        if win.gfxBorderWin then
            -- TODO
        elseif win.borderWin then
            local x, y = win.borderWin.getPosition()
            local w, h = win.borderWin.getSize()
            if param.x >= x and param.x < x + w and param.y >= y and param.y < y + h then
                if event == "mouse_click" then
                    if selectedWindow ~= win then
                        table.remove(windows, i)
                        for j = i, #windows do windows[windows[j]] = j end
                        windows[#windows+1] = win
                        windows[win] = #windows
                        windows.dirtyLevel = math.min(windows.dirtyLevel, i, selectedWindow and windows[selectedWindow] or math.huge)
                        dirtyZ = math.min(dirtyZ, win.options.z, selectedWindow and selectedWindow.options.z or math.huge)
                        if selectedWindow then ipc.sendEvent(selectedWindow.owner, "hydra.window_deactivated", {window = selectedWindow.handle}) end
                        if not selectedWindow or selectedWindow.owner ~= win.owner then
                            for p in pairs(metaClients) do
                                ipc.sendEvent(p, "hydra.active_application", {pid = win.owner})
                            end
                        end
                        selectedWindow = win
                        ipc.sendEvent(win.owner, "hydra.window_activated", {window = win.handle})
                    end
                end
                if event == "mouse_click" and param.y == y and not win.options.borderless then
                    if win.options.utility then
                        if param.x == x then
                            ipc.sendEvent(win.owner, "hydra.window_closed", {window = win.handle})
                            --win.__close(windows, i)
                            return true
                        elseif param.x == x + 1 then
                            -- TODO: minimize
                            return true
                        elseif param.x == x + 2 then
                            -- TODO: maximize
                            return true
                        end
                    else
                        if param.x == x + 1 then
                            ipc.sendEvent(win.owner, "hydra.window_closed", {window = win.handle})
                            --win.__close(windows, i)
                            return true
                        elseif param.x == x + 2 then
                            -- TODO: minimize
                            return true
                        elseif param.x == x + 3 then
                            -- TODO: maximize
                            return true
                        end
                    end
                    win.dragOffset = param.x - x
                    draggingWindow = win
                elseif event == "mouse_click" and param.y == y + h - 1 and win.options.resizable and not win.options.utility then
                    -- TODO: resize
                elseif event == "mouse_click" and param.x == x and win.options.resizable and not win.options.utility then
                    -- TODO: resize
                elseif event == "mouse_click" and param.x == x + w - 1 and win.options.resizable and not win.options.utility then
                    -- TODO: resize
                else
                    param.x = param.x - x + ((win.options.borderless or win.options.utility) and 1 or 0)
                    param.y = param.y - y + (win.options.borderless and 1 or 0)
                    param.window = win.handle
                    ipc.sendEvent(win.owner, "hydra.event." .. event, param)
                end
                return true
            end
        end
    end
    return false
end

ipc.register("hydra")
terminal.termctl({raw = true, cbreak = false, echo = false, keypad = true})

while true do
    local event, param = coroutine.yield()
    if event == "remote_event" then
        if param.type == "hydra.update" then
            local ok, err = pcall(redraw)
            if not ok then log.error("Failed to redraw: " .. err) end
        elseif param.type == "hydra.create" then
            local ok, err = pcall(function()
                expect(1, param.data, "table")
                expect.field(param.data, "x", "number", "nil")
                expect.field(param.data, "y", "number", "nil")
                expect.field(param.data, "width", "number")
                expect.field(param.data, "height", "number")
                expect.field(param.data, "title", "string", "nil")
                expect.field(param.data, "options", "table", "nil")
                local win = createWindow(param.sender, param.data.x, param.data.y, param.data.width, param.data.height, param.data.title, param.data.options or {})
                log.info("Created new window for PID " .. param.sender)
                ipc.sendEvent(param.sender, "hydra.response", {type = param.type, id = param.data.id, ok = true, window = win.handle})
                redraw()
            end)
            if not ok then ipc.sendEvent(param.sender, "hydra.response", {type = param.type, id = param.data.id, ok = false, error = err}) end
        elseif param.type == "hydra.register_meta_client" then
            metaClients[param.sender] = true
        elseif param.type == "hydra.set_min_y" then
            minWinPosY = param.data.y or 1
        elseif param.type == "hydra.window_list" then
            local wins = {}
            for z = -4, 3 do
                layers[z](function(windows)
                    for i, win in ipairs(windows) do
                        local wx, wy = win.handle.getPosition()
                        local ww, wh = win.handle.getSize()
                        local function activate()
                            win.handle.sendFrontAndFocus()
                        end
                        debug.protect(activate)
                        wins[#wins+1] = {z = z, title = win.title, borderless = win.borderWin == win.renderWin, owner = win.owner, visible = win.enabled, created = win.created, position = {x = wx, y = wy}, size = {width = ww, height = wh}, activate = activate}
                        if win == selectedWindow then wins.selectedWindow = #wins end
                    end
                end)
            end
            ipc.sendEvent(param.sender, "hydra.response", {type = param.type, id = param.data.id, ok = true, windows = wins})
        else
            ipc.sendEvent(param.sender, "hydra.response", {type = param.type, id = param.data.id, ok = false, error = "Unknown request type"})
        end
    elseif event == "key" or event == "key_up" or event == "char" or event == "paste" then
        if selectedWindow then
            param.window = selectedWindow.handle
            --log.debug(tostring(param.window))
            ipc.sendEvent(selectedWindow.owner, "hydra.event." .. event, param)
        end
    elseif event == "mouse_click" or event == "mouse_up" or event == "mouse_drag" or event == "mouse_scroll" then
        if draggingWindow then
            local win = draggingWindow
            if event == "mouse_drag" and win.dragOffset then
                if win.borderWin then win.borderWin.reposition(param.x - win.dragOffset, param.y)
                elseif win.gfxBorderWin then win.gfxBorderWin.reposition(param.x - win.dragOffset, param.y) end
                layers[-4](function(windows) windows.dirtyLevel = 1 dirtyZ = -4 end)
            elseif event == "mouse_up" and win.dragOffset then
                win.dragOffset = nil
                draggingWindow = nil
            end
        else
            for z = 3, -4, -1 do
                if layers[z](function(windows) return handleWindowMouseEvent(windows, event, param) end) then break end
            end
        end
        if dirtyZ < math.huge then redraw() end
    end
end
