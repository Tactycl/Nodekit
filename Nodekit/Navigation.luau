const UserInputService = game:GetService("UserInputService")
const GuiService = game:GetService("GuiService")
const RunService = game:GetService("RunService")
const NodeRegistry = require("./Node/NodeRegistry")
const Event = require("./Event")
const safeCall = require("./util/safeCall")
const Controller = require("./Controller")

local Navigation = {}
Navigation.__index = Navigation

const DIRECTIONS = {
	[Enum.KeyCode.DPadUp] = "Up",
	[Enum.KeyCode.DPadDown] = "Down",
	[Enum.KeyCode.DPadLeft] = "Left",
	[Enum.KeyCode.DPadRight] = "Right",
}
const REPEAT_DELAY = 0.4
const REPEAT_INTERVAL = 0.1
const STICK_DEADZONE = 0.55
const SCROLL_STICK_DEADZONE = 0.2
const SCROLL_SPEED = 1.5

-- Native PlayerGui navigation would add its own selection image and compete
-- with these input handlers. CoreGui navigation is left to Roblox.
local nativeOwners = 0
local nativeSettings
local function acquireNativeNavigation()
	if nativeOwners == 0 then
		nativeSettings = { GuiService.AutoSelectGuiEnabled, GuiService.GuiNavigationEnabled }
		GuiService.AutoSelectGuiEnabled = false
		GuiService.GuiNavigationEnabled = false
		if NodeRegistry.fromInstance(GuiService.SelectedObject) then
			GuiService.SelectedObject = nil
		end
	end
	nativeOwners += 1
end

local function releaseNativeNavigation()
	nativeOwners -= 1
	if nativeOwners == 0 then
		if GuiService.AutoSelectGuiEnabled == false then
			GuiService.AutoSelectGuiEnabled = nativeSettings[1]
		end
		if GuiService.GuiNavigationEnabled == false then
			GuiService.GuiNavigationEnabled = nativeSettings[2]
		end
		nativeSettings = nil
	end
end

local function bounds(node)
	local position, size = node._eventAbsolutePosition, node._eventAbsoluteSize
	return position.X, position.Y, position.X + size.X, position.Y + size.Y
end

local function overlaps(x1, y1, x2, y2, a1, b1, a2, b2)
	return x2 > a1 and x1 < a2 and y2 > b1 and y1 < b2
end

local function isScrolling(node)
	return node._instance:IsA("ScrollingFrame")
end

local function selectionKind(node)
	if node._metaReadable.Selected or node._eventIsTextBox then return 0 end
	return isScrolling(node) and 1 or 2
end

local function blocksEvents(node)
	return type(node.isBlockingEventPropagation) == "function" and node:isBlockingEventPropagation() == true
end

local function isVisible(node)
	return node._isDestroyed ~= true and node._requestedVisible ~= false
		and node._eventsEnabled ~= false
		and (not node._metaReadable.Enabled or node._instance.Enabled)
end

