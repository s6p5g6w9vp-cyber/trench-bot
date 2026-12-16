-- Paranormal Janitors – Werkzeug-Steuerung (Client): Mopp, Staubsauger, Taschenlampe.
-- Schickt nur Wünsche an den Server; der Server prüft Abstand, Werkzeug und Abklingzeit.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)

local player = Players.LocalPlayer
local mouse = player:GetMouse()
local ActionRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Action") :: RemoteEvent
local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local function tasksFolder(): Instance?
	local w = workspace:FindFirstChild("JanitorWorld")
	return w and w:FindFirstChild("Tasks")
end

-- Zielpunkt: Maus am PC, Kameramitte am Handy
local function aimPoint(): Vector3
	local cam = workspace.CurrentCamera
	if isTouch or not mouse.Hit then
		return cam.CFrame.Position + cam.CFrame.LookVector * 60
	end
	return mouse.Hit.Position
end

local function aimDirection(from: Vector3): Vector3
	local d = aimPoint() - from
	if d.Magnitude < 0.1 then
		return workspace.CurrentCamera.CFrame.LookVector
	end
	return d.Unit
end

------------------------------------------------------------------------
-- Mopp: angeklickten Fleck wischen, sonst den nächsten in Reichweite
------------------------------------------------------------------------
local function nearestStain(): BasePart?
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart
	local folder = tasksFolder()
	if not hrp or not folder then
		return nil
	end
	local best, bestD = nil, Config.Mop.range
	for _, c in folder:GetChildren() do
		if c:IsA("BasePart") and c:GetAttribute("Kind") == "Stain" then
			local d = (c.Position - hrp.Position).Magnitude
			if d < bestD then
				best, bestD = c, d
			end
		end
	end
	return best
end

local function swing(tool: Tool)
	local handle = tool:FindFirstChild("Handle") :: BasePart
	if not handle then
		return
	end
	-- kleine Wisch-Bewegung über den Griff
	local grip = tool.Grip
	tool.Grip = grip * CFrame.Angles(math.rad(-35), 0, 0)
	task.delay(0.12, function()
		if tool.Parent then
			tool.Grip = grip
		end
	end)
end

local function useMop(tool: Tool)
	local target = mouse.Target
	if not (target and target:GetAttribute("Kind") == "Stain") then
		target = nearestStain()
	end
	swing(tool)
	if target then
		ActionRemote:FireServer("Mop", target)
	end
end

------------------------------------------------------------------------
-- Staubsauger: gedrückt halten (Handy: antippen = an/aus)
------------------------------------------------------------------------
local sucking = false
local vacuumSound: Sound? = nil
local function setSucking(tool: Tool, on: boolean)
	sucking = on
	local cfg = Config.Sounds.Vacuum
	if cfg.id ~= "" then
		local handle = tool:FindFirstChild("Handle")
		if on and handle and not vacuumSound then
			local snd = Instance.new("Sound")
			snd.SoundId = cfg.id
			snd.Volume = cfg.volume
			snd.PlaybackSpeed = cfg.pitch or 1
			snd.Looped = true
			snd.Parent = handle
			snd:Play()
			vacuumSound = snd
		elseif not on and vacuumSound then
			vacuumSound:Destroy()
			vacuumSound = nil
		end
	end
	local nozzle = tool:FindFirstChild("Nozzle")
	local pe = nozzle and nozzle:FindFirstChild("Suction") :: ParticleEmitter
	if pe then
		pe.Enabled = on
	end
end

------------------------------------------------------------------------
-- Taschenlampe: an/aus, Zielrichtung an den Server, UV-Fußspuren lokal sichtbar machen
------------------------------------------------------------------------
local flashOn = false
local function toggleFlash()
	flashOn = not flashOn
	ActionRemote:FireServer("Flash", flashOn)
end

