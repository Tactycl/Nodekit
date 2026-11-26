-- Numbered layers (0 to MAX_ID) for virtuals that can have several instances on one node, like strokes.
-- The virtual setters and getters act on the layer picked with use, a layer can also be picked by name
local Layers = {}

local MAX_ID = 5

-- The virtual names each kind of layer answers to
local PREFIXES = {
	Stroke = "Stroke",
	ParticleEmitter = "Particle",
}

export type LayerState = {
	current: number,
	instances: { [number]: Instance },
	names: { [string]: number },
}

export type Snapshot = { [string]: number }

local function getState(self, kind: string): LayerState
	local layers = self._layers
	if not layers then
		layers = {}
		self._layers = layers
	end

	local state = layers[kind]
	if not state then
		state = {
			current = 0,
			instances = {},
			names = {},
		}
		layers[kind] = state
	end

	return state
end

local function resolveId(state: LayerState, kind: string, idOrName: (number | string)?): number
	if idOrName == nil then
		return 0
	end

	if type(idOrName) == "number" then
		if idOrName % 1 ~= 0 or idOrName < 0 or idOrName > MAX_ID then
			error(`NodeKit: {kind} id must be a whole number from 0 to {MAX_ID}, received {idOrName}`, 4)
		end

		return idOrName
	end

	if type(idOrName) == "string" then
		local id = state.names[idOrName]
		if id == nil then
			error(`NodeKit: no {kind} is called "{idOrName}", name it first with an id`, 4)
		end

		return id
	end

	error(`NodeKit: {kind} id must be a number or a name, received {typeof(idOrName)}`, 4)
end

-- Picks the layer the virtuals act on. A name given with an id names that layer
Layers.use = function(self, kind: string, idOrName: (number | string)?, name: string?)
	local state = getState(self, kind)
	local id = resolveId(state, kind, idOrName)

	if name ~= nil then
		if type(name) ~= "string" or type(idOrName) ~= "number" then
			error(`NodeKit: name a {kind} with an id and a string, like use{kind}(0, "inner")`, 3)
		end

		for existing, existingId in state.names do
			if existingId == id then
				state.names[existing] = nil
			end
		end

		state.names[name] = id
	end

	state.current = id
end

Layers.get = function(self, kind: string): Instance?
	local layers = self._layers
	local state = layers and layers[kind]
	if not state then
		return nil
	end

	return state.instances[state.current]
end

Layers.getCurrentId = function(self, kind: string): number
	local layers = self._layers
	local state = layers and layers[kind]

	return if state then state.current else 0
end

Layers.set = function(self, kind: string, instance: Instance?)
	local state = getState(self, kind)
	state.instances[state.current] = instance
end

-- Every created instance of a kind, by id
Layers.getAll = function(self, kind: string): { [number]: Instance }
	local layers = self._layers
	local state = layers and layers[kind]

	return table.freeze(if state then table.clone(state.instances) else {})
end

-- The picked layer of the kinds propName belongs to, so a tween keeps writing to the layer it was made for
Layers.capture = function(self, propName: string): Snapshot?
	local layers = self._layers
	if not layers then
		return nil
	end

	local snapshot = nil
	for kind, state in layers do
		local prefix = PREFIXES[kind]
		if prefix and propName:sub(1, #prefix) == prefix then
			snapshot = snapshot or {}
			snapshot[kind] = state.current
		end
	end

	return snapshot
end

-- A key for the captured layers, empty when every kind is on layer 0
Layers.getSnapshotKey = function(snapshot: Snapshot?): string
	if not snapshot then
		return ""
	end

	local parts = {}
	for kind, id in snapshot do
		if id ~= 0 then
			table.insert(parts, `{kind}{id}`)
		end
	end

	table.sort(parts)

	return if #parts > 0 then "@" .. table.concat(parts, ",") else ""
end

-- Calls fn with the captured layers picked, then picks the previous ones again
Layers.apply = function(self, snapshot: Snapshot?, fn: (...any) -> ...any, ...): ...any
	if not snapshot then
		return fn(...)
	end

	local previous = {}
	for kind, id in snapshot do
		local state = getState(self, kind)
		previous[kind] = state.current
		state.current = id
	end

	local results = table.pack(pcall(fn, ...))
	for kind, id in previous do
		getState(self, kind).current = id
	end

	if not results[1] then
		error(results[2], 0)
	end

	return table.unpack(results, 2, results.n)
end

return Layers
