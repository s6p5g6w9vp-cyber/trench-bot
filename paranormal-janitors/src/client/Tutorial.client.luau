-- Paranormal Janitors – Anleitung beim ersten Spielen (Client).
-- Zeigt Schritt für Schritt, was zu tun ist, mit einem leuchtenden Pfeil über dem Ziel
-- und einer Linie vom Spieler dorthin. Fertig/Überspringen wird gespeichert.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)

local player = Players.LocalPlayer
local ActionRemote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Action") :: RemoteEvent
local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local TAP = isTouch and "Tap" or "Click"

local INK = Color3.fromRGB(10, 8, 20)
local GLOW = Color3.fromRGB(110, 255, 120)

local world = workspace:WaitForChild("JanitorWorld")

------------------------------------------------------------------------
-- Anzeige: Kasten rechts + Pfeil über dem Ziel + Linie
------------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "Tutorial"
gui.ResetOnSpawn = false
gui.Enabled = false
gui.Parent = player:WaitForChild("PlayerGui")

local box = Instance.new("Frame")
box.AnchorPoint = Vector2.new(1, 0.5)
box.Position = UDim2.new(1, -10, 0.5, 0)
box.Size = UDim2.fromOffset(320, 150)
box.BackgroundColor3 = Color3.fromRGB(28, 26, 50)
box.BackgroundTransparency = 0.05
box.Parent = gui
local sc = Instance.new("UIScale")
sc.Parent = box
local function rescale()
	local size = gui.AbsoluteSize
	if size.X > 10 and size.Y > 10 then
		sc.Scale = math.clamp(math.min(size.Y / 720, size.X / 1280), 0.45, 1)
	end
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(rescale)
rescale()
local c = Instance.new("UICorner")
c.CornerRadius = UDim.new(0, 14)
c.Parent = box
local st = Instance.new("UIStroke")
st.Color = GLOW
st.Thickness = 3
st.Parent = box

local function label(props): TextLabel
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextWrapped = true
	t.TextColor3 = Color3.new(1, 1, 1)
	local s = Instance.new("UIStroke")
	s.Color = INK
	s.Thickness = 2
	s.Parent = t
	for key, v in props do
		(t :: any)[key] = v
	end
	t.Parent = box
	return t
end
local stepLabel = label({ Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -60, 0, 24), Text = "TUTORIAL", TextColor3 = GLOW, TextXAlignment = Enum.TextXAlignment.Left })
local bodyLabel = label({ Position = UDim2.fromOffset(12, 34), Size = UDim2.new(1, -24, 1, -44), Text = "", TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top })

local skip = Instance.new("TextButton")
skip.Size = UDim2.fromOffset(44, 28)
skip.Position = UDim2.new(1, -52, 0, 6)
skip.Text = "Skip"
skip.Font = Enum.Font.FredokaOne
skip.TextScaled = true
skip.TextColor3 = Color3.new(1, 1, 1)
skip.BackgroundColor3 = Color3.fromRGB(90, 80, 120)
skip.Parent = box
local sc2 = Instance.new("UICorner")
sc2.CornerRadius = UDim.new(0, 8)
sc2.Parent = skip

