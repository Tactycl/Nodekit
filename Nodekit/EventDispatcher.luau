const UserInputService = game:GetService("UserInputService")

const Event = require("./Event")
const Node = require("./Node")
const Navigation = require("./Navigation")
const MouseScrolling = require("./MouseScrolling")
const Controller = require("./Controller")

const defaultOnEvent = Node.onEvent
const defaultOnPointerEvent = require("./Node/NodeTypes/Funcs/onPointerEvent")

local EventDispatcher = {}
EventDispatcher.__index = EventDispatcher

local POINTER_EVENT_TYPES = {
	PointerEnter = true,
	PointerLeave = true,
	PointerMoved = true,
	PointerWheel = true,
	PointerBegan = true,
	PointerEnded = true,
	PointerChanged = true,
	PointerClick = true,
	PointerCancelled = true,
}

local function pointInGui(node, p)
	local pos = node._eventAbsolutePosition
	local size = node._eventAbsoluteSize
	return p.X >= pos.X and p.Y >= pos.Y and p.X <= pos.X + size.X and p.Y <= pos.Y + size.Y
end

local function isPressInput(input)
	local inputType = input.UserInputType
	return inputType == Enum.UserInputType.MouseButton1 or inputType == Enum.UserInputType.Touch
end

local function isBlockingLayer(node)
	return node
		and type(node.isBlockingEventPropagation) == "function"
		and node:isBlockingEventPropagation() == true
end

local function getRootNode(self)
	local d = self._director
	return d and d.froot
end

local function handleNode(self, node, event)
	if not node then
		return
	end

	if POINTER_EVENT_TYPES[event.type] then
		local pointerHandler = node._onPointerEvent
		if type(pointerHandler) == "function" then
			pointerHandler(node, event)
		end
		return
	end

	local onInputEvent = node._onInputEvent
	if type(onInputEvent) == "function" then
		onInputEvent(node, event)
		if event:isConsumed() then
			return
		end
	end

	local dispatchEvent = node._dispatchEvent
	if dispatchEvent then
		dispatchEvent(node, event)
		return
	end

	local onEvent = node.onEvent
	if type(onEvent) == "function" and onEvent ~= defaultOnEvent then
		onEvent(node, event)
	end
end

local function dispatchDirect(self, node, event)
	if node then
		handleNode(self, node, event)
	end
	return event
end

local function findTopmostAt(root, pos, includeMouseScrolling)
	debug.profilebegin("EventDispatcher::findTopmostAt")

	local function walk(node, mouseScroll)
		if node._scrollCulled == true then
			return nil
		end

		local isGuiObject = node._isGuiObject == true
		if isGuiObject and node._eventVisible == false then
			return nil
		end

		local inst = node._instance
		mouseScroll = mouseScroll or includeMouseScrolling and node._mouseDragScrolling == true
		local cachedIsInGui = nil

		if isGuiObject and (node._eventClipsDescendants == true or node._eventIsCanvasGroup == true) then
			cachedIsInGui = pointInGui(node, pos)
			if not cachedIsInGui then
				return nil
			end
		end

		for _, child in node:getRenderList() do
			-- Native textboxes can capture text selection while Active is false.
			-- Inspect passive descendants only on a scroll-frame mouse press so
			-- they can prevent canvas dragging; hover/move queries stay pruned.
			if (child._eventHitSubtreeCount or 0) > 0 or mouseScroll then
				local hit = walk(child, mouseScroll)
				if hit then
					return hit
				end
			end

			if isBlockingLayer(child) then
				return nil
			end
		end

		if isGuiObject and (node._eventActive == true or mouseScroll and node._eventIsTextBox or includeMouseScrolling and node._mouseDragScrolling
			and inst.ScrollingEnabled and inst.Interactable) then
			if cachedIsInGui == true or pointInGui(node, pos) then
				return node
			end
		end

		return nil
	end

	local res = root and walk(root) or nil
	debug.profileend()
	return res
end

local function resolveInputPosition(input)
	if input.Position then
		return Vector2.new(input.Position.X, input.Position.Y)
	end
	return UserInputService:GetMouseLocation()
end

local function makePayload(input, processed, pos, wasButtonPressed)
	local wasTyping = Controller:getFocusedTextBox() ~= nil or Controller:isTypingInput(input)
	local wasProcessed = processed == true or wasButtonPressed == true or wasTyping
	return {
		input = input,
		gameProcessed = processed,
		position = pos,
		wasButtonPressed = wasButtonPressed == true,
		wasTyping = wasTyping,
		wasProcessed = wasProcessed,
	}
