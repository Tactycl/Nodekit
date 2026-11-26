const UserInputService = game:GetService("UserInputService")

local Controller = {}

local enabled = false
local generation = 0
local connections = {}
local typingConnection
local typingReleaseInput

local function sameInput(first, second)
	return first ~= nil and (first == second
		or first.UserInputType == second.UserInputType and first.KeyCode == second.KeyCode)
end

local function watchTextBox(focused)
	if typingConnection then
		typingConnection:Disconnect()
		typingConnection = nil
	end

	if focused then
		typingConnection = focused.FocusLost:Connect(function(_, input)
			if input then
				typingReleaseInput = input
			end
		end)
	end
end

function Controller:enableTypingTracking()
	if enabled then
		return self
	end

	enabled = true
	generation += 1

	connections[#connections + 1] = UserInputService.TextBoxFocused:Connect(watchTextBox)
	connections[#connections + 1] = UserInputService.InputEnded:Connect(function(input)
		if not sameInput(typingReleaseInput, input) then
			return
		end

		local revision = generation
		local released = typingReleaseInput
		task.defer(function()
			if revision == generation and typingReleaseInput == released then
				typingReleaseInput = nil
			end
		end)
	end)

	connections[#connections + 1] = UserInputService.WindowFocusReleased:Connect(function()
		typingReleaseInput = nil
	end)

	watchTextBox(UserInputService:GetFocusedTextBox())
	return self
end

function Controller:disableTypingTracking()
	enabled = false
	generation += 1

	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)

	if typingConnection then
		typingConnection:Disconnect()
		typingConnection = nil
	end

	typingReleaseInput = nil
	return self
end

function Controller:getFocusedTextBox()
	return UserInputService:GetFocusedTextBox()
end

function Controller:isTypingInput(input)
	return sameInput(typingReleaseInput, input)
end

return Controller
