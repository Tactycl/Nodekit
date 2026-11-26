local function call(self, callbackName, payload)
	local callback = self[callbackName]
	if type(callback) == "function" then
		callback(self, payload)
	end
end

return function(self, event)
	local t = event.type
	local p = event.payload
	local isTextBox = self._eventIsTextBox == true
	local input = p and p.input
	local isNavigationPress = p and p.navigation == true and input and input.KeyCode == Enum.KeyCode.ButtonA

	if t == "PointerCancelled" then
		self._pressed = false
		call(self, "onRelease", p)
		return
	end

	if t == "PointerEnter" then
		self._hovered = true
		if isTextBox then
			self._instance.Interactable = true
		end
		call(self, "onMouseEnter", p)
		return
	end

	if t == "PointerLeave" then
		self._hovered = false
		if isTextBox and not self:isFocused() then
			self._instance.Interactable = false
		end
		call(self, "onMouseLeave", p)
		return
	end

	if t == "PointerMoved" then
		call(self, "onMouseMoved", p)
		return
	end

	if t == "PointerWheel" then
		local d = p and p.delta or 0
		if d > 0 then
			call(self, "onMouseWheelForward", p)
		elseif d < 0 then
			call(self, "onMouseWheelBackward", p)
		end
		return
	end

	if t == "PointerBegan" then
		local input = p and p.input
		if not input then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch or isNavigationPress then
			if isTextBox and not isNavigationPress then
				self:captureFocus()
			end

			self._pressed = true
			call(self, "onPress", p)
			event:consume()
			return
		end
		return
	end

	if t == "PointerEnded" then
		local input = p and p.input
		if not input then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch or isNavigationPress then
			self._pressed = false
			call(self, "onRelease", p)
			event:consume()
			return
		end
		return
	end

	if t == "PointerClick" then
		if isTextBox then
			self:captureFocus()
		end
		call(self, "onClick", p)
		event:consume()
		return
	end
end