end

local function captureKey(input)
	local inputType = input.UserInputType
	if inputType == Enum.UserInputType.Keyboard or inputType.Name:match("^Gamepad")
		or inputType == Enum.UserInputType.MouseButton1 or inputType == Enum.UserInputType.MouseButton2
		or inputType == Enum.UserInputType.MouseButton3 then
		return input.KeyCode or Enum.KeyCode.None
	end
	return nil
end

local function retainCapturedInput(self, input)
	local key = captureKey(input)
	if key then
		local keys = self._capturedKeys[input.UserInputType]
		if not keys then
			keys = {}
			self._capturedKeys[input.UserInputType] = keys
		end
		keys[key] = true
	else
		self._capturedInputs[input] = true
	end
end

local function dispatchInputCapture(self, kind, input, processed)
	if self._inputCapture == nil and next(self._capturedInputs) == nil and next(self._capturedKeys) == nil then return false end
	local key = captureKey(input)
	local keys = key and self._capturedKeys[input.UserInputType]
	local retained = self._capturedInputs[input] or keys and keys[key]
	local callback = self._inputCapture
	local consumed = callback and callback(kind, input, processed) == true
	if kind == "InputEnded" then
		if (consumed or retained) and input.UserInputType == Enum.UserInputType.MouseButton1 then
			local scrolling = self._mouseScrolling
			local gesture = scrolling._gesture
			scrolling:finish(gesture and gesture.input or input, resolveInputPosition(input))
		end
		self._capturedInputs[input] = nil
		if keys then
			keys[key] = nil
			if next(keys) == nil then self._capturedKeys[input.UserInputType] = nil end
		end
	elseif consumed and (kind == "InputBegan" or key ~= nil) then
		retainCapturedInput(self, input)
	end
	return consumed or retained == true
end

local function dispatchPointerMoved(self, node, input, pos)
	local pointerHandler = node._onPointerEvent
	if pointerHandler == defaultOnPointerEvent then
		local callback = node.onMouseMoved
		if type(callback) == "function" then
			callback(node, {
				input = input,
				position = pos,
			})
		end
	elseif type(pointerHandler) == "function" then
		dispatchDirect(
			self,
			node,
			Event:create("PointerMoved", {
				input = input,
				position = pos,
			})
		)
	end
end

local function dispatchPointerWheel(self, node, input, processed, pos, delta)
	local pointerHandler = node._onPointerEvent
	if pointerHandler == defaultOnPointerEvent then
		local callbackName = delta > 0 and "onMouseWheelForward" or "onMouseWheelBackward"
		local callback = node[callbackName]
		if type(callback) == "function" then
			callback(node, {
				input = input,
				gameProcessed = processed,
				position = pos,
				delta = delta,
			})
		end
	elseif type(pointerHandler) == "function" then
		dispatchDirect(
			self,
			node,
			Event:create("PointerWheel", {
				input = input,
				gameProcessed = processed,
				position = pos,
				delta = delta,
			})
		)
	end
end

local function updateHover(self, input, pos, hit)
	local prev = self._hoverNodes[input]

	if hit == prev then
		if hit then
			dispatchPointerMoved(self, hit, input, pos)
			return true
		end

		return false
	end

	self._hoverNodes[input] = hit

	if prev then
		dispatchDirect(
			self,
			prev,
			Event:create("PointerLeave", {
				input = input,
				position = pos,
			})
		)
	end

	if hit then
		dispatchDirect(
			self,
			hit,
			Event:create("PointerEnter", {
				input = input,
				position = pos,
			})
		)

		dispatchPointerMoved(self, hit, input, pos)
	end

	return prev ~= nil or hit ~= nil
end

local function dispatchUpTree(self, root, event, ignoreRoot)
	if not root or not event then
		return event
	end

	debug.profilebegin("EventDispatcher::dispatchUpTree")

	local function walk(node)
		if node._isGuiObject == true and node._eventVisible == false then
			return false
		end

		for _, childNode in node:getRenderList() do
			if walk(childNode) then
				return true
			end
		end

		if not ignoreRoot or node ~= root then
			handleNode(self, node, event)

			if event._isConsumed then
				return true
			end

			if isBlockingLayer(node) then
				return true
			end
		end

		return false
	end

	walk(root)
	debug.profileend()
	return event
