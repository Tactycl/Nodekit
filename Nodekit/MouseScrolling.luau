const RunService = game:GetService("RunService")
const GuiService = game:GetService("GuiService")
const UserInputService = game:GetService("UserInputService")

-- One gesture per dispatcher. DWScrollingFrame opts in; native wheel,
-- scrollbar, touch and controller scrolling continue to own their input.
local MouseScrolling = {}
MouseScrolling.__index = MouseScrolling
local DRAG_THRESHOLD = 6
local FOLLOW_SPEED = 40
local SETTLE_DISTANCE = 0.1

local function scrollLimits(frame)
	local instance = frame._instance
	local canvas, window = instance.AbsoluteCanvasSize, instance.AbsoluteWindowSize
	local direction = instance.ScrollingDirection
	return direction ~= Enum.ScrollingDirection.Y and math.max(0, canvas.X - window.X) or 0,
		direction ~= Enum.ScrollingDirection.X and math.max(0, canvas.Y - window.Y) or 0
end

local function onScrollBar(frame, position, maxX, maxY)
	local instance = frame._instance
	local thickness = instance.ScrollBarThickness
	if thickness <= 0 then return false end
	local offset = position - instance.AbsolutePosition
	local size = instance.AbsoluteSize
	if maxY > 0 then
		local left = instance.VerticalScrollBarPosition == Enum.VerticalScrollBarPosition.Left
		if left and offset.X < thickness or not left and offset.X >= size.X - thickness then return true end
	end
	return maxX > 0 and offset.Y >= size.Y - thickness
end

function MouseScrolling:create(dispatcher)
	return setmetatable({ _dispatcher = dispatcher }, MouseScrolling)
end

function MouseScrolling:_valid(frame)
	local dispatcher = self._dispatcher
	local director = dispatcher and dispatcher._director
	if not director or not dispatcher._enabled or director._transitionInProgress
		or GuiService.MenuIsOpen or self._windowUnfocused then return false end
	local current = frame
	while current do
		if current._isDestroyed or current._eventVisible == false or current._eventsEnabled == false
			or current._scrollCulled or current._instance:IsA("ScreenGui") and not current._instance.Enabled then return false end
		if current == director.froot then
			return frame._instance.ScrollingEnabled and frame._instance.Interactable
		end
		local parent = current._parent
		if parent then
			-- A popup can take over the same root during a held gesture.
			for _, sibling in parent:getRenderList() do
				if sibling == current then break end
				if sibling._eventVisible ~= false and type(sibling.isBlockingEventPropagation) == "function"
					and sibling:isBlockingEventPropagation() then return false end
			end
		end
		current = parent
	end
	return false
end

function MouseScrolling:_disconnect()
	if self._connection then self._connection:Disconnect(); self._connection = nil end
end

function MouseScrolling:cancel()
	local gesture = self._gesture
	self:_disconnect()
	if gesture and not gesture.released then
		-- Retain consumption until MouseButton1 ends so releasing over a new
		-- button/scene cannot activate it after a cancelled drag.
		if not gesture.cancelled then self._dispatcher:_cancelMousePress(gesture.input, gesture.position) end
		gesture.active = true
		gesture.cancelled = true
		gesture.frame = nil
	else
		self._gesture = nil
	end
end

function MouseScrolling:begin(hit, input, position)
	self:cancel()
	self._gesture = nil
	local current = hit
	while current do
		-- Text selection and slider-thumb dragging keep their original behavior.
		if current._eventIsTextBox or current._mouseDragScrolling == false
			or current._types and table.find(current._types, "DWSlider") then return end
		if current._mouseDragScrolling then
			if not self:_valid(current) then return end
			local maxX, maxY = scrollLimits(current)
			if onScrollBar(current, position, maxX, maxY) then return end
			if maxX > 0 or maxY > 0 then
				self._gesture = { frame = current, input = input, start = position, position = position,
					lastPosition = position, target = current._instance.CanvasPosition }
				return
			end
		end
		current = current._parent
	end
end

function MouseScrolling:move(position)
	local gesture = self._gesture
	if not gesture or gesture.released then return false end
	if gesture.cancelled then return true end
	if not self:_valid(gesture.frame) then
		self:cancel()
		return true
	end
	gesture.position = position
	if not gesture.active then
		local maxX, maxY = scrollLimits(gesture.frame)
		local delta = position - gesture.start
		local dx, dy = maxX > 0 and delta.X or 0, maxY > 0 and delta.Y or 0
		if dx * dx + dy * dy < DRAG_THRESHOLD * DRAG_THRESHOLD then return false end
		gesture.active = true
		-- Cancel the original button before suppressing subsequent pointer
		-- releases/clicks, including DWButton's release-based activation.
		self._dispatcher:_cancelMousePress(gesture.input, position)
		if self._gesture ~= gesture or not self:_valid(gesture.frame) then self:cancel(); return true end
		gesture.frame._instance:ResetScrollVelocity()
		gesture.target = gesture.frame._instance.CanvasPosition
		gesture.lastWritten = gesture.target
		self._connection = RunService.RenderStepped:Connect(function(dt) self:_step(dt) end)
	end
	return true
end

function MouseScrolling:_step(dt)
	local gesture = self._gesture
	if not gesture or gesture.cancelled then self:_disconnect(); return end
	if not self:_valid(gesture.frame) or not gesture.released
		and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then self:cancel(); return end
	local instance = gesture.frame._instance
	local position = instance.CanvasPosition
	-- An external CanvasPosition write (wheel, navigation, script or layout)
	-- takes ownership immediately instead of fighting the smoothing tail.
	if gesture.lastWritten and position ~= gesture.lastWritten then self:cancel(); return end
	local delta = gesture.lastPosition - gesture.position
	gesture.lastPosition = gesture.position
	local maxX, maxY = scrollLimits(gesture.frame)
	local direction = instance.ScrollingDirection
	local target = Vector2.new(direction ~= Enum.ScrollingDirection.Y and math.clamp(gesture.target.X + delta.X, 0, maxX) or position.X,
		direction ~= Enum.ScrollingDirection.X and math.clamp(gesture.target.Y + delta.Y, 0, maxY) or position.Y)
	gesture.target = target
	local nextPosition = position:Lerp(target, 1 - math.exp(-FOLLOW_SPEED * dt))
	local settled = (target - nextPosition).Magnitude <= SETTLE_DISTANCE
	if settled then nextPosition = target end
	if nextPosition ~= position then instance.CanvasPosition = nextPosition end
	if self._gesture ~= gesture or gesture.cancelled then return end
	gesture.lastWritten = instance.CanvasPosition
	if settled and gesture.released then self._gesture = nil; self:_disconnect() end
end

function MouseScrolling:finish(input, position)
	local gesture = self._gesture
	if not gesture or gesture.input ~= input or gesture.released then return false end
	local consumed = self:move(position)
	if self._gesture == gesture and consumed and not gesture.cancelled then
		gesture.released = true
	else
		self._gesture = nil
		self:_disconnect()
	end
	return consumed
end

function MouseScrolling:bind(connections)
	connections[#connections + 1] = UserInputService.WindowFocusReleased:Connect(function()
		self._windowUnfocused = true
		self:cancel()
	end)
	connections[#connections + 1] = UserInputService.WindowFocused:Connect(function() self._windowUnfocused = false end)
end

function MouseScrolling:destroy()
	self:cancel()
	self._gesture = nil
	self._dispatcher = nil
end

return MouseScrolling
