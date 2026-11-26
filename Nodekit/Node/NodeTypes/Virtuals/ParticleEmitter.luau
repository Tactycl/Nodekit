local Layers = require("./Layers")

-- UI particles (ParticleEmitter2D) are a Roblox beta, so an emitter is only created where the beta is on.
-- Up to 6 emitters per node (ids 0 to 5), the Particle* virtuals act on the one picked with useParticleEmitter
local ParticleEmitter = {}

local KIND = "ParticleEmitter"

local isSupported: boolean? = nil

local function toNumberSequence(v)
	if typeof(v) == "NumberSequence" then
		return v
	end

	if type(v) == "number" then
		return NumberSequence.new(v)
	end

	return nil
end

local function toNumberRange(v)
	if typeof(v) == "NumberRange" then
		return v
	end

	if type(v) == "number" then
		return NumberRange.new(v)
	end

	return nil
end

local function toColorSequence(v)
	if typeof(v) == "ColorSequence" then
		return v
	end

	if typeof(v) == "Color3" then
		return ColorSequence.new(v)
	end

	return nil
end

local function toContent(v)
	if typeof(v) == "Content" then
		return v
	end

	if type(v) == "string" then
		return Content.fromUri(v)
	end

	return nil
end

local function ofType(kind: string)
	return function(v)
		if typeof(v) == kind then
			return v
		end

		return nil
	end
end

-- Beta enums aren't referenced here, they don't exist where the beta is off
local PROPERTIES = {
	{ name = "Acceleration", convert = ofType("Vector2"), default = Vector2.zero },
	{ name = "Blend", convert = ofType("number"), default = 0 },
	{ name = "Brightness", convert = ofType("number"), default = 1 },
	{ name = "Color", convert = toColorSequence, default = ColorSequence.new(Color3.new(1, 1, 1)) },
	{ name = "Drag", convert = ofType("number"), default = 0 },
	{ name = "EmissionAngle", convert = ofType("number"), default = 0 },
	{ name = "EmissionMode", convert = ofType("EnumItem") },
	{ name = "EmissionOffset", convert = ofType("Vector2"), default = Vector2.zero },
	{ name = "EmissionSpread", convert = ofType("Vector2"), default = Vector2.zero },
	{ name = "FlipbookBlendFrames", convert = ofType("boolean"), default = true },
	{ name = "FlipbookFramerate", convert = toNumberRange, default = NumberRange.new(1) },
	{ name = "FlipbookLayout", convert = ofType("EnumItem"), default = Enum.ParticleFlipbookLayout.None },
	{ name = "FlipbookMode", convert = ofType("EnumItem"), default = Enum.ParticleFlipbookMode.Loop },
	{ name = "FlipbookSizeX", convert = ofType("number"), default = 1 },
	{ name = "FlipbookSizeY", convert = ofType("number"), default = 1 },
	{ name = "FlipbookStartRandom", convert = ofType("boolean"), default = false },
	{ name = "Lifetime", convert = toNumberRange, default = NumberRange.new(5, 10) },
	{ name = "LightInfluence", convert = ofType("number"), default = 0 },
	{ name = "LockedToParent", convert = ofType("boolean"), default = false },
	{ name = "Rate", convert = ofType("number"), default = 20 },
	{ name = "RotSpeed", convert = toNumberRange, default = NumberRange.new(0) },
	{ name = "Rotation", convert = toNumberRange, default = NumberRange.new(0) },
	{ name = "Size", convert = toNumberSequence, default = NumberSequence.new(32) },
	{ name = "Speed", convert = toNumberRange, default = NumberRange.new(64) },
	{ name = "SpreadAngle", convert = ofType("number"), default = 0 },
	{ name = "Squash", convert = toNumberSequence, default = NumberSequence.new(0) },
	{ name = "TextureContent", convert = toContent, default = Content.fromUri("rbxasset://textures/particles/sparkles_main.dds") },
	{ name = "TimeScale", convert = ofType("number"), default = 1 },
	{ name = "Transparency", convert = toNumberSequence, default = NumberSequence.new(0) },
	{ name = "ZIndex", convert = ofType("number"), default = 1 },
}

-- Creates a ParticleEmitter2D, or nil where the beta is off
local function createEmitter(): Instance?
	if isSupported == false then
		return nil
	end

	local ok, emitter = pcall(Instance.new, "ParticleEmitter2D")
	if not ok then
		isSupported = false
		warn("NodeKit: ParticleEmitter2D can't be created, the UI particles beta is off")
		return nil
	end

	isSupported = true

	return emitter