end

function EventDispatcher:create(director)
	local inst = setmetatable({}, EventDispatcher)
	inst._director = director
	inst._enabled = true
	inst._conns = {}
	inst._hoverNodes = {}
	inst._pressNodes = {}
	inst._capturedInputs = {}
	inst._capturedKeys = {}
	inst._focusLostConn = nil
	inst._navigation = Navigation:create(inst)
	inst._mouseScrolling = MouseScrolling:create(inst)
	return inst
end

function EventDispatcher:_cancelMousePress(input, position)
	local pressed = self._pressNodes[input]
	self._pressNodes[input] = nil
	if pressed and not pressed._isDestroyed then
		local payload = makePayload(input, false, position, true)
		payload.cancelled = true
		dispatchDirect(self, pressed, Event:create("PointerCancelled", payload))
	end
end

function EventDispatcher:dispatch(event, root, ignoreRoot)
	local r = root or getRootNode(self)
	return dispatchUpTree(self, r, event, ignoreRoot or root == nil)
end

function EventDispatcher:getInputCapture()
	return self._inputCapture
end

function EventDispatcher:setInputCapture(callback)
	if callback ~= nil and type(callback) ~= "function" then
		error("Input capture must be a function or nil", 2)
	end
	if self._inputCapture == callback then return self end
	self._inputCapture = callback
	if callback then
		local navigation = self._navigation
		if navigation._pressedInput then retainCapturedInput(self, navigation._pressedInput) end
		if navigation._heldInput then retainCapturedInput(self, navigation._heldInput) end
		if navigation._scrollInput then
			local inputType = navigation._scrollInput
			local keys = self._capturedKeys[inputType]
			if not keys then keys = {}; self._capturedKeys[inputType] = keys end
			keys[Enum.KeyCode.Thumbstick2] = true
		end
		navigation:_cancelPress()
		navigation:_clearMotion()
		navigation:_select(nil)
		local gesture = self._mouseScrolling._gesture
		if gesture and not gesture.released then retainCapturedInput(self, gesture.input) end
		self._mouseScrolling:cancel()
		for input, node in self._pressNodes do
			if node._pressed ~= false then
				retainCapturedInput(self, input)
				self:_cancelMousePress(input, resolveInputPosition(input))
			else
				self._pressNodes[input] = nil
			end
		end

		local focused = Controller:getFocusedTextBox()
		if focused then
			focused:ReleaseFocus()
		end
	end
	return self
end

