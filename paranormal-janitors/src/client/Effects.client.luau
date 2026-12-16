-- Paranormal Janitors – Effekte (Client): Angst-Rand am Bildschirm, Schreck-Moment,
-- Einfrier-Anzeige, Funken beim Putzen, Stromausfall, Geist vertrieben.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")

local Config = require(ReplicatedStorage.Shared.Config)

local player = Players.LocalPlayer
local FxRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx") :: RemoteEvent

local gui = Instance.new("ScreenGui")
gui.Name = "JanitorFX"
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.DisplayOrder = 5
gui.Parent = player:WaitForChild("PlayerGui")

------------------------------------------------------------------------
-- Angst: dunkler, pulsierender Rand (ohne Bild-Assets, nur Verläufe)
------------------------------------------------------------------------
local edges = {}
local function edge(anchor: Vector2, pos: UDim2, size: UDim2, rotation: number)
	local f = Instance.new("Frame")
	f.AnchorPoint = anchor
	f.Position = pos
	f.Size = size
	f.BackgroundColor3 = Color3.fromRGB(40, 0, 30)
	f.BorderSizePixel = 0
	f.BackgroundTransparency = 1
	local g = Instance.new("UIGradient")
	g.Rotation = rotation
	g.Transparency = NumberSequence.new(0, 1)
	g.Parent = f
	f.Parent = gui
	table.insert(edges, f)
end
edge(Vector2.new(0, 0), UDim2.fromScale(0, 0), UDim2.fromScale(1, 0.28), 90)
edge(Vector2.new(0, 1), UDim2.fromScale(0, 1), UDim2.fromScale(1, 0.28), -90)
edge(Vector2.new(0, 0), UDim2.fromScale(0, 0), UDim2.fromScale(0.22, 1), 0)
edge(Vector2.new(1, 0), UDim2.fromScale(1, 0), UDim2.fromScale(0.22, 1), 180)

local blur = Instance.new("BlurEffect")
blur.Size = 0
blur.Parent = Lighting

RunService.RenderStepped:Connect(function()
	local fear = (player:GetAttribute("Fear") or 0) / 100
	local pulse = fear > 0.6 and (math.sin(os.clock() * (4 + fear * 6)) + 1) / 2 * 0.15 or 0
	local t = 1 - math.clamp(fear * 0.85 + pulse, 0, 0.95)
	for _, f in edges do
		f.BackgroundTransparency = t
	end
	blur.Size = player:GetAttribute("Frozen") and 14 or fear * 4
end)

------------------------------------------------------------------------
-- Einfrieren
------------------------------------------------------------------------
local frozenLabel = Instance.new("TextLabel")
frozenLabel.AnchorPoint = Vector2.new(0.5, 0.5)
frozenLabel.Position = UDim2.fromScale(0.5, 0.42)
frozenLabel.Size = UDim2.fromScale(0.7, 0.2)
frozenLabel.BackgroundTransparency = 1
frozenLabel.Font = Enum.Font.Creepster
frozenLabel.TextScaled = true
frozenLabel.TextColor3 = Color3.fromRGB(170, 210, 255)
frozenLabel.Text = ""
frozenLabel.Visible = false
frozenLabel.Parent = gui
local fs = Instance.new("UIStroke")
fs.Thickness = 3
fs.Parent = frozenLabel
local frozenSince = 0

player:GetAttributeChangedSignal("Frozen"):Connect(function()
	local frozen = player:GetAttribute("Frozen") == true
	frozenLabel.Visible = frozen
	if frozen then
		frozenSince = os.clock()
	end
end)
RunService.Heartbeat:Connect(function()
	if frozenLabel.Visible then
		local left = math.max(0, Config.Fear.selfRecover - (os.clock() - frozenSince))
		frozenLabel.Text = string.format("😱 PARALYZED WITH FEAR!\nA friend can shine a flashlight on you or help you up (%ds)", math.ceil(left))
	end
end)

-- Eigene "Help up"-Aufforderung ausblenden
local function hideOwnRescue(inst: Instance)
	-- Prompts am eigenen Charakter sind immer "Help up" für einen selbst
	if inst:IsA("ProximityPrompt") and player.Character and inst:IsDescendantOf(player.Character) then
		inst.Enabled = false
	end
end
workspace.DescendantAdded:Connect(hideOwnRescue)

