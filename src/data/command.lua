local command = {}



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