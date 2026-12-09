local ____lualib = require("typescript")
local __TS__Class = ____lualib.__TS__Class
local __TS__New = ____lualib.__TS__New
local ____exports = {}
local ____CCEvent = require("CCKit2/CCEvent")
local CCEvent = ____CCEvent.default
local hydra = require("hydra")
____exports.default = __TS__Class()
local CCHydraWindowManagerConnection = ____exports.default
CCHydraWindowManagerConnection.prototype.__name = "CCHydraWindowManagerConnection"
CCHydraWindowManagerConnection.name = "CCHydraWindowManagerConnection"
function CCHydraWindowManagerConnection.prototype.____constructor(self, app)
    self.windows = {}
    self.shiftDown = false
    if not hydra.connect() then
        error("Could not connect to Hydra service", 0)
    end
end
function CCHydraWindowManagerConnection.prototype.createWindow(self, forWindow, x, y, width, height, title, options)
    local win = hydra.create(
        x,
        y,
        width,
        height,
        title,
        options
    )
    self.windows[win] = forWindow
    return win
end
function CCHydraWindowManagerConnection.prototype.pullEvent(self)
    while true do
        do
            local event, param = hydra.pullEvent()
            if param.window ~= nil and not (self.windows[param.window] ~= nil) then
                goto __continue6
            end
            local retval = __TS__New(CCEvent)
            retval.phoenixEvent = {name = event, params = param}
            retval.timestamp = os.time()
            if event == "mouse_click" then
                local e = param
                if e.button == 1 then
                    retval.type = CCEvent.Type.LeftMouseDown
                elseif e.button == 2 then
                    retval.type = CCEvent.Type.RightMouseDown
                else
                    retval.type = CCEvent.Type.OtherMouseDown
                end
                retval.subtype = CCEvent.SubType.MouseEvent
                retval.locationInWindow = {x = e.x, y = e.y}
                retval.window = self.windows[e.window]
                retval.buttonNumber = e.button
                retval.clickCount = 1
            elseif event == "mouse_up" then
                local e = param
                if e.button == 1 then
                    retval.type = CCEvent.Type.LeftMouseUp
                elseif e.button == 2 then
                    retval.type = CCEvent.Type.RightMouseUp
                else
                    retval.type = CCEvent.Type.OtherMouseUp
                end
                retval.subtype = CCEvent.SubType.MouseEvent
                retval.locationInWindow = {x = e.x, y = e.y}
                retval.window = self.windows[e.window]
                retval.buttonNumber = e.button
            elseif event == "mouse_drag" then
                local e = param
                if e.button == 1 then
                    retval.type = CCEvent.Type.LeftMouseDragged
                elseif e.button == 2 then
                    retval.type = CCEvent.Type.RightMouseDragged
                else
                    retval.type = CCEvent.Type.OtherMouseDragged
                end
                retval.subtype = CCEvent.SubType.MouseEvent
                retval.locationInWindow = {x = e.x, y = e.y}
                retval.window = self.windows[e.window]
                retval.buttonNumber = e.button
            elseif event == "mouse_scroll" then
                local e = param
                retval.type = self.shiftDown and CCEvent.Type.HorizontalScrollWheel or CCEvent.Type.ScrollWheel
                retval.subtype = CCEvent.SubType.MouseEvent
                retval.locationInWindow = {x = e.x, y = e.y}
                retval.window = self.windows[e.window]
                retval.scrollDirection = e.direction and 1 or -1
            elseif event == "key" then
                local e = param
                retval.type = CCEvent.Type.KeyDown
                retval.window = self.windows[e.window]
                local ____retval_4 = retval
                local ____e_ctrlHeld_0
                if e.ctrlHeld then
                    ____e_ctrlHeld_0 = CCEvent.ModifierFlags.Ctrl
                else
                    ____e_ctrlHeld_0 = 0
                end
                local ____e_altHeld_1
                if e.altHeld then
                    ____e_altHeld_1 = CCEvent.ModifierFlags.Alt
                else
                    ____e_altHeld_1 = 0
                end
                local ____temp_3 = ____e_ctrlHeld_0 + ____e_altHeld_1
                local ____e_shiftHeld_2
                if e.shiftHeld then
                    ____e_shiftHeld_2 = CCEvent.ModifierFlags.Shift
                else
                    ____e_shiftHeld_2 = 0
                end
                ____retval_4.modifierFlags = ____temp_3 + ____e_shiftHeld_2
                retval.keyCode = e.keycode
                retval.isRepeat = e.isRepeat
                self.shiftDown = e.shiftHeld or e.keycode == 132 or e.keycode == 133
            elseif event == "key_up" then
                local e = param
                retval.type = CCEvent.Type.KeyUp
                retval.window = self.windows[e.window]
                local ____retval_9 = retval
                local ____e_ctrlHeld_5
                if e.ctrlHeld then
                    ____e_ctrlHeld_5 = CCEvent.ModifierFlags.Ctrl
                else
                    ____e_ctrlHeld_5 = 0
                end
                local ____e_altHeld_6
                if e.altHeld then
                    ____e_altHeld_6 = CCEvent.ModifierFlags.Alt
                else
                    ____e_altHeld_6 = 0
                end
                local ____temp_8 = ____e_ctrlHeld_5 + ____e_altHeld_6
                local ____e_shiftHeld_7
                if e.shiftHeld then
                    ____e_shiftHeld_7 = CCEvent.ModifierFlags.Shift
                else
                    ____e_shiftHeld_7 = 0
                end
                ____retval_9.modifierFlags = ____temp_8 + ____e_shiftHeld_7
                retval.keyCode = e.keycode
                self.shiftDown = e.shiftHeld and not (e.keycode == 132 or e.keycode == 133)
            elseif event == "char" then
                local e = param
                retval.type = CCEvent.Type.TextInput
                retval.window = self.windows[e.window]
                retval.characters = e.character
            elseif event == "paste" then
                local e = param
                retval.type = CCEvent.Type.TextInput
                retval.window = self.windows[e.window]
                retval.characters = e.text
            elseif event == "hydra.window_closed" then
                local e = param
                retval.type = CCEvent.Type.SystemDefined
                retval.subtype = CCEvent.SubType.WindowClosed
                retval.window = self.windows[e.window]
            else
                retval.type = CCEvent.Type.ApplicationDefined
                retval.extraParams = param
            end
            return retval
        end
        ::__continue6::
    end
end
return ____exports
