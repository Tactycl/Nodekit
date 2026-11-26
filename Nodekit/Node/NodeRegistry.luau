local NodeRegistry = {}
local instanceToNode = setmetatable({}, { __mode = "k" })
local navigationRevision = 0

function NodeRegistry.invalidateNavigation()
	navigationRevision += 1
end

function NodeRegistry.getNavigationRevision()
	return navigationRevision
end

function NodeRegistry.register(node)
	local inst = node and node._instance
	if inst then
		instanceToNode[inst] = node
	end
end

function NodeRegistry.unregister(node)
	local inst = node and node._instance
	if inst and instanceToNode[inst] == node then
		instanceToNode[inst] = nil
		NodeRegistry.invalidateNavigation()
	end
end

function NodeRegistry.fromInstance(inst: Instance)
	return instanceToNode[inst]
end

return NodeRegistry
