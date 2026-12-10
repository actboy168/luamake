local action = require "action"
local up_to_date = require "up_to_date"

if up_to_date.is_up_to_date() then
    action.build()
else
    action.init()
    action.import()
    action.generate()
    action.build()
end
