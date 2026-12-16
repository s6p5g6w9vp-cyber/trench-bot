-- Paranormal Janitors – baut die 4 Werkzeuge per Code (keine Modelle aus der Toolbox nötig).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)

local ToolFactory = {}

local function piece(tool: Tool, handle: BasePart, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?)
	local p = Instance.new("Part")
	p.Size = size
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.CanCollide = false
	p.Massless = true
	p.CFrame = handle.CFrame * offset
	local w = Instance.new("WeldConstraint")
	w.Part0 = handle
	w.Part1 = p
	w.Parent = p
	p.Parent = tool
	return p
end

function ToolFactory.make(name: string): Tool?
	local info = Config.Tools[name]
	if not info then
		return nil
	end
	local tool = Instance.new("Tool")
	tool.Name = name
	tool.ToolTip = info.label
	tool.CanBeDropped = false
	tool.RequiresHandle = true
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.CanCollide = false
	handle.Massless = true
	handle.Parent = tool

	if name == "Mop" then
		handle.Size = Vector3.new(0.3, 0.3, 2)
		handle.Color = Color3.fromRGB(150, 110, 70)
		handle.Material = Enum.Material.Wood
		piece(tool, handle, Vector3.new(0.3, 0.3, 4), CFrame.new(0, 0, -3), Color3.fromRGB(150, 110, 70), Enum.Material.Wood)
		piece(tool, handle, Vector3.new(2.2, 0.5, 0.8), CFrame.new(0, 0, -5.2), Color3.fromRGB(120, 220, 120), Enum.Material.Fabric)
		tool.GripPos = Vector3.new(0, 0, 0.6)
	elseif name == "Vacuum" then
		handle.Size = Vector3.new(0.5, 0.5, 1.6)
		handle.Color = Color3.fromRGB(60, 60, 70)
		piece(tool, handle, Vector3.new(1.6, 1.6, 2.4), CFrame.new(0, 0.3, 1.2), Color3.fromRGB(70, 200, 120), Enum.Material.Metal)
		piece(tool, handle, Vector3.new(0.5, 0.5, 3), CFrame.new(0, -0.1, -2.2), Color3.fromRGB(150, 150, 160), Enum.Material.Metal)
		local nozzle = piece(tool, handle, Vector3.new(1.2, 0.6, 0.6), CFrame.new(0, -0.1, -3.8), Color3.fromRGB(40, 40, 45))
		nozzle.Name = "Nozzle"
		local pe = Instance.new("ParticleEmitter")
		pe.Name = "Suction"
		pe.Enabled = false
		pe.Color = ColorSequence.new(Color3.fromRGB(180, 240, 255))
		pe.LightEmission = 0.6
		pe.Rate = 40
		pe.Lifetime = NumberRange.new(0.3, 0.5)
		pe.Speed = NumberRange.new(-12, -8)
		pe.SpreadAngle = Vector2.new(25, 25)
		pe.EmissionDirection = Enum.NormalId.Front
		pe.Size = NumberSequence.new(0.3, 0)
		pe.Parent = nozzle
	elseif name == "Flashlight" then
		handle.Size = Vector3.new(0.45, 0.45, 1.8)
		handle.Color = Color3.fromRGB(40, 40, 50)
		handle.Material = Enum.Material.Metal
		local lens = piece(tool, handle, Vector3.new(0.7, 0.7, 0.4), CFrame.new(0, 0, -1), Color3.fromRGB(190, 160, 255), Enum.Material.Neon)
		lens.Name = "Lens"
	elseif name == "Gloves" then
		handle.Size = Vector3.new(1, 0.4, 1.2)
		handle.Color = Color3.fromRGB(255, 200, 60)
		handle.Material = Enum.Material.Rubber
		piece(tool, handle, Vector3.new(0.3, 0.3, 0.9), CFrame.new(-0.35, 0, -0.9), Color3.fromRGB(255, 200, 60), Enum.Material.Rubber)
		piece(tool, handle, Vector3.new(0.3, 0.3, 0.9), CFrame.new(0, 0, -0.95), Color3.fromRGB(255, 200, 60), Enum.Material.Rubber)
		piece(tool, handle, Vector3.new(0.3, 0.3, 0.9), CFrame.new(0.35, 0, -0.9), Color3.fromRGB(255, 200, 60), Enum.Material.Rubber)
	end
	return tool
end

return ToolFactory
