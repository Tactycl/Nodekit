local Layers = require("./Layers")

-- Up to 6 strokes per node (ids 0 to 5), the Stroke* virtuals act on the one picked with useStroke
local Stroke = {}

local KIND = "Stroke"

local function getStroke(self): any
	return Layers.get(self, KIND)
end

local function destroyConstraint(self)
	local stroke = getStroke(self)
	if stroke then
		stroke:Destroy()
		Layers.set(self, KIND, nil)
	end
end

local function ensureConstraint(self)
	local stroke = getStroke(self)
	if not stroke then
		stroke = Instance.new("UIStroke")
		stroke.Name = `Stroke{Layers.getCurrentId(self, KIND)}`
		stroke.Parent = self._instance
		Layers.set(self, KIND, stroke)
	end

	return stroke
end

Stroke.setVirtualEnabled = function(self, enabled)
	if enabled == true then
		ensureConstraint(self)

	else
		destroyConstraint(self)
	end
end

Stroke.getVirtualEnabled = function(self)
	return getStroke(self) ~= nil
end

Stroke.setVirtualApplyMode = function(self, v)
	local stroke = getStroke(self)
	if typeof(v) == "EnumItem" and v.EnumType == Enum.ApplyStrokeMode and stroke then
		stroke.ApplyStrokeMode = v
	end
end

Stroke.getVirtualApplyMode = function(self)
	local stroke = getStroke(self)

	return stroke and stroke.ApplyStrokeMode or Enum.ApplyStrokeMode.Contextual
end

Stroke.setVirtualBorderOffset = function(self, v)
	local stroke = getStroke(self)
	if typeof(v) == "UDim" and stroke then
		stroke.BorderOffset = v
	end
end

Stroke.getVirtualBorderOffset = function(self)
	local stroke = getStroke(self)

	return stroke and stroke.BorderOffset or UDim.new()
end

Stroke.setVirtualBorderPosition = function(self, v)
	local stroke = getStroke(self)
	if typeof(v) == "EnumItem" and v.EnumType == Enum.BorderStrokePosition and stroke then
		stroke.BorderStrokePosition = v
	end
end

Stroke.getVirtualBorderPosition = function(self)
	local stroke = getStroke(self)

	return stroke and stroke.BorderStrokePosition or Enum.BorderStrokePosition.Outer
end

Stroke.setVirtualColor = function(self, v)
	local stroke = getStroke(self)
	if typeof(v) == "Color3" and stroke then
		stroke.Color = v
	end
end

Stroke.getVirtualColor = function(self)
	local stroke = getStroke(self)

	return stroke and stroke.Color or Color3.new(0, 0, 0)
end

Stroke.setVirtualLineJoinMode = function(self, v)
	local stroke = getStroke(self)
	if typeof(v) == "EnumItem" and v.EnumType == Enum.LineJoinMode and stroke then
		stroke.LineJoinMode = v
	end
end

Stroke.getVirtualLineJoinMode = function(self)
	local stroke = getStroke(self)

	return stroke and stroke.LineJoinMode or Enum.LineJoinMode.Round
end

Stroke.setVirtualSizingMode = function(self, v)
	local stroke = getStroke(self)
	if typeof(v) == "EnumItem" and v.EnumType == Enum.StrokeSizingMode and stroke then
		stroke.StrokeSizingMode = v
	end
end

Stroke.getVirtualSizingMode = function(self)
	local stroke = getStroke(self)

	return stroke and stroke.StrokeSizingMode or Enum.StrokeSizingMode.FixedSize
end

Stroke.setVirtualThickness = function(self, v)
	local stroke = getStroke(self)
	if type(v) == "number" and stroke then
		stroke.Thickness = v
	end
end

Stroke.getVirtualThickness = function(self)
	local stroke = getStroke(self)

	return stroke and stroke.Thickness or 1
end

Stroke.setVirtualTransparency = function(self, v)
	local stroke = getStroke(self)
	if type(v) == "number" and stroke then
		stroke.Transparency = math.clamp(v, 0, 1)
	end
end

Stroke.getVirtualTransparency = function(self)
	local stroke = getStroke(self)

	return stroke and stroke.Transparency or 0
end

Stroke.setVirtualZIndex = function(self, v)
	local stroke = getStroke(self)
	if type(v) == "number" and stroke then
		stroke.ZIndex = v
	end
end

Stroke.getVirtualZIndex = function(self)
	local stroke = getStroke(self)

	return stroke and stroke.ZIndex or 1
end

local function useStroke(self, idOrName: (number | string)?, name: string?)
	Layers.use(self, KIND, idOrName, name)

	return self
end

local function getStrokeId(self): number
	return Layers.getCurrentId(self, KIND)
end

local function getStrokes(self): { [number]: UIStroke }
	return Layers.getAll(self, KIND) :: any
end

-- Adds StrokeZIndex and the useStroke / getStrokes functions to a node type
Stroke.addTo = function(nodeType)
	local properties = nodeType.properties
	table.insert(properties.virtualReadable, { name = "StrokeZIndex", fn = Stroke.getVirtualZIndex })
	table.insert(properties.virtualWriteable, { name = "StrokeZIndex", fn = Stroke.setVirtualZIndex })

	nodeType.funcs = nodeType.funcs or {}
	nodeType.funcs.useStroke = useStroke
	nodeType.funcs.getStrokeId = getStrokeId
	nodeType.funcs.getStrokes = getStrokes
end

return Stroke
