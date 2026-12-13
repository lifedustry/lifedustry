--[[
    command.lua — static command descriptions used by the help command.

    The actual runtime command registry lives in src/core/command.lua; this
    table only holds the help text.
]]
local command = {}

-- "help" lists every command that exposes a `help` string.
command.help = {
    help = "help - help is for listing all command",
    run = function()
        print("List of all avaible command:\n")
        for _, v in pairs(command) do
            print(v.help)
        end
    end
}

return command