-- Pfeil über dem Ziel (durch Wände sichtbar)
local marker = Instance.new("Part")
marker.Name = "TutorialMarker"
marker.Anchored = true
marker.CanCollide = false
marker.CanQuery = false
marker.CanTouch = false
marker.Transparency = 1
marker.Size = Vector3.new(0.2, 0.2, 0.2)
local arrowGui = Instance.new("BillboardGui")
arrowGui.Size = UDim2.fromOffset(90, 90)
arrowGui.AlwaysOnTop = true
arrowGui.StudsOffset = Vector3.new(0, 3, 0)
arrowGui.Parent = marker
local arrowText = Instance.new("TextLabel")
arrowText.BackgroundTransparency = 1
arrowText.Size = UDim2.fromScale(1, 1)
arrowText.Font = Enum.Font.FredokaOne
arrowText.TextScaled = true
arrowText.Text = "⬇"
arrowText.TextColor3 = GLOW
arrowText.Parent = arrowGui
local as = Instance.new("UIStroke")
as.Color = INK
as.Thickness = 3
as.Parent = arrowText
local a1 = Instance.new("Attachment")
a1.Parent = marker
local a0 = Instance.new("Attachment")
local beam = Instance.new("Beam")
beam.Attachment0 = a0
beam.Attachment1 = a1
beam.Width0 = 0.5
beam.Width1 = 0.5
beam.FaceCamera = true
beam.LightEmission = 1
beam.Color = ColorSequence.new(GLOW)
beam.Transparency = NumberSequence.new(0.35)
beam.Parent = marker

local function setTarget(pos: Vector3?)
	if not pos then
		marker.Parent = nil
		return
	end
	marker.Position = pos
	marker.Parent = workspace
	local hrp = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if hrp and a0.Parent ~= hrp then
		a0.Parent = hrp
	end
end

------------------------------------------------------------------------
-- Ziele finden
------------------------------------------------------------------------
local function hrpPos(): Vector3?
	local hrp = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart
	return hrp and hrp.Position
end
local function partPos(name: string): Vector3?
	local p = world:FindFirstChild(name, true)
	if p and p:IsA("BasePart") then
		return p.Position
	end
	return nil
end
local function nearestTask(kind: string): Vector3?
	local tasks = world:FindFirstChild("Tasks")
	local me = hrpPos()
	if not tasks or not me then
		return nil
	end
	local best, bestD = nil, math.huge
	for _, t in tasks:GetChildren() do
		if t:GetAttribute("Kind") == kind and not t:GetAttribute("Carrier") then
			local pos = if t:IsA("Model") then t:GetPivot().Position elseif t:IsA("BasePart") then t.Position else nil
			if pos then
				local d = (pos - me).Magnitude
				if d < bestD then
					best, bestD = pos, d
				end
			end
		end
	end
	return best
end
local function hasTool(key: string): boolean
	local char = player.Character
	local bp = player:FindFirstChild("Backpack")
	return (char and char:FindFirstChild(key) ~= nil) or (bp and bp:FindFirstChild(key) ~= nil) or false
end
local function holding(key: string): boolean
	local char = player.Character
	return char and char:FindFirstChild(key) ~= nil or false
end
local function did(kind: string): number
	return player:GetAttribute("Did_" .. kind) or 0
end
local function playing(): boolean
	return ReplicatedStorage:GetAttribute("RoundState") == "Playing"
end

------------------------------------------------------------------------
-- Schritte
------------------------------------------------------------------------
type Step = { text: () -> string, target: () -> Vector3?, done: () -> boolean, skipIf: (() -> boolean)? }
local base: { [string]: number } = {}