local function eligible(node, allowScroll)
	if not node or not node._isGuiObject or not node._instance.Selectable then
		return false
	end
	local x1, y1, x2, y2 = bounds(node)
	if not (x2 > x1 and y2 > y1) then
		return false
	end
	local culled, hasScroll = false, false
	local current = node
	while current do
		if not isVisible(current) then
			return false
		end
		culled = culled or current._scrollCulled == true or current._visibilityCulled == true
		if current ~= node and current._isGuiObject then
			local scrolling = isScrolling(current)
			hasScroll = hasScroll or scrolling
			if current._eventClipsDescendants or current._eventIsCanvasGroup or scrolling then
				local a1, b1, a2, b2 = bounds(current)
				if scrolling then
					local window = current._instance.AbsoluteWindowSize
					a2, b2 = a1 + window.X, b1 + window.Y
				end
				if allowScroll and scrolling then
					-- Test the target's potential visible area after scrolling,
					-- so outer clips and the screen still constrain its viewport.
					local direction = current._instance.ScrollingDirection
					if direction == Enum.ScrollingDirection.Y then
						x1, x2 = math.max(x1, a1), math.min(x2, a2:: number)
					else
						x1, x2 = a1, a2
					end
					if direction == Enum.ScrollingDirection.X then
						y1, y2 = math.max(y1, b1), math.min(y2, b2:: number)
					else
						y1, y2 = b1, b2
					end
					if not (x2 > x1 and y2 > y1) then return false end
				else
					if not overlaps(x1, y1, x2, y2, a1, b1, a2, b2) then
						return false
					end
					x1, y1, x2, y2 = math.max(x1, a1), math.max(y1, b1), math.min(x2, a2:: number), math.min(y2, b2:: number)
				end
			end
		elseif current._instance:IsA("ScreenGui") then
			local position, size = current._instance.AbsolutePosition, current._instance.AbsoluteSize
			if size.X > 0 and size.Y > 0 then
				local a1, b1, a2, b2 = position.X, position.Y, position.X + size.X, position.Y + size.Y
				if not overlaps(x1, y1, x2, y2, a1, b1, a2, b2) then return false end
				x1, y1, x2, y2 = math.max(x1, a1), math.max(y1, b1), math.min(x2, a2), math.min(y2, b2)
			end
		end
		current = current._parent
	end
	return not culled or hasScroll
end

local function payload(input, node)
	return {
		input = input,
		position = node._eventAbsolutePosition + node._eventAbsoluteSize * 0.5,
		navigation = true,
		wasButtonPressed = true,
		wasProcessed = true,
		wasTyping = false,
		gameProcessed = false,
	}
end

function Navigation:create(dispatcher)
	return setmetatable({
		_dispatcher = dispatcher,
		_connected = {},
		_enabled = false,
		_candidates = {},
		_members = {},
		_revision = -1,
		_cursorX = 0.5,
		_cursorY = 0.5,
	}, Navigation)
end

function Navigation:_rememberCursor(node)
	local root = self._root
	if not root then return end
	local position, size = root._eventAbsolutePosition, root._eventAbsoluteSize
	if size.X <= 0 or size.Y <= 0 then return end
	local center = node._eventAbsolutePosition
	local nodeSize = node._eventAbsoluteSize
	self._cursorX = math.clamp((center.X + nodeSize.X * 0.5 - position.X) / size.X, 0, 1)
	self._cursorY = math.clamp((center.Y + nodeSize.Y * 0.5 - position.Y) / size.Y, 0, 1)
end

function Navigation:_cursorPixels()
	local root = self._root
	if not root then return 0, 0 end
	local position, size = root._eventAbsolutePosition, root._eventAbsoluteSize
	return position.X + size.X * self._cursorX, position.Y + size.Y * self._cursorY
end

function Navigation:_cancelPress()
	local node, input = self._pressedNode, self._pressedInput
	self._pressedNode, self._pressedInput = nil, nil
	if node and not node._isDestroyed then
		local p = payload(input, node)
		p.cancelled = true
		safeCall(node, "_onPointerEvent", Event:create("PointerCancelled", p))
	end
end

function Navigation:_select(node, input)
	local previous = self._selected
	if previous == node then
		return
	end
	self._scrollSelection = nil
	if self._pendingReveal ~= node then self._pendingReveal = nil end
	self._selected = node
	if previous then previous._navigationOwner = nil end
	if node then node._navigationOwner = self end
	self:_cancelPress()
	if previous and not previous._isDestroyed then
		local notified = previous._navigationNotified
		previous._navigationNotified = nil
		previous:setSelected(false)
		if notified then
			safeCall(previous, "onNavigationDeselected", { input = input, selected = node, previous = previous })
		end
	end
	-- A deselection handler can remove the incoming node or change selection.
	if self._selected == node and node and not node._isDestroyed then
		self:_refresh()
		local editing = node._eventIsTextBox and UserInputService:GetFocusedTextBox() == node._instance
		if not (self:_available() or editing and self:_canInteract()) or not self._members[node] or not eligible(node, true) then
			self._selected = nil
			node._navigationOwner = nil
			return
		end
		node:setSelected(true)
		if self._selected == node and not node._isDestroyed then
			self:_rememberCursor(node)
			node._navigationNotified = true
			safeCall(node, "onNavigationSelected", { input = input, selected = node, previous = previous })
		end
	end