end

local function getEmitter(self): any
	return Layers.get(self, KIND)
end

local function ensureEmitter(self): any
	local emitter = getEmitter(self)
	if emitter then
		return emitter
	end

	emitter = createEmitter()
	if emitter then
		emitter.Name = `ParticleEmitter{Layers.getCurrentId(self, KIND)}`
		emitter.Parent = self._instance
		Layers.set(self, KIND, emitter)
	end

	return emitter
end

local function destroyEmitter(self)
	local emitter = getEmitter(self)
	if emitter then
		emitter:Destroy()
		Layers.set(self, KIND, nil)
	end
end

ParticleEmitter.setVirtualEnabled = function(self, enabled)
	if enabled == true then
		ensureEmitter(self)

	else
		destroyEmitter(self)
	end
end

ParticleEmitter.getVirtualEnabled = function(self)
	return getEmitter(self) ~= nil
end

ParticleEmitter.getVirtualSupported = function(_self)
	if isSupported == nil then
		local emitter = createEmitter()
		if emitter then
			emitter:Destroy()
		end
	end

	return isSupported == true
end

ParticleEmitter.setVirtualEmitting = function(self, emitting)
	if type(emitting) ~= "boolean" then
		return
	end

	local emitter = ensureEmitter(self)
	if emitter then
		emitter.Enabled = emitting
	end
end

ParticleEmitter.getVirtualEmitting = function(self)
	local emitter = getEmitter(self)

	return if emitter then emitter.Enabled else false
end

local function emitParticles(self, count: number?)
	local emitter = getEmitter(self)
	if emitter then
		emitter:Emit(count or 1)
	end

	return self
end

local function clearParticles(self)
	local emitter = getEmitter(self)
	if emitter then
		emitter:Clear()
	end

	return self
end

local function fastForwardParticles(self, seconds: number)
	local emitter = getEmitter(self)
	if emitter then
		emitter:FastForward(seconds)
	end

	return self
end

local function useParticleEmitter(self, idOrName: (number | string)?, name: string?)
	Layers.use(self, KIND, idOrName, name)

	return self
end

local function getParticleEmitterId(self): number
	return Layers.getCurrentId(self, KIND)
end

local function getParticleEmitters(self): { [number]: Instance }
	return Layers.getAll(self, KIND)
end

-- Adds the Particle* virtual properties and the particle functions to a node type
ParticleEmitter.addTo = function(nodeType)
	local properties = nodeType.properties
	properties.virtualReadable = properties.virtualReadable or {}
	properties.virtualWriteable = properties.virtualWriteable or {}

	table.insert(properties.virtualReadable, { name = "ParticleEnabled", fn = ParticleEmitter.getVirtualEnabled })
	table.insert(properties.virtualReadable, { name = "ParticleSupported", fn = ParticleEmitter.getVirtualSupported })
	table.insert(properties.virtualReadable, { name = "ParticleEmitting", fn = ParticleEmitter.getVirtualEmitting })
	table.insert(properties.virtualWriteable, { name = "ParticleEnabled", fn = ParticleEmitter.setVirtualEnabled })
	table.insert(properties.virtualWriteable, { name = "ParticleEmitting", fn = ParticleEmitter.setVirtualEmitting })

	for _, property in PROPERTIES do
		local name = property.name
		local convert = property.convert
		local default = property.default

		table.insert(properties.virtualReadable, {
			name = "Particle" .. name,
			fn = function(self)
				local emitter = getEmitter(self)

				return if emitter then emitter[name] else default
			end,
		})

		table.insert(properties.virtualWriteable, {
			name = "Particle" .. name,
			fn = function(self, v)
				local value = convert(v)
				if value == nil then
					return
				end

				local emitter = ensureEmitter(self)
				if emitter then
					emitter[name] = value
				end
			end,
		})
	end

	nodeType.funcs = nodeType.funcs or {}
	nodeType.funcs.emitParticles = emitParticles
	nodeType.funcs.clearParticles = clearParticles
	nodeType.funcs.fastForwardParticles = fastForwardParticles
	nodeType.funcs.useParticleEmitter = useParticleEmitter
	nodeType.funcs.getParticleEmitterId = getParticleEmitterId
	nodeType.funcs.getParticleEmitters = getParticleEmitters
	nodeType.funcs.getParticleEmitter = getEmitter
end

return ParticleEmitter
