--[[
	UDC releases what windows and controls hold once they're gone. The windows are never shown.

	Luau references are checked with weak tables: a handler captures a sentinel, and the sentinel must be
	collected. Native memory is checked with os.memoryUsage, after the message loop had time to free it.
]]
local t = require("./harness")
local fs = require("@Luwow/fs")
local task = require("@Luwow/task")
local os = require("@Noctua/os")
local udc = require("@Noctua/udc")

local folder: string = GlobalArgs[3]

local function collected(tracked: { [any]: boolean }): boolean
	os.collectGarbage("collect")
	return next(tracked) == nil
end

local function weak(): { [any]: boolean }
	return setmetatable({}, { __mode = "k" }) :: any
end

local window = udc.createWindow({ Title = "udc tests" })

-- A descriptor that raises after a handler was read, the handler captures a sentinel
local function refused(create: any, descriptor: { [string]: any }, handler: string)
	local tracked = weak()
	local function attempt()
		local sentinel = {}
		tracked[sentinel] = true
		local fields = table.clone(descriptor)
		fields[handler] = function()
			return sentinel
		end
		local ok = pcall(create, fields, window)
		assert(not ok, "the descriptor should have been refused")
	end
	attempt()
	assert(collected(tracked), `the {handler} handler is still referenced`)
end

t.check("a View's refused descriptor releases its handlers", function()
	refused(udc.createView, { OnLeft = 5 }, "OnEnter")
end)

t.check("a TextButton's refused descriptor releases its handlers", function()
	refused(udc.createTextButton, { HoverColor = "not a color" }, "OnPressed")
end)

t.check("a TextInput's refused descriptor releases its handlers", function()
	refused(udc.createTextInput, { OnSubmitted = 5 }, "OnChanged")
end)

t.check("an ImageButton's refused descriptor releases its handlers", function()
	refused(udc.createImageButton, { Size = vector.create(10, 10), HoverColor = "not a color" }, "OnEnter")
end)

t.check("a window's refused descriptor releases its owner and handlers", function()
	local tracked = weak()
	local function attempt()
		local owner = udc.createWindow({ Title = "owner" })
		local sentinel = {}
		tracked[owner] = true
		tracked[sentinel] = true
		local ok = pcall(udc.createWindow, { Title = "refused", Owner = owner, Modal = 5 })
		assert(not ok, "the descriptor with an Owner should have been refused")
		-- Without an owner nothing else closes it, and a window left open keeps the script from ending
		ok = pcall(udc.createWindow, { Title = "refused", OnCloseRequested = function()
			return sentinel
		end, OnClose = 5 })
		assert(not ok, "the descriptor with handlers should have been refused")
		owner:Destroy()
	end
	attempt()
	assert(collected(tracked), "the owner or the handler is still referenced")
end)

t.check("Hide hides a window that keeps its controls, Close is gone", function()
	local closed = 0
	local other = udc.createWindow({ Title = "hidden", OnClose = function()
		closed += 1
	end })
	local label = udc.createTextLabel({ Text = "kept" }, other)
	assert(not pcall(function()
		return (other :: any).Close
	end), "Close should be gone")
	other:Hide()
	t.equal(other.Visible, false, "Visible")
	t.equal(label.Text, "kept", "the label's Text")
	-- It was never shown, so it wasn't closed
	t.equal(closed, 0, "OnClose calls")
	other:Destroy()
	t.equal(closed, 0, "OnClose calls after Destroy")
	assert(label.Destroyed, "Destroy should destroy the label")
end)

t.check("a destroyed control releases its handlers and signals", function()
	local tracked = weak()
	local function make()
		local sentinel = {}
		tracked[sentinel] = true
		local button = udc.createTextButton({ OnActivated = function()
			return sentinel
		end }, window)
		button:BindToPropertyChanged("Text"):Connect(function()
			return sentinel
		end)
		button:Destroy()
	end
	make()
	assert(collected(tracked), "a handler is still referenced")
end)

t.check("a destroyed window releases its controls", function()
	local tracked = weak()
	local function make()
		local other = udc.createWindow({ Title = "other", OnClose = function() end })
		local view = udc.createView({}, other)
		local button = udc.createTextButton({ OnActivated = function()
			return view
		end }, view)
		tracked[other] = true
		tracked[view] = true
		tracked[button] = true
		other:Destroy()
	end
	make()
	assert(collected(tracked), "the window or a control is still referenced")
end)

-- A grey 512 by 512 BMP, 1 MB once decoded
local function writeImage(path: string, shade: number)
	local size = 512
	local pixels = size * size * 4
	local image = buffer.create(54 + pixels)
	buffer.writestring(image, 0, "BM")
	buffer.writeu32(image, 2, 54 + pixels)
	buffer.writeu32(image, 10, 54)
	buffer.writeu32(image, 14, 40)
	buffer.writei32(image, 18, size)
	buffer.writei32(image, 22, size)
	buffer.writeu16(image, 26, 1)
	buffer.writeu16(image, 28, 32)
	buffer.writeu32(image, 34, pixels)
	buffer.fill(image, 54, shade)
	fs.writeFile(path, image)
end

local kept = (function()
	local other = udc.createWindow({ Title = "kept" })
	local label = udc.createTextLabel({ Text = "kept" }, other)
	other:Destroy()
	return label
end)()

-- Windows are freed by the message loop, which runs once this first part is done
task.spawn(function()
	os.collectGarbage("collect")
	task.wait(0.2)

	t.check("a destroyed control can still be used once its window is freed", function()
		assert(kept.Destroyed, "the label should be destroyed")
		kept:Destroy()
		t.equal(tostring(kept), "TextLabel", "tostring")
		assert(not pcall(function()
			return (kept :: any).Text
		end), "a destroyed label's Text should raise")
	end)

	-- private is nil where the system doesn't tell
	local function privateBytes(): number?
		os.collectGarbage("collect")
		task.wait(0.3)
		return os.releaseMemory().private
	end

	-- On macOS the allocator keeps the pages AppKit's freed window allocations were spread over, far
	-- more than the few KB a window leaking would add, while every window object is freed, so it's windows only for now.
	if os.platform() == "windows" then
		t.check("destroyed windows free their native windows", function()
			local function rounds(count: number)
				for _ = 1, count do
					local other = udc.createWindow({ Title = "round" })
					udc.createTextLabel({ Text = "label" }, other)
					other:Destroy()
				end
			end
			rounds(300)
			local before = privateBytes()
			if not before then
				return
			end
			rounds(1000)
			local grown = (privateBytes() :: number) - before
			assert(grown < 1000 * 1500, `1000 windows grew the memory by {grown // 1024} KB`)
		end)
	end

	-- The same for the decoder's freed allocations on macOS
	if os.platform() == "windows" then
		t.check("a destroyed window frees the images it showed", function()
			local paths = {}
			for i = 1, 20 do
				paths[i] = `{folder}/udc-image{i}.bmp`
				writeImage(paths[i], i * 10)
			end
			local before = privateBytes()
			if before then
				local function show()
					local other = udc.createWindow({ Title = "images" })
					local label = udc.createImageLabel({ Size = vector.create(512, 512) }, other)
					for _, path in paths do
						label.Image = path
						t.equal(label.ImageSize.x, 512, "the image's width")
					end
					other:Destroy()
				end
				show()
				local grown = (privateBytes() :: number) - before
				-- The 20 images take 20 MB decoded
				assert(grown < 8 * 1024 * 1024, `the images left {grown // 1024} KB behind`)
			end
			for _, path in paths do
				fs.remove(path)
			end
		end)
	end

	window:Destroy()
	t.done()
end)
