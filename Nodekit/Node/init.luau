const CollectionService = game:GetService("CollectionService")
const GuiService = game:GetService("GuiService")
const UserInputService = game:GetService("UserInputService")

const enterSubtree = require("./util/enterSubtree")
const exitSubtree = require("./util/exitSubtree")
const safeCall = require("./util/safeCall")

const NodeTypes = require("@self/NodeTypes")
const NodeRegistry = require("@self/NodeRegistry")
const Tween = require("@self/Tween")
const Action = require("@self/Action")
const Event = require("./Event")

const ZINDEX_ORDERING_PRIORITY = {
	"Node",
	"Layer",
	"Scene",
}

const GUI_REFERENCE_PROPERTIES = {
	NextSelectionDown = true,
	NextSelectionLeft = true,
	NextSelectionRight = true,
	NextSelectionUp = true,
	SelectionImageObject = true,
}

-- Forward types
export type TweenEasingStyle = Tween.EasingStyle

local function getName(self)
	local rblxInstance = self._instance
	local types = table.concat(self._types, "::")
	local id = self._id
	local order = self._isGuiObject and (self._normalizedGuiOrder or rblxInstance.LayoutOrder) or "0"
	local childrenCount = #self._children

	local name = id ~= nil and `{types} "{id}"` or types
	if childrenCount > 0 then
		name ..= ` <{childrenCount}>`
	end
	
	return `[{order}] {name}`
end

local function updateInstanceName(self)
	self._instance.Name = getName(self)
end

local function markRenderDirty(node)
	while node do
		node._renderListDirty = true
		node = node._parent
	end
end

local function adjustEventHitSubtreeCount(node, delta)
	if delta == 0 then
		return
	end

	while node do
		node._eventHitSubtreeCount = (node._eventHitSubtreeCount or 0) + delta
		node = node._parent
	end
end

local function clearScrollVisibilityCull(node)
	if node._scrollVisibilityCulled ~= true then
		return
	end

	node._scrollVisibilityCulled = false
	node._visibilityCulled = false
	local effectiveVisible = node._requestedVisible == true
	if node._eventVisible ~= effectiveVisible then
		node._eventVisible = effectiveVisible
		node._pendingInternalVisible = effectiveVisible
		node._instance.Visible = effectiveVisible
	end
end

local function notifyLogicalVisibleChanged(node, value)
	local parent = node._parent
	if parent and parent._cullChildren then
		parent:_onChildVisibilityChanged(node)
	end

	safeCall(node, "onChanged", "Visible", value)
	safeCall(node, "onVisibleChanged", value)
	safeCall(node, "_onChanged", "Visible", value)
	safeCall(node, "_onVisibleChanged", value)
end

local function normalizeGuiSiblingOrder(parentNode)
	if not parentNode then
		return
	end

	local z = 0
	local function apply(baseType)
		for _, childNode in parentNode._children do
			if childNode._BASE_TYPE == baseType then
				local inst = childNode._instance
				if inst and childNode._isGuiObject then
					if childNode._normalizedGuiOrder ~= z then
						inst.ZIndex = z
						inst.LayoutOrder = z
						childNode._normalizedGuiOrder = z
						updateInstanceName(childNode)
					end
					z += 1
				end
			end
		end
	end

	for i = #ZINDEX_ORDERING_PRIORITY, 1, -1 do
		apply(ZINDEX_ORDERING_PRIORITY[i])
	end
	markRenderDirty(parentNode)
end