local steps: { Step } = {
	{
		text = function()
			return "🧰 Walk to the blue LOCKER in the van (follow the arrow) and press \"Take everything\"."
		end,
		target = function()
			return partPos("Locker")
		end,
		done = function()
			for _, key in Config.ToolOrder do
				if not hasTool(key) then
					return false
				end
			end
			return true
		end,
	},
	{
		text = function()
			return "🔴 Press the big red START button to drive to the haunted house!"
		end,
		target = function()
			return partPos("StartButton")
		end,
		done = playing,
	},
	{
		text = function()
			if not holding("Mop") then
				return "🧽 " .. TAP .. " the 🧽 MOP button at the bottom."
			end
			return "🧽 Walk to the green slime and " .. TAP:lower() .. " on it until it is gone."
		end,
		target = function()
			return nearestTask("Stain")
		end,
		done = function()
			return did("Stain") > (base.Stain or 0)
		end,
		skipIf = function()
			return nearestTask("Stain") == nil
		end,
	},
	{
		text = function()
			if not holding("Vacuum") then
				return "🌀 Great! Now " .. TAP:lower() .. " the 🌀 VACUUM button."
			end
			return "🌀 Point at a glowing ball, cobweb or dust cloud" .. (isTouch and " and tap to switch the vacuum on." or " and HOLD the mouse button.")
		end,
		target = function()
			return nearestTask("Orb")
		end,
		done = function()
			return did("Orb") > (base.Orb or 0)
		end,
		skipIf = function()
			return nearestTask("Orb") == nil
		end,
	},
	{
		text = function()
			if player:GetAttribute("Carrying") then
				return "📦 Carry it out to the GREEN ZONE next to the van!"
			end
			if not holding("Gloves") then
				return "🧤 " .. TAP .. " the 🧤 GLOVES button."
			end
			return "🧤 Find the creepy item (doll, book, mirror...) and press \"Pick up\"."
		end,
		target = function()
			if player:GetAttribute("Carrying") then
				return partPos("DropZone")
			end
			return nearestTask("Cursed")
		end,
		done = function()
			return did("Cursed") > (base.Cursed or 0)
		end,
		skipIf = function()
			return nearestTask("Cursed") == nil and not player:GetAttribute("Carrying")
		end,
	},
	{
		text = function()
			return "👻 Watch out for the GHOST! " .. TAP .. " 🔦 and shine the flashlight at it to scare it away.\nClean everything to 100%, then everyone back to the van. Good luck!"
		end,
		target = function()
			return nil
		end,
		done = function()
			return false -- endet nach Zeit
		end,
	},
}

------------------------------------------------------------------------
-- Ablauf
------------------------------------------------------------------------
local running = false

local function finish()
	running = false
	gui.Enabled = false
	setTarget(nil)
	ActionRemote:FireServer("TutorialDone")
end
skip.Activated:Connect(finish)

local function bounce()
	local t = (os.clock() * 3) % 2
	arrowGui.StudsOffset = Vector3.new(0, 3 + math.abs(t - 1) * 1.2, 0)
end

local function run()
	if running then
		return
	end
	running = true
	gui.Enabled = true
	rescale()
	local i = 1
	local stepStart = os.clock()
	local function begin(n: number)
		i = n
		stepStart = os.clock()
		for _, kind in { "Stain", "Orb", "Cursed" } do
			base[kind] = did(kind)
		end
		stepLabel.Text = "TUTORIAL  " .. n .. "/" .. #steps
		local s = TweenService:Create(box, TweenInfo.new(0.15), { BackgroundColor3 = Color3.fromRGB(50, 90, 60) })
		s:Play()
		s.Completed:Once(function()
			TweenService:Create(box, TweenInfo.new(0.4), { BackgroundColor3 = Color3.fromRGB(28, 26, 50) }):Play()
		end)
	end
	begin(1)
	while running and player.Parent do
		local step = steps[i]
		-- Runde vorbei, bevor die Putz-Schritte geschafft sind: zurück zu START
		if i >= 3 and i <= 5 and not playing() then
			begin(2)
			step = steps[i]
		end
		if step.skipIf and playing() and os.clock() - stepStart > 2 and step.skipIf() then
			begin(i + 1)
		elseif step.done() then
			if i == 1 and playing() then
				begin(3)
			else
				begin(i + 1)
			end
		elseif i == #steps and os.clock() - stepStart > 12 then
			finish()
			break
		end
		if i > #steps then
			finish()
			break
		end
		bodyLabel.Text = steps[i].text()
		setTarget(steps[i].target())
		bounce()
		task.wait(0.1)
	end
end

local function check()
	local v = player:GetAttribute("TutorialDone")
	if v == false then
		task.spawn(run)
	elseif v == true and running then
		running = false
		gui.Enabled = false
		setTarget(nil)
	end
end
player:GetAttributeChangedSignal("TutorialDone"):Connect(check)
player.CharacterAdded:Connect(function()
	a0.Parent = nil
end)
check()