------------------------------------------------------------------------
-- Effekte vom Server
------------------------------------------------------------------------
local flash = Instance.new("Frame")
flash.Size = UDim2.fromScale(1, 1)
flash.BackgroundTransparency = 1
flash.BorderSizePixel = 0
flash.ZIndex = 20
flash.Parent = gui

local function screenFlash(color: Color3, strength: number?)
	flash.BackgroundColor3 = color
	flash.BackgroundTransparency = 1 - (strength or 0.5)
	TweenService:Create(flash, TweenInfo.new(0.6), { BackgroundTransparency = 1 }):Play()
end

local function shake(duration: number, power: number)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum then
		return
	end
	task.spawn(function()
		local t0 = os.clock()
		while os.clock() - t0 < duration do
			local k = power * (1 - (os.clock() - t0) / duration)
			hum.CameraOffset = Vector3.new((math.random() - 0.5) * k, (math.random() - 0.5) * k, 0)
			RunService.RenderStepped:Wait()
		end
		hum.CameraOffset = Vector3.zero
	end)
end

local function burst(pos: Vector3, color: Color3, count: number)
	for _ = 1, count do
		local p = Instance.new("Part")
		p.Shape = Enum.PartType.Ball
		p.Size = Vector3.one * (math.random(3, 7) / 10)
		p.Color = color
		p.Material = Enum.Material.Neon
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Anchored = true
		p.Position = pos
		p.Parent = workspace
		local goal = pos + Vector3.new(math.random(-30, 30) / 10, math.random(10, 40) / 10, math.random(-30, 30) / 10)
		TweenService:Create(p, TweenInfo.new(0.5, Enum.EasingStyle.Quad), { Position = goal, Transparency = 1, Size = Vector3.one * 0.05 }):Play()
		Debris:AddItem(p, 0.6)
	end
end

local scareFace = Instance.new("TextLabel")
scareFace.AnchorPoint = Vector2.new(0.5, 0.5)
scareFace.Position = UDim2.fromScale(0.5, 0.5)
scareFace.Size = UDim2.fromScale(0, 0)
scareFace.BackgroundTransparency = 1
scareFace.TextScaled = true
scareFace.Text = "👻"
scareFace.ZIndex = 21
scareFace.Visible = false
scareFace.Parent = gui

FxRemote.OnClientEvent:Connect(function(kind: string, pos: Vector3?)
	if kind == "Scare" then
		scareFace.Visible = true
		scareFace.Size = UDim2.fromScale(0.1, 0.1)
		scareFace.TextTransparency = 0
		TweenService:Create(scareFace, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Size = UDim2.fromScale(0.7, 0.7) }):Play()
		task.delay(0.5, function()
			TweenService:Create(scareFace, TweenInfo.new(0.3), { TextTransparency = 1 }):Play()
			task.wait(0.3)
			scareFace.Visible = false
		end)
		screenFlash(Color3.fromRGB(255, 255, 255), 0.8)
		shake(0.6, 1.2)
	elseif kind == "Frozen" then
		screenFlash(Color3.fromRGB(120, 180, 255), 0.6)
		shake(0.4, 0.6)
	elseif kind == "Rescued" then
		screenFlash(Color3.fromRGB(150, 255, 170), 0.4)
	elseif kind == "Clean" and pos then
		burst(pos, Color3.fromRGB(150, 255, 160), 10)
	elseif kind == "Mop" and pos then
		burst(pos, Color3.fromRGB(110, 255, 90), 4)
	elseif kind == "Banish" and pos then
		burst(pos, Color3.fromRGB(200, 160, 255), 24)
	elseif kind == "PowerOut" then
		screenFlash(Color3.fromRGB(0, 0, 0), 0.7)
	elseif kind == "Flicker" then
		-- (Licht flackert serverseitig, hier nur ein kurzes Zucken)
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart
		if hrp and pos and (hrp.Position - pos).Magnitude < 40 then
			shake(0.25, 0.3)
		end
	elseif kind == "RoundStart" then
		screenFlash(Color3.fromRGB(110, 255, 120), 0.35)
	elseif kind == "Buy" or kind == "Equip" then
		screenFlash(Color3.fromRGB(130, 255, 160), 0.2)
	elseif kind == "Error" then
		screenFlash(Color3.fromRGB(255, 80, 80), 0.2)
	end
end)
