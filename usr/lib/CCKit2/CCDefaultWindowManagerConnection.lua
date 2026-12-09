local ____lualib = require("typescript")
local __TS__New = ____lualib.__TS__New
local ____exports = {}
local ____CCHydraWindowManagerConnection = require("CCKit2/CCHydraWindowManagerConnection")
local CCHydraWindowManagerConnection = ____CCHydraWindowManagerConnection.default
function ____exports.default(self, app)
    return __TS__New(CCHydraWindowManagerConnection, app)
end
return ____exports