local revealed: { [BasePart]: number } = {}
local function uvTick()
	local folder = tasksFolder()
	local char = player.Character
	local head = char and char:FindFirstChild("Head") :: BasePart
	local on = player:GetAttribute("FlashOn") == true
	if folder and head and on then
		local dir = aimDirection(head.Position)
		local range = Config.Upgrades.Flashlight.values[(player:GetAttribute("Up_Flashlight") or 0) + 1]
		local cosA = math.cos(math.rad(30))
		for _, c in folder:GetChildren() do
			if c:IsA("BasePart") and c:GetAttribute("UV") then
				local v = c.Position - head.Position
				if v.Magnitude < range and v.Unit:Dot(dir) > cosA then
					revealed[c] = os.clock()
					c.Transparency = 0.1
				end
			end
		end
	end
	-- langsam wieder unsichtbar
	for p, t in revealed do
		if not p.Parent then
			revealed[p] = nil
		else
			local age = os.clock() - t
			if age > 0.3 then
				p.Transparency = math.min(1, 0.1 + (age - 0.3) * 0.6)
				if p.Transparency >= 1 then
					revealed[p] = nil
				end
			end
		end
	end
end

------------------------------------------------------------------------
-- Werkzeug-Ereignisse verbinden
------------------------------------------------------------------------
local function hookTool(tool: Tool)
	if tool:GetAttribute("Hooked") then
		return
	end
	tool:SetAttribute("Hooked", true)
	if tool.Name == "Mop" then
		tool.Activated:Connect(function()
			useMop(tool)
		end)
	elseif tool.Name == "Vacuum" then
		tool.Activated:Connect(function()
			if isTouch then
				setSucking(tool, not sucking)
			else
				setSucking(tool, true)
			end
		end)
		tool.Deactivated:Connect(function()
			if not isTouch then
				setSucking(tool, false)
			end
		end)
		tool.Unequipped:Connect(function()
			setSucking(tool, false)
		end)
	elseif tool.Name == "Flashlight" then
		tool.Activated:Connect(toggleFlash)
		tool.Equipped:Connect(function()
			-- beim Ausrüsten automatisch einschalten
			task.delay(0.15, function()
				if not flashOn and tool.Parent == player.Character then
					toggleFlash()
				end
			end)
		end)
		tool.Unequipped:Connect(function()
			flashOn = false
		end)
	end
end

local function watch(container: Instance)
	for _, c in container:GetChildren() do
		if c:IsA("Tool") then
			hookTool(c)
		end
	end
	container.ChildAdded:Connect(function(c)
		if c:IsA("Tool") then
			hookTool(c)
		end
	end)
end

player.CharacterAdded:Connect(function(char)
	flashOn = false
	sucking = false
	vacuumSound = nil
	watch(char)
	watch(player:WaitForChild("Backpack"))
end)
if player.Character then
	watch(player.Character)
end
watch(player:WaitForChild("Backpack"))

-- Server schaltet Lampe aus (z. B. beim Einfrieren)
player:GetAttributeChangedSignal("FlashOn"):Connect(function()
	flashOn = player:GetAttribute("FlashOn") == true
end)

------------------------------------------------------------------------
-- Schleife: Saugen + Zielen
------------------------------------------------------------------------
local lastSend = 0
RunService.Heartbeat:Connect(function()
	local now = os.clock()
	uvTick()
	if now - lastSend < 0.12 then
		return
	end
	lastSend = now
	local char = player.Character
	local head = char and char:FindFirstChild("Head") :: BasePart
	if not head then
		return
	end
	if sucking and char:FindFirstChild("Vacuum") then
		ActionRemote:FireServer("Vacuum", aimPoint())
	end
	if flashOn then
		ActionRemote:FireServer("FlashAim", aimDirection(head.Position))
		-- Kopf/Lichtkegel grob in Zielrichtung drehen, damit man sieht, wohin man leuchtet
		local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart
		local beam = head:FindFirstChild("UVBeam")
		if hrp and beam and not player:GetAttribute("Frozen") then
			local flat = aimDirection(head.Position) * Vector3.new(1, 0, 1)
			if flat.Magnitude > 0.1 and not isTouch then
				local hum = char:FindFirstChildOfClass("Humanoid")
				if hum and hum.MoveDirection.Magnitude < 0.1 then
					hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + flat)
				end
			end
		end
	end
end)

