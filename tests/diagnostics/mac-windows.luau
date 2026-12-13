--[[
	Temporary, for the workflow's macOS diagnosis: 200 windows made and destroyed, with a pause before and after
	while the workflow counts the objects still alive in this process. Each pause starts by writing
	<marker>.<phase>, the marker path being the first argument.
]]
local fs = require("@Luwow/fs")
local task = require("@Luwow/task")
local os = require("@Noctua/os")
local udc = require("@Noctua/udc")

local marker: string = GlobalArgs[3]
local keeper = udc.createWindow({ Title = "keeper" })

local function pause(phase: string)
	os.collectGarbage("collect")
	task.wait(1)
	-- What the heaps keep for reuse is handed back, as the udc test does
	os.releaseMemory()
	fs.writeFile(`{marker}.{phase}`, "")
	task.wait(30)
end

task.spawn(function()
	pause("before")
	for _ = 1, 200 do
		local other = udc.createWindow({ Title = "round" })
		udc.createTextLabel({ Text = "label" }, other)
		other:Destroy()
	end
	pause("after")
	keeper:Destroy()
end)