local function rebuildRenderList(self)
	local list = {}
	local children = self._children

	if not children then
		self._renderList = list
		self._renderListDirty = false
		return
	end

	for i = 1, #ZINDEX_ORDERING_PRIORITY do
		local baseType = ZINDEX_ORDERING_PRIORITY[i]

		for j = #children, 1, -1 do
			local child = children[j]
			if child._BASE_TYPE == baseType and child._instance and child._isGuiObject then
				list[#list + 1] = child
			end
		end
	end

	self._renderList = list
	self._renderListDirty = false
end

local function clampInsertIndex(zIndex: number, len: number): number
	local idx = zIndex + 1
	if idx < 1 then
		idx = 1
	end
	if idx > len + 1 then
		idx = len + 1
	end
	return idx
end

local function detachFromOldParent(childNode)
	local oldParent = childNode._parent
	if not oldParent then
		return nil
	end

	clearScrollVisibilityCull(childNode)

	for i, c in oldParent._children do
		if c == childNode then
			table.remove(oldParent._children, i)
			break
		end
	end

	adjustEventHitSubtreeCount(oldParent, -(childNode._eventHitSubtreeCount or 0))
	childNode._parent = nil
	childNode._instance.Parent = nil
	NodeRegistry.invalidateNavigation()

	normalizeGuiSiblingOrder(oldParent)
	updateInstanceName(oldParent)
	safeCall(oldParent, "onChildRemoved", childNode)
	if oldParent._cullChildren then
		oldParent:_onChildRemoved(childNode)
	end

	return oldParent
end

local function attachToParent(childNode, parentNode, zIndex: number?)
	childNode._parent = parentNode
	childNode._instance.Parent = parentNode._instance
	NodeRegistry.invalidateNavigation()

	if zIndex == nil then
		table.insert(parentNode._children, childNode)

	else
		local idx = clampInsertIndex(zIndex, #parentNode._children)
		table.insert(parentNode._children, idx, childNode)
	end

	adjustEventHitSubtreeCount(parentNode, childNode._eventHitSubtreeCount or 0)
	normalizeGuiSiblingOrder(parentNode)
	updateInstanceName(parentNode)
	safeCall(parentNode, "onChildAdded", childNode)
	if parentNode._cullChildren then
		parentNode:_onChildAdded(childNode)
	end

	local function walk(node)
		safeCall(node, "onAncestryChanged")
		if node._cullChildren then
			node:_onAncestryChanged()
		end
		for _, child in node._children do
			walk(child)
		end
	end

	walk(childNode)
end

local function resolveDelegate(delegate, key, visited)
	if type(delegate) == "table" then
		local delegateClass = getmetatable(delegate)
		local resolver = delegateClass and rawget(delegateClass, "_resolveIndex")

		if resolver then
			visited = visited or {}
			if visited[delegate] then
				return nil
			end

			visited[delegate] = true
			return resolver(delegate, key, visited)
		end
	end
	return delegate[key]
end

local Node = {}
Node._BASE_TYPE = "Node"
Node.__index = function(self, key)
	local value = Node._resolveIndex(self, key)
	if value ~= nil then
		return value
	end
	return Node._indexError(self, key)
end

function Node:_resolveIndex(key, visited)
	local method = rawget(Node, key)
	if method ~= nil then
		return method
	end

	if typeof(key) ~= "string" then
		return nil
	end

	local prefix = key:sub(1, 3)
	local propName = key:sub(4)

	if prefix == "set" then
		if self._metaWriteable[propName] then
			return function(self, v)
				if GUI_REFERENCE_PROPERTIES[propName] then
					local node = type(v) == "table" and v._instance and v or nil
					local instance = node and node._instance or v
					assert(instance == nil or typeof(instance) == "Instance" and instance:IsA("GuiObject"),
						`NodeKit: set{propName} expected a GUI Node or nil`)
					self._instance[propName] = instance
					self._guiReferenceNodes = self._guiReferenceNodes or {}
					self._guiReferenceNodes[propName] = node
					return self
				end
				local expectedType = typeof(self._instance[propName])
				local receivedType = typeof(v)

				-- Build the message only on failure; assert would format it on every call.
				if expectedType ~= receivedType then
					error(`NodeKit: set{propName} expected {expectedType}, received {receivedType}`)
				end

				if propName == "Visible" then
					if self._requestedVisible ~= v then
						NodeRegistry.invalidateNavigation()
					end
					local previousRequestedVisible = self._requestedVisible
					self._requestedVisible = v
					local effectiveVisible = v == true and self._visibilityCulled ~= true
					if self._eventVisible ~= effectiveVisible then
						self._eventVisible = effectiveVisible
						self._pendingLogicalVisible = v
						self._instance.Visible = effectiveVisible
					elseif previousRequestedVisible ~= v then
						notifyLogicalVisibleChanged(self, v)
					end
				elseif propName == "Selectable" then
					if self._instance.Selectable ~= v then
						NodeRegistry.invalidateNavigation()
					end
					self._instance.Selectable = v
					if not v and self._navigationOwner then
						self._navigationOwner:_select(nil)
					end
				elseif propName == "Active" then
					local active = v == true
					if self._eventActive ~= active then
						self._eventActive = active
						adjustEventHitSubtreeCount(self, active and 1 or -1)
					end
					self._instance.Active = v
				elseif propName == "ClipsDescendants" then
					self._eventClipsDescendants = v == true
					self._instance.ClipsDescendants = v
				elseif propName == "Rotation" then
					self._eventRotation = v
					self._instance.Rotation = v
				else
					self._instance[propName] = v
				end

				if propName == "ZIndex" or propName == "LayoutOrder" then
					self._normalizedGuiOrder = nil
				end
				return self
			end
		end

		if self._metaVirtualWriteable[propName] then
			return function(self, v)
				self._metaVirtualWriteable[propName](self, v)

				safeCall(self, "onChanged", propName, v)
				safeCall(self, ("on%sChanged"):format(propName), v)

				return self
			end
		end
	end

	if prefix == "get" then
		if self._metaReadable[propName] then
			return function(self)
				if propName == "Visible" then
					return self._requestedVisible
				end
				if GUI_REFERENCE_PROPERTIES[propName] and self._guiReferenceNodes then
					local node = self._guiReferenceNodes[propName]
					if node and node._instance == self._instance[propName] then
						return node
					end
				end
				return self._instance[propName]
			end
		end

		if self._metaVirtualReadable[propName] then
			return function(self)
				return self._metaVirtualReadable[propName](self)
			end
		end
	end

	return nil
end

function Node:_indexError(key)
	if typeof(key) ~= "string" then
		return nil
	end

	local prefix = key:sub(1, 3)
	if prefix == "set" or prefix == "get" then
		local propName = key:sub(4)
		error(`NodeKit: {self._types[#self._types]} has no property called "{propName}"`, 2)
	end
	return nil
end

function Node:inherit()
	local newClass = {}

	local parentResolver = rawget(self, "_resolveIndex")
	assert(parentResolver ~= nil, "NodeKit: attempted to inherit from a class without an index resolver")

	newClass._resolveIndex = function(obj, key, visited)
		local value = rawget(newClass, key)
		if value ~= nil then
			return value
		end

		value = parentResolver(obj, key, visited)
		if value ~= nil then
			return value
		end

		local objectKey = rawget(newClass, "_delegatedObjectKey")
		if objectKey then
			local delegate = rawget(obj, objectKey)
			if delegate ~= nil then
				local delegated = resolveDelegate(delegate, key, visited)
				if delegated ~= nil then
					if type(delegated) == "function" then
						return function(_, ...)
							local result = delegated(delegate, ...)

							if result == delegate then
								return obj
							end

							return result
						end
					end

					return delegated
				end
			end
		end

		return nil
	end

	newClass.__index = function(obj, key)
		local value = newClass._resolveIndex(obj, key, {})
		if value ~= nil then
			return value
		end
		return Node._indexError(obj, key)
	end

	setmetatable(newClass, {
		__index = self,
	})

	return newClass
end

function Node:delegate(objectKey)
	self._delegatedObjectKey = objectKey
end

function Node:_trackAction(a)
	self._actions = self._actions or {}
	self._actions[a] = true
end

function Node:_untrackAction(a)
	if self._actions then
		self._actions[a] = nil
	end
end

function Node:getRblxInstance()
	return self._instance
end

function Node:getCursorPosition()
	local cursorPos = UserInputService:GetMouseLocation()
	if typeof(self.getAbsolutePosition) ~= "function" then
		return cursorPos
	end
	return cursorPos - self:getAbsolutePosition() - GuiService:GetGuiInset()
end

function Node:getCursorPositionScaled()
	if typeof(self.getAbsoluteSize) ~= "function" then
		return Vector2.one
	end
	return self:getCursorPosition() / self:getAbsoluteSize()
end

function Node:getOrder()
	local rblxInstance = self._instance
	return self._isGuiObject and rblxInstance.LayoutOrder or 0
end

function Node:addTag(tag: string)
	if not self._tags[tag] then
		self._tags[tag] = true
		CollectionService:AddTag(self._instance, tag)
	end
	return self
end

function Node:removeTag(tag: string)
	if self._tags[tag] then
		self._tags[tag] = nil
		CollectionService:RemoveTag(self._instance, tag)
	end
	return self
end

function Node:hasTag(tag: string)
	return self._tags[tag] == true
end

function Node:getTags()
	local out = {}
	for tag in self._tags do
		out[#out + 1] = tag
	end
	return table.freeze(out)
end

function Node:setAttribute(name: string, value: any)
	self._attributes[name] = value
	self._instance:SetAttribute(name, value)
	return self
end

function Node:getAttribute(name: string)
	return self._attributes[name]
end

function Node:removeAttribute(name: string)
	self:setAttribute(name, nil)
	return self
end

function Node:getAttributes()
	return table.freeze(table.clone(self._attributes))
end

function Node:setId(id: string)
	self._id = id
	updateInstanceName(self)
	return self
end

function Node:getId()
	return self._id
end

function Node:getIndex()
	local rblxInstance = self._instance
	if rblxInstance and rblxInstance:IsA("GuiObject") then
		return rblxInstance.LayoutOrder
	end
	return 0
end

function Node:getName()
	return getName(self)
end

-- Compatibility
function Node:setType(t: string)
	self._types[2] = t
	updateInstanceName(self)
	return self
end

function Node:addType(t: string)
	table.insert(self._types, t)
	updateInstanceName(self)
	return self
end

function Node:getType()
	return self._types[#self._types]
end

function Node:isA(n: string)
	if table.find(self._types, n) then
		return true
	end
	return self._instance:IsA(n)
end

function Node:isDescendantOf(otherNode)
	if self == otherNode or typeof(otherNode) ~= "table" or otherNode._instance == nil then
		return false
	end
	return self._instance:IsDescendantOf(otherNode._instance)
end

function Node:addChild(childNode, zIndex: number?)
	assert(typeof(childNode) == "table" and childNode._instance, "addChild expects a Node")
	assert(childNode ~= self, "Cannot parent node to itself")
	
	if childNode:isDestroyed() or self:isDestroyed() then
		return
	end

	local wasRunning = childNode._isRunning
	detachFromOldParent(childNode)
	attachToParent(childNode, self, zIndex)

	if self._isRunning == true and not wasRunning then
		enterSubtree(childNode)
	end

	return self
end

function Node:add(...)
	for _, childNode in { ... } do
		self:addChild(childNode)
	end
	return self
end

function Node:getParent()
	return self._parent
end

function Node:removeFromParent()
	if not self._parent then
		return self
	end

	local wasRunning = (self._isRunning == true)
	detachFromOldParent(self)

	if wasRunning then
		exitSubtree(self)
	end

	return self
end

function Node:getDescendants()
	local descendants = {}
	local function walk(node)
		for _, childNode in node._children do
			table.insert(descendants, childNode)
			walk(childNode)
		end
	end
	walk(self)
	return table.freeze(descendants)
end

function Node:getDescendantsByType(type: string, ignoresNodeDescendantsWhenNodeNotType: boolean?)
	local descendants = {}
	local function walk(node)
		for _, childNode in node._children do
			if table.find(childNode._types, type) then
				table.insert(descendants, childNode)
				walk(childNode)

			elseif not ignoresNodeDescendantsWhenNodeNotType then
				walk(childNode)
			end
		end
	end
	walk(self)
	return table.freeze(descendants)
end

function Node:getChildren()
	return table.freeze(table.clone(self._children))
end

function Node:getChildrenByType(type: string)
	local children = {}
	for _, childNode in self._children do
		if table.find(childNode._types, type) then
			table.insert(children, childNode)
		end
	end
	return table.freeze(children)
end

function Node:getChildById(id: string, i: number?)
	local currentPointerIndex = 0
	for _, childNode in self._children do
		if childNode._id and childNode._id == id then
			if currentPointerIndex == (i or 0) then
				return childNode
			end
			currentPointerIndex += 1
		end
	end
	return
end

function Node:getChildAtIndex(i: number?)
	return self._children[(i or 0) + 1]
end

function Node:getChildByType(type: string, i: number?)
	local currentPointerIndex = 0
	for _, childNode in self._children do
		if table.find(childNode._types, type) then
			if currentPointerIndex == (i or 0) then
				return childNode
			end
			currentPointerIndex += 1
		end
	end
	return
end

function Node:querySelector(idString: string)
	local idList = string.split(idString, " ")
	local idSet = {}
	for i = 1, #idList do
		idSet[idList[i]] = true
	end

	local selection = {}

	local function walk(node)
		for _, child in node._children do
			if child._id and idSet[child._id] then
				selection[#selection + 1] = child
			end
			walk(child)
		end
	end

	walk(self)
	return table.freeze(selection)
end

function Node:clearAllChildrenWhichAreA(n: string)
	for i = #self._children, 1, -1 do
		local childNode = self._children[i]
		if childNode:isA(n) then
			childNode:destroy()
		end
	end
	return self
end

function Node:clearAllChildren()
	while #self._children > 0 do
		local childNode = table.remove(self._children)
		childNode:destroy()
	end
	return self
end

function Node:getRenderList()
	if self._renderListDirty or not self._renderList then
		rebuildRenderList(self)
	end
	return self._renderList
end

function Node:_trackTween(tween)
	self._tweens[tween] = true
	if not self._activeTweens then
		self._activeTweens = {}
	end

	for _, tr in tween._tracks do
		local prop = tr.name
		local prev = self._activeTweens[prop]
		if prev and prev ~= tween then
			prev:cancel()
		end
		self._activeTweens[prop] = tween
	end
end

function Node:_untrackTween(tween)
	if self._tweens then
		self._tweens[tween] = nil
	end
	if not self._activeTweens then
		return
	end

	for prop, t in self._activeTweens do
		if t == tween then
			self._activeTweens[prop] = nil
		end
	end
end

function Node:tween(time: number, easingStyleOrFunc: Enum.EasingStyle?|(v: number) -> (number)?, easingDirection: Enum.EasingDirection?)
	local tweenInstance = Tween:create(self, time, easingStyleOrFunc, easingDirection)
	self._tweens[tweenInstance] = true
	return tweenInstance
end

function Node:pauseTween(tween)
	safeCall(tween, "pause")
	return self
end

function Node:resumeTween(tween)
	safeCall(tween, "resume")
	return self
end

function Node:stopTween(tween)
	if self._tweens and (self._tweens[tween] or typeof(tween) == "table" and tween._node == self) then
		tween:cancel()
		self:_untrackTween(tween)
		self._tweens[tween] = nil
	end
	return self
end

function Node:stopAllTweens()
	if not self._tweens then
		return
	end
	for tw in self._tweens do
		tw:cancel()
	end
	table.clear(self._tweens)
	self._activeTweens = nil
	return self
end

function Node:stopAllActions()
	if not self._actions then
		return
	end
	for a in self._actions do
		if a and a.cancel then
			a:cancel()
		end
	end
	self._actions = {}
	return self
end

function Node:isRunning()
	return self._isRunning == true
end

function Node:isTransitioning()
	return self._isTransitioning == true
end

function Node:delay(t)
	local a = Action.delay(self, t)
	self:_trackAction(a)
	return a
end

function Node:call(fn)
	local a = Action.call(self, fn)
	self:_trackAction(a)
	return a
end

function Node:sequence(...)
	local a = Action.sequence(self, ...)
	self:_trackAction(a)
	return a
end

function Node:parallel(...)
	local a = Action.parallel(self, ...)
	self:_trackAction(a)
	return a
end

function Node:onActivated() end
function Node:onNavigationSelected(_payload) end
function Node:onNavigationDeselected(_payload) end
function Node:onEnter() end
function Node:onExit() end
function Node:onEnterTransitionDidFinish() end
function Node:onExitTransitionDidStart() end
function Node:onEvent(event: Event.Event) end

function Node:isDestroyed()
	return self._isDestroyed or false
end

function Node:destroy()
	if self._navigationOwner then
		self._navigationOwner:_select(nil)
	end
	safeCall(self, "onDestroyed")
	if self._cullConnections then
		self:_onDestroyed()
	end

	self:stopAllTweens()
	self:stopAllActions()
	self:clearAllChildren()
	self:removeFromParent()

	NodeRegistry.unregister(self)
	self._guiReferenceNodes = nil

	table.clear(self._tags)
	table.clear(self._attributes)

	self._instance:Destroy()
	self._isDestroyed = true
end

NodeTypes:init(function(className)
	local self = setmetatable({}, Node)
	local instance = Instance.new(className)

	self._instance = instance
	self._isGuiObject = instance:IsA("GuiObject")
	self._eventIsCanvasGroup = instance:IsA("CanvasGroup")
	self._eventIsTextBox = instance:IsA("TextBox")
	self._eventVisible = self._isGuiObject and instance.Visible or true
	self._eventActive = self._isGuiObject and instance.Active or false
	self._eventClipsDescendants = self._isGuiObject and instance.ClipsDescendants or false
	self._eventRotation = self._isGuiObject and instance.Rotation or 0
	self._eventAbsolutePosition = self._isGuiObject and instance.AbsolutePosition or Vector2.zero
	self._eventAbsoluteSize = self._isGuiObject and instance.AbsoluteSize or Vector2.zero
	self._eventHitSubtreeCount = self._eventActive and 1 or 0
	self._requestedVisible = self._eventVisible
	self._visibilityCulled = false
	self._scrollVisibilityCulled = false
	self._pendingInternalVisible = nil
	self._pendingLogicalVisible = nil
	self._parent = nil
	self._id = nil
	self._types = { "Node" }

	self._isRunning = false
	self._isTransitioning = false

	self._tweens = {}
	self._children = {}
	self._tags = {}
	self._attributes = {}

	self._renderList = nil
	self._renderListDirty = true

	NodeRegistry.register(self)
	updateInstanceName(self)

	safeCall(self, "init")
	return self
end)

for class, t in NodeTypes.classes do
	Node[class] = t
end

return Node