end

function Navigation:_refresh()
	local director = self._dispatcher and self._dispatcher._director
	local root = director and director.froot
	local revision = NodeRegistry.getNavigationRevision()
	if self._root == root and self._revision == revision then
		return
	end
	self._root, self._revision = root, revision
	table.clear(self._candidates)
	table.clear(self._members)
	local function walk(node)
		if not isVisible(node) then
			return blocksEvents(node) and node._requestedVisible ~= false and node._isDestroyed ~= true
		end
		for _, child in node:getRenderList() do
			if walk(child) then
				return true
			end
		end
		if node ~= root and node._isGuiObject and node._instance.Selectable then
			self._candidates[#self._candidates + 1] = node
			self._members[node] = true
		end
		return blocksEvents(node)
	end
	if root then
		walk(root)
	end
end

function Navigation:_canInteract()
	local dispatcher = self._dispatcher
	local director = dispatcher and dispatcher._director
	return self._enabled and dispatcher ~= nil and dispatcher._enabled and director ~= nil
		and dispatcher._inputCapture == nil
		and not director._transitionInProgress and not GuiService.MenuIsOpen and not self._windowUnfocused
end

function Navigation:_available()
	return self:_canInteract() and Controller:getFocusedTextBox() == nil
end

function Navigation:_focusedNode()
	local node = NodeRegistry.fromInstance(UserInputService:GetFocusedTextBox())
	if not node or node._isDestroyed or not node._eventIsTextBox then return nil end
	local root = self._dispatcher._director and self._dispatcher._director.froot
	local current = node
	while current do
		if current == root then return node end
		current = current._parent
	end
	return node == self._editingNode and node or nil
end

function Navigation:_releaseEditing()
	local node = self._editingNode
	self._editingNode = nil
	if node and not node._isDestroyed and UserInputService:GetFocusedTextBox() == node._instance then
		node:releaseFocus()
	end
end

function Navigation:_ensureSelection()
	self:_refresh()
	if self._members[self._selected] and eligible(self._selected, false) then
		self._pendingReveal = nil
		self:_rememberCursor(self._selected)
		return
	end
	if self._selected and self._scrollSelection == self._selected
		and self._members[self._selected] and eligible(self._selected, true) then
		-- Right-stick scrolling changes viewport visibility, not logical
		-- selection. Keep a culled child until navigation or lifecycle changes.
		return
	end
	if self._selected and self._pendingReveal == self._selected and self._revealIn > 0
		and self._members[self._selected] and eligible(self._selected, true) then
		-- Native layout and culling signals may arrive after Heartbeat. Keep
		-- the destination while CanvasPosition's geometry catches up.
		return
	end
	local cursorX, cursorY = self:_cursorPixels()
	local first, distance, kind, order, top, left
	for _, node in self._candidates do
		if eligible(node, false) then
			local nOrder = node._instance.SelectionOrder
			local position = node._eventAbsolutePosition
			local size = node._eventAbsoluteSize
			local dx, dy = position.X + size.X * 0.5 - cursorX, position.Y + size.Y * 0.5 - cursorY
			local nDistance = dx * dx + dy * dy
			local nKind = selectionKind(node)
			if not first or nDistance < distance or nDistance == distance
				and (nKind < kind or nKind == kind and (nOrder < order or nOrder == order
					and (position.Y < top or position.Y == top and position.X < left))) then
				first, distance, kind, order, top, left = node, nDistance, nKind, nOrder, position.Y, position.X
			end
		end
	end
	self:_select(first)
end

function Navigation:_scrollBy(node, dx, dy)
	local instance = node._instance
	if not instance.ScrollingEnabled or not isVisible(node) then return false end
	local window, size, position = instance.AbsoluteWindowSize, instance.AbsoluteCanvasSize, instance.CanvasPosition
	local direction = instance.ScrollingDirection
	if direction == Enum.ScrollingDirection.Y then dx = 0 end
	if direction == Enum.ScrollingDirection.X then dy = 0 end
	local x = math.clamp(position.X + dx, 0, math.max(0, size.X - window.X))
	local y = math.clamp(position.Y + dy, 0, math.max(0, size.Y - window.Y))
	if x == position.X and y == position.Y then return false end
	if self._scrollInput and self._selected and self._selected ~= node
		and self._scrollSelection ~= self._selected then
		local parent = self._selected._parent
		while parent and parent ~= node do parent = parent._parent end
		if parent then self._scrollSelection = self._selected end
	end
	instance.CanvasPosition = Vector2.new(x, y)
	return true
end

function Navigation:_scrollTarget()
	local node = self._selected
	while node and node ~= self._root do
		if isScrolling(node) and node._instance.ScrollingEnabled then return node end
		node = node._parent
	end
	return nil
end

function Navigation:_clearMotion()
	self._heldDirection, self._heldInput = nil, nil
	self._scrollX, self._scrollY, self._scrollInput = nil, nil, nil
end

function Navigation:_reveal(node)
	local current = node._parent
	while current do
		if current._isGuiObject and isScrolling(current) then
			local instance = current._instance
			local origin, window = current._eventAbsolutePosition, instance.AbsoluteWindowSize
			local position, size = node._eventAbsolutePosition, node._eventAbsoluteSize
			local dx = math.min(0, position.X - origin.X)
				+ math.max(0, position.X + size.X - origin.X - window.X)
			local dy = math.min(0, position.Y - origin.Y)
				+ math.max(0, position.Y + size.Y - origin.Y - window.Y)
			local canvas, canvasSize = instance.CanvasPosition, instance.AbsoluteCanvasSize
			local direction = instance.ScrollingDirection
			if direction == Enum.ScrollingDirection.Y then dx = 0 end
			if direction == Enum.ScrollingDirection.X then dy = 0 end
			if dx ~= 0 or dy ~= 0 then
				local nextPosition = Vector2.new(
					math.clamp(canvas.X + dx, 0, math.max(0, canvasSize.X - window.X)),
					math.clamp(canvas.Y + dy, 0, math.max(0, canvasSize.Y - window.Y)))
				if nextPosition ~= canvas then
					self._pendingReveal, self._revealIn = node, 0.1
					instance.CanvasPosition = nextPosition
				end
			end
		end
		current = current._parent
	end
end

function Navigation:_move(direction, input)
	self:_ensureSelection()
	local selected = self._selected
	if not selected then return false end
	local targetInstance = selected._instance["NextSelection" .. direction]
	if targetInstance then
		local target = NodeRegistry.fromInstance(targetInstance)
		if self._members[target] and eligible(target, true) then
			self:_reveal(target)
			self:_select(target, input)
		end
		return true
	end
	if isScrolling(selected) then
		local window = selected._instance.AbsoluteWindowSize
		local dx = direction == "Left" and -window.X * 0.2 or direction == "Right" and window.X * 0.2 or 0
		local dy = direction == "Up" and -window.Y * 0.2 or direction == "Down" and window.Y * 0.2 or 0
		if self:_scrollBy(selected, dx, dy) then return true end
	end
	local group = selected
	while group and not group._instance.SelectionGroup do
		group = group._parent
	end
	local stop = selected._instance["SelectionBehavior" .. direction] == Enum.SelectionBehavior.Stop
	local x1, y1, x2, y2 = bounds(selected)
	local horizontal = direction == "Left" or direction == "Right"
	local sign = (direction == "Left" or direction == "Up") and -1 or 1
	local ancestry, ancestor, ancestorRank = {}, selected._parent, 0
	while ancestor do
		ancestry[ancestor] = ancestorRank
		ancestor, ancestorRank = ancestor._parent, ancestorRank + 1
	end
	local best, bestCone, bestGroup, bestKind, bestDistance, bestCenterDistance, bestOrder
	-- Prefer the requested direction, then the nearest shared container and
	-- interactive controls. Rectangle gaps handle different button sizes;
	-- orthogonal distance penalizes diagonal jumps without an absolute row lock.
	for _, node in self._candidates do
		-- Containing frames are entered from outside or through an explicit
		-- link; navigating a child must not jump back into its own container.
		if node == selected or ancestry[node] ~= nil or not eligible(node, true) then continue end
		if stop and group and node ~= group and not node:isDescendantOf(group) then continue end
		local a1, b1, a2, b2 = bounds(node)
		local dx, dy = (a1 + a2 - x1 - x2) * 0.5, (b1 + b2 - y1 - y2) * 0.5
		local primary, perpendicular = if horizontal then dx * sign else dy * sign,
			if horizontal then dy else dx
		if primary <= 0 then continue end
		local band = if horizontal then (b2 > y1 and b1 < y2) else (a2 > x1 and a1 < x2)
		local cone = (band or math.abs(perpendicular:: number) <= primary) and 0 or 1
		local parent = node._parent
		while parent and ancestry[parent] == nil do parent = parent._parent end
		local groupRank = parent and ancestry[parent] or math.huge
		local kind = selectionKind(node)
		local gap = if horizontal then (sign > 0 and a1 - x2 or x1 - a2)
			else (sign > 0 and b1 - y2 or y1 - b2)
		gap = math.max(0, gap:: number)
		local distance = gap * gap + (band and 0 or perpendicular * perpendicular * 4)
		local centerDistance = dx * dx + dy * dy
		local order = node._instance.SelectionOrder
		if not best or cone < bestCone or cone == bestCone and (groupRank < bestGroup
			or groupRank == bestGroup and (kind < bestKind or kind == bestKind and (distance < bestDistance
				or distance == bestDistance and (centerDistance < bestCenterDistance
					or centerDistance == bestCenterDistance and order < bestOrder)))) then
			best, bestCone, bestGroup, bestKind, bestDistance, bestCenterDistance, bestOrder =
				node, cone, groupRank, kind, distance, centerDistance, order
		end
	end
	if best then
		self:_reveal(best)
		self:_select(best, input)
	end
	return true
end

function Navigation:_hold(direction, input)
	if self._heldDirection == direction and self._heldInput
		and self._heldInput.UserInputType == input.UserInputType and self._heldInput.KeyCode == input.KeyCode then
		return self._selected ~= nil
	end
	self._heldDirection, self._heldInput = direction, input
	self._repeatIn = REPEAT_DELAY
	return direction ~= nil and self:_move(direction, input) or false
end

function Navigation:input(kind, input, processed)
	if not self._connected[input.UserInputType] then return false end
	-- Read current availability before handling input, even if the native
	-- MouseEnabled notification has not been delivered yet.
	self:_setEnabled(true)
	if not self._enabled then return false end
	-- Text input can mark B as processed. Handle our textbox's escape action
	-- before the usual focused-textbox/gameProcessed navigation guards.
	if input.KeyCode == Enum.KeyCode.ButtonB then
		if kind == "InputEnded" and self._focusExitInput == input.UserInputType then
			self._focusExitInput = nil
			return true
		end
		if kind == "InputBegan" and self:_canInteract() then
			local node = self:_focusedNode()
			if node then
				self._focusExitInput = input.UserInputType
				self:_clearMotion()
				self:_cancelPress()
				self._editingNode = node
				self:_releaseEditing()
				self:_refresh()
				if self._members[node] and eligible(node, false) then self:_select(node, input)
				else self:_ensureSelection() end
				return true
			end
		end
	end
	if kind == "InputEnded" then
		local wasHeld = false
		if input.KeyCode == Enum.KeyCode.ButtonA and self._scrollRevealInput == input.UserInputType then
			self._scrollRevealInput = nil
			return true
		end
		if input.KeyCode == Enum.KeyCode.Thumbstick2 and self._scrollInput == input.UserInputType then
			wasHeld = self._scrollX ~= nil or self._scrollY ~= nil
			self._scrollX, self._scrollY, self._scrollInput = nil, nil, nil
		end
		if self._heldInput and self._heldInput.UserInputType == input.UserInputType
			and self._heldInput.KeyCode == input.KeyCode then
			wasHeld = self._heldDirection ~= nil
			self._heldDirection, self._heldInput = nil, nil
		end
		if input.KeyCode == Enum.KeyCode.ButtonA and self._pressedInput
			and self._pressedInput.UserInputType == input.UserInputType then
			local node = self._pressedNode
			self:_refresh()
			if processed or not self:_available() or node ~= self._selected
				or not self._members[node] or not eligible(node, false) then
				self:_cancelPress()
			else
				self._pressedNode, self._pressedInput = nil, nil
				safeCall(node, "_onPointerEvent", Event:create("PointerEnded", payload(input, node)))
				if not node._isDestroyed and node == self._selected and self:_available() then
					safeCall(node, "_onPointerEvent", Event:create("PointerClick", payload(input, node)))
					if node._eventIsTextBox and not node._isDestroyed and UserInputService:GetFocusedTextBox() == node._instance then
						self._editingNode = node
					end
				end
			end
			return true
		end
		return wasHeld
	end
	if processed or not self:_available() then return false end
	if input.KeyCode == Enum.KeyCode.Thumbstick2 then
		self._scrollX, self._scrollY, self._scrollInput = nil, nil, nil
		local target = self:_scrollTarget()
		if not target then return false end
		local x, y = input.Position.X, -input.Position.Y
		self._scrollX = math.abs(x) >= SCROLL_STICK_DEADZONE and x or 0
		self._scrollY = math.abs(y) >= SCROLL_STICK_DEADZONE and y or 0
		self._scrollInput = input.UserInputType
		return true
	end
	local direction = DIRECTIONS[input.KeyCode]
	if direction and kind == "InputBegan" then
		return self:_hold(direction, input)
	end
	if input.KeyCode == Enum.KeyCode.Thumbstick1 then
		local x, y = input.Position.X, input.Position.Y
		if math.max(math.abs(x), math.abs(y:: number)) < STICK_DEADZONE then
			self:_hold(nil, input)
			return self._selected ~= nil
		end
		direction = if math.abs(x) > math.abs(y:: number) then (x > 0 and "Right" or "Left") else (y > 0 and "Up" or "Down")
		return self:_hold(direction, input)
	end
	if input.KeyCode == Enum.KeyCode.ButtonA and kind == "InputBegan" then
		self:_ensureSelection()
		local node = self._selected
		if node then
			if self._scrollSelection == node and not eligible(node, false) then
				-- Reveal a retained offscreen selection before allowing a new
				-- activation; do not press an invisible control.
				self._scrollRevealInput = input.UserInputType
				self:_reveal(node)
				return true
			end
			if self._pressedNode then return true end
			self._pressedNode, self._pressedInput = node, input
			safeCall(node, "_onPointerEvent", Event:create("PointerBegan", payload(input, node)))
			return true
		end
	end
	return false
end

function Navigation:_setEnabled(enabled)
	-- MouseEnabled describes device availability. On mixed-input PCs, use
	-- PreferredInput to allow navigation to return when the controller is used.
	enabled = enabled and (not UserInputService.MouseEnabled
		or UserInputService.PreferredInput == Enum.PreferredInput.Gamepad)
	if self._enabled == enabled then return end
	self._enabled = enabled
	if enabled then
		acquireNativeNavigation()
		self._revision = -1
		if self:_available() then self:_ensureSelection() end
	else
		self:_clearMotion()
		self:_releaseEditing()
		self._focusExitInput = nil
		self._scrollRevealInput = nil
		self._scrollSelection = nil
		self:_select(nil)
		table.clear(self._candidates)
		table.clear(self._members)
		self._root = nil
		releaseNativeNavigation()
	end
end

function Navigation:bind(connections)
	connections[#connections + 1] = UserInputService:GetPropertyChangedSignal("MouseEnabled"):Connect(function()
		self:_setEnabled(next(self._connected) ~= nil)
	end)
	connections[#connections + 1] = UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
		self:_setEnabled(next(self._connected) ~= nil)
	end)
	connections[#connections + 1] = UserInputService.GamepadConnected:Connect(function(gamepad)
		self._connected[gamepad] = true
		self:_setEnabled(true)
	end)
	connections[#connections + 1] = UserInputService.GamepadDisconnected:Connect(function(gamepad)
		self._connected[gamepad] = nil
		if self._focusExitInput == gamepad then self._focusExitInput = nil end
		if self._scrollRevealInput == gamepad then self._scrollRevealInput = nil end
		self:_cancelPress()
		self:_clearMotion()
		self:_setEnabled(next(self._connected) ~= nil)
	end)
	connections[#connections + 1] = UserInputService.WindowFocusReleased:Connect(function()
		self._windowUnfocused = true
		self:_cancelPress()
		self:_clearMotion()
	end)
	connections[#connections + 1] = UserInputService.WindowFocused:Connect(function()
		self._windowUnfocused = false
	end)
	connections[#connections + 1] = RunService.Heartbeat:Connect(function(dt)
		-- Availability notifications can arrive late during device changes.
		-- Reconcile before the disabled early return so an open menu recovers.
		self:_setEnabled(next(self._connected) ~= nil)
		if not self._enabled then return end
		if not self:_canInteract() then
			self:_releaseEditing()
			self:_select(nil)
			self:_clearMotion()
			return
		end
		if Controller:getFocusedTextBox() then
			self:_clearMotion()
			self:_cancelPress()
			local node = self:_focusedNode()
			self:_refresh()
			if node and self._members[node] and eligible(node, false) then
				self._editingNode = node
				self:_select(node)
				self:_rememberCursor(node)
			else
				self:_releaseEditing()
				self:_select(nil)
			end
			return
		end
		self._editingNode = nil
		if self._pendingReveal then self._revealIn -= dt end
		self:_ensureSelection()
		if self._scrollX and (self._scrollX ~= 0 or self._scrollY ~= 0) then
			local target = self:_scrollTarget()
			if target then
				local window = target._instance.AbsoluteWindowSize
				self:_scrollBy(target, self._scrollX * window.X * SCROLL_SPEED * dt,
					self._scrollY * window.Y * SCROLL_SPEED * dt)
			end
		end
		if self._heldDirection then
			self._repeatIn -= dt
			if self._repeatIn <= 0 then
				-- At most one repeat per frame; long frames never cause a burst.
				self._repeatIn = REPEAT_INTERVAL
				self:_move(self._heldDirection, self._heldInput)
			end
		end
	end)
	for _, gamepad in UserInputService:GetConnectedGamepads() do
		self._connected[gamepad] = true
	end
	self:_setEnabled(next(self._connected) ~= nil)
end

function Navigation:destroy()
	self:_setEnabled(false)
	self._dispatcher = nil
	table.clear(self._connected)
end

return Navigation