function EventDispatcher:bindUserInput()
	if self._inputBound then return self end
	self._inputBound = true
	self._conns[#self._conns + 1] = UserInputService.InputBegan:Connect(function(input, gp)
		if not self._enabled then
			return
		end

		if dispatchInputCapture(self, "InputBegan", input, gp) then
			return
		end

		if input.UserInputType.Name:match("^Gamepad") then
			self._mouseScrolling:cancel()
			local scene = self._director and self._director.runningScene
			if scene and scene._inputBeforeNavigation then
				local event = Event:create("InputBegan", makePayload(input, gp, nil, false))
				dispatchUpTree(self, getRootNode(self), event, true)
				if not event:isConsumed() or event._blockedByLayer then self._navigation:input("InputBegan", input, gp) end
				return
			end
			local handled = self._navigation:input("InputBegan", input, gp)
			dispatchUpTree(self, getRootNode(self), Event:create("InputBegan", makePayload(input, gp, nil, handled)), true)
			return
		end

		local pos = resolveInputPosition(input)
		local root = getRootNode(self)
		local hit = root and findTopmostAt(root, pos, input.UserInputType == Enum.UserInputType.MouseButton1)

		if input.UserInputType ~= Enum.UserInputType.Touch then
			updateHover(self, input, pos, hit and hit._eventActive and hit or nil)
		end

		local wasButtonPressed = false
		if isPressInput(input) then
			self._pressNodes[input] = hit and hit._eventActive and hit or nil
			if hit and hit._eventActive then
				dispatchDirect(
					self,
					hit,
					Event:create("PointerBegan", makePayload(input, gp, pos, false))
				)
				wasButtonPressed = true
			end
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				self._mouseScrolling:begin(hit, input, pos)
			end
		end

		dispatchUpTree(self, root, Event:create("InputBegan", makePayload(input, gp, pos, wasButtonPressed)), true)
	end)

	self._conns[#self._conns + 1] = UserInputService.InputChanged:Connect(function(input, gp)
		if not self._enabled then
			return
		end

		if dispatchInputCapture(self, "InputChanged", input, gp) then
			return
		end

		if input.UserInputType.Name:match("^Gamepad") then
			local handled = self._navigation:input("InputChanged", input, gp)
			dispatchUpTree(self, getRootNode(self), Event:create("InputChanged", makePayload(input, gp, nil, handled)), true)
			return
		end

		local inputType = input.UserInputType
		local isMouseMovement = inputType == Enum.UserInputType.MouseMovement
		local isTouchMovement = inputType == Enum.UserInputType.Touch
		local isMouseWheel = inputType == Enum.UserInputType.MouseWheel

		if not isMouseMovement and not isTouchMovement and not isMouseWheel then
			local root = getRootNode(self)

			dispatchUpTree(
				self,
				root,
				Event:create("InputChanged", makePayload(input, gp, nil, false)),
				true
			)

			return
		end

		local pos = resolveInputPosition(input)
		local root = getRootNode(self)
		if isMouseMovement and self._mouseScrolling:move(pos) then
			return
		end
		if isMouseWheel then self._mouseScrolling:cancel() end
		local hit = root and findTopmostAt(root, pos)
		local pointerSent = false

		if isMouseWheel then
			local delta = input.Position.Z

			if delta ~= 0 and hit then
				dispatchPointerWheel(self, hit, input, gp, pos, delta)
				pointerSent = true
			end
		else
			if isMouseMovement or isTouchMovement then
				pointerSent = updateHover(self, input, pos, hit)
			end

			if hit then
				if hit._onPointerEvent ~= defaultOnPointerEvent then
					dispatchDirect(self, hit, Event:create("PointerChanged", makePayload(input, gp, pos, false)))
				end

				pointerSent = true
			end
		end

		if not pointerSent then
			dispatchUpTree(
				self,
				root,
				Event:create("InputChanged", makePayload(input, gp, pos, false)),
				true
			)
		end
	end)

	self._conns[#self._conns + 1] = UserInputService.InputEnded:Connect(function(input, gp)
		if not self._enabled then
			return
		end

		if dispatchInputCapture(self, "InputEnded", input, gp) then
			return
		end

		if input.UserInputType.Name:match("^Gamepad") then
			local handled = self._navigation:input("InputEnded", input, gp)
			dispatchUpTree(self, getRootNode(self), Event:create("InputEnded", makePayload(input, gp, nil, handled)), true)
			return
		end

		local pos = resolveInputPosition(input)
		local dragged = input.UserInputType == Enum.UserInputType.MouseButton1 and self._mouseScrolling:finish(input, pos)
		local root = getRootNode(self)
		local hit = root and findTopmostAt(root, pos)

		if input.UserInputType ~= Enum.UserInputType.Touch then
			updateHover(self, input, pos, hit)
		end

		local wasButtonPressed = dragged == true
		if isPressInput(input) and not dragged then
			local pressed = self._pressNodes[input]

			if hit then
				dispatchDirect(
					self,
					hit,
					Event:create("PointerEnded", makePayload(input, gp, pos, false))
				)
				wasButtonPressed = true
			end

			if hit and pressed and hit == pressed then
				dispatchDirect(
					self,
					hit,
					Event:create("PointerClick", makePayload(input, gp, pos, false))
				)
				wasButtonPressed = true
			end

			self._pressNodes[input] = nil
			self._hoverNodes[input] = nil
		end
		if dragged then
			self._pressNodes[input] = nil
			self._hoverNodes[input] = nil
		end

		dispatchUpTree(self, root, Event:create("InputEnded", makePayload(input, gp, pos, wasButtonPressed)), true)
	end)

	self._navigation:bind(self._conns)
	self._mouseScrolling:bind(self._conns)
	return self
end

function EventDispatcher:destroy()
	self._inputCapture = nil
	table.clear(self._capturedInputs)
	table.clear(self._capturedKeys)
	self._mouseScrolling:destroy()
	self._navigation:destroy()
	for _, c in self._conns do
		c:Disconnect()
	end
	self._conns = {}
	self._hoverNodes = {}
	self._pressNodes = {}
	self._director = nil
end

return EventDispatcher
