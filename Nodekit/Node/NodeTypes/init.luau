local safeCall = require("../util/safeCall")
local NodeRegistry = require("./NodeRegistry")

local NodeTypes = {}
NodeTypes.classes = {}

local function getSelected(self)
	return self._navigationSelected == true
end

local function setSelected(self, value)
	assert(type(value) == "boolean", "NodeKit: setSelected expected boolean")
	self._navigationSelected = value
end

local function fireChangedCallbacks(node, propertyName, value)
	safeCall(node, "onChanged", propertyName, value)
	safeCall(node, ("on%sChanged"):format(propertyName), value)
	safeCall(node, "_onChanged", propertyName, value)
	safeCall(node, ("_on%sChanged"):format(propertyName), value)
end

local function sameNumber(a, b)
	return a == b or a ~= a and b ~= b
end

local function sameChangedValue(a, b)
	if a == b then return true end
	local kind = typeof(a)
	if kind ~= typeof(b) then return false end
	if kind == "number" then return sameNumber(a, b) end
	if kind == "Vector2" then return sameNumber(a.X, b.X) and sameNumber(a.Y, b.Y) end
	if kind == "UDim2" then
		return sameNumber(a.X.Scale, b.X.Scale) and sameNumber(a.X.Offset, b.X.Offset)
			and sameNumber(a.Y.Scale, b.Y.Scale) and sameNumber(a.Y.Offset, b.Y.Offset)
	end
	if kind == "Color3" then return sameNumber(a.R, b.R) and sameNumber(a.G, b.G) and sameNumber(a.B, b.B) end
	return false
end

local function notifyChanged(node, propertyName, value)
	local state = node._changedNotifications
	if not state then
		state = { properties = {}, values = {} }
		node._changedNotifications = state
	end
	local properties, values = state.properties, state.values
	local depth = #properties
	for index = 1, depth do
		-- Allow normalization to a new value, but stop feedback returning to
		-- a value whose callbacks are already on this node's call stack.
		if properties[index] == propertyName and sameChangedValue(values[index], value) then return end
	end
	properties[depth + 1], values[depth + 1] = propertyName, value
	local ok, failure = pcall(fireChangedCallbacks, node, propertyName, value)
	properties[depth + 1], values[depth + 1] = nil, nil
	if not ok then error(failure, 0) end
end

local function initNodeType(fnNewNode: (rblxClass: string) -> (any), mod: ModuleScript)
	NodeTypes.classes[mod.Name] = {
		create = function(self, ...)
			local t = require(mod)

			local properties = t.properties

			local params = { ... }
			local node = fnNewNode(t.rblxClass)
			if t.create and typeof(t.create) == "function" then
				t.create(node)
			end

			node._metaReadable = {}
			node._metaWriteable = {}
			node._metaVirtualReadable = {}
			node._metaVirtualWriteable = {}

			for _, prop in (properties.readable or {}) do
				node._metaReadable[prop] = true
			end

			for _, prop in (properties.writeable or {}) do
				node._metaWriteable[prop] = true
			end

			for _, prop in (properties.virtualReadable or {}) do
				node._metaVirtualReadable[prop.name] = prop.fn
			end

			for _, prop in (properties.virtualWriteable or {}) do
				node._metaVirtualWriteable[prop.name] = prop.fn
			end

			-- Selected is native on GuiButtons, and virtual on other GUI nodes.
			if node._isGuiObject and not node._metaReadable.Selected then
				node._metaVirtualReadable.Selected = getSelected
				node._metaVirtualWriteable.Selected = setSelected
			end

			for i, prop in (t.initParams or {}) do
				local v = params[i]
				if v == nil then
					continue
				end

				node["set" .. prop](node, v)
			end

			for funcName, func in (t.funcs or {}) do
				node[funcName] = func
			end

			node._instance.Changed:Connect(function(propertyName)
				if node._isDestroyed then return end
				local value = node._instance[propertyName]

				local isInternalVisibleChange = false
				local callbackValue = value
				local reference = node._guiReferenceNodes and node._guiReferenceNodes[propertyName]
				if reference and reference._instance ~= value then
					node._guiReferenceNodes[propertyName] = nil
				end
				if propertyName == "Selectable" or propertyName == "Enabled" then
					NodeRegistry.invalidateNavigation()
				end
				if propertyName == "Selectable" and value == false and node._navigationOwner then
					node._navigationOwner:_select(nil)
				end
				if propertyName == "Visible" then
					local visible = value == true
					local pendingLogicalVisible = node._pendingLogicalVisible
					local hasPendingLogicalVisible = pendingLogicalVisible ~= nil
					node._pendingLogicalVisible = nil

					isInternalVisibleChange = not hasPendingLogicalVisible
						and node._pendingInternalVisible ~= nil
						and visible == node._pendingInternalVisible
					node._pendingInternalVisible = nil
					node._eventVisible = visible

					if hasPendingLogicalVisible then
						node._requestedVisible = pendingLogicalVisible
						callbackValue = pendingLogicalVisible
					elseif not isInternalVisibleChange then
						node._requestedVisible = visible
					end

					if not isInternalVisibleChange then
						NodeRegistry.invalidateNavigation()
						local parent = node._parent
						if parent and parent._cullChildren then
							parent:_onChildVisibilityChanged(node)
						end
					end

				elseif propertyName == "Active" then
					local active = value == true
					if node._eventActive ~= active then
						local delta = active and 1 or -1
						node._eventActive = active

						local current = node
						while current do
							current._eventHitSubtreeCount = (current._eventHitSubtreeCount or 0) + delta
							current = current._parent
						end
					end

				elseif propertyName == "ClipsDescendants" then
					node._eventClipsDescendants = value == true

				elseif propertyName == "Rotation" then
					node._eventRotation = value

				elseif propertyName == "AbsolutePosition" then
					node._eventAbsolutePosition = value

				elseif propertyName == "AbsoluteSize" then
					node._eventAbsoluteSize = value
				end

				if propertyName == "Position" or propertyName == "Size" or propertyName == "AnchorPoint" or propertyName == "Rotation" or propertyName == "LayoutOrder" or propertyName == "AutomaticSize" or propertyName == "AbsolutePosition" or propertyName == "AbsoluteSize" then
					local parent = node._parent
					if parent and parent._cullChildren then
						if propertyName == "AutomaticSize" then
							local cullState = parent._cullChildren[node]
							if cullState then
								cullState.automaticSize = value
							end
						end
						parent:_onChildGeometryChanged()
					end
				end

				if propertyName == "Visible" and isInternalVisibleChange then
					return
				end

				notifyChanged(node, propertyName, callbackValue)
			end)

			return node
		end,
	}
end

function NodeTypes:init(fnNewNode)
	for _, t in script:WaitForChild("Nodes"):GetChildren() do
		if t:IsA("ModuleScript") then
			initNodeType(fnNewNode, t)
		end
	end
end

return NodeTypes
