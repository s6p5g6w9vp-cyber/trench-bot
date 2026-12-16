-- Slime Thieves – Client: HUD, Menüs, Meldungen und hüpfende Schleime. Läuft auf PC, Handy und Konsole.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")

local Config = require(ReplicatedStorage.Shared.Config)
local Util = require(ReplicatedStorage.Shared.Util)

local player = Players.LocalPlayer
local remotes = ReplicatedStorage:WaitForChild("Remotes")
local StateRemote = remotes:WaitForChild("State") :: RemoteEvent
local NotifyRemote = remotes:WaitForChild("Notify") :: RemoteEvent
local ActionRemote = remotes:WaitForChild("Action") :: RemoteEvent
local PetCatchRemote = remotes:WaitForChild("PetCatch") :: RemoteEvent

local state: any = nil
local displayedCoins = 0

------------------------------------------------------------------------
-- UI-Bausteine
------------------------------------------------------------------------
local FONT = Enum.Font.FredokaOne

local function corner(parent: Instance, r: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r or 12)
	c.Parent = parent
end

local function stroke(parent: Instance, color: Color3?, t: number?)
	local s = Instance.new("UIStroke")
	s.Color = color or Color3.fromRGB(30, 20, 50)
	s.Thickness = t or 3
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function text(parent: Instance, props: any): TextLabel
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Font = FONT
	t.TextScaled = true
	t.TextColor3 = Color3.new(1, 1, 1)
	t.TextStrokeTransparency = 0.3
	for k, v in props do
		(t :: any)[k] = v
	end
	t.Parent = parent
	return t
end

local function button(parent: Instance, label: string, color: Color3, onClick: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Font = FONT
	b.TextScaled = true
	b.Text = label
	b.TextColor3 = Color3.new(1, 1, 1)
	b.TextStrokeTransparency = 0.3
	b.BackgroundColor3 = color
	b.AutoButtonColor = true
	corner(b)
	stroke(b)
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 6)
	pad.PaddingBottom = UDim.new(0, 6)
	pad.PaddingLeft = UDim.new(0, 6)
	pad.PaddingRight = UDim.new(0, 6)
	pad.Parent = b
	b.Parent = parent
	b.Activated:Connect(function()
		local s = b.Size
		TweenService:Create(b, TweenInfo.new(0.06), { Size = UDim2.new(s.X.Scale * 0.92, s.X.Offset * 0.92, s.Y.Scale * 0.92, s.Y.Offset * 0.92) }):Play()
		task.delay(0.06, function()
			TweenService:Create(b, TweenInfo.new(0.12, Enum.EasingStyle.Back), { Size = s }):Play()
		end)
		onClick()
	end)
	return b
end

local gui = Instance.new("ScreenGui")
gui.Name = "SchleimHUD"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = false
gui.Parent = player:WaitForChild("PlayerGui")

------------------------------------------------------------------------
-- Oben: Münzen + Einkommen
------------------------------------------------------------------------
local top = Instance.new("Frame")
top.AnchorPoint = Vector2.new(0.5, 0)
top.Position = UDim2.new(0.5, 0, 0, 8)
top.Size = UDim2.fromOffset(320, 80)
top.BackgroundColor3 = Color3.fromRGB(60, 40, 100)
corner(top, 16)
stroke(top)
top.Parent = gui

local coinsLabel = text(top, { Size = UDim2.new(1, -16, 0.6, 0), Position = UDim2.fromOffset(8, 4), Text = "🪙 0" })
local incomeLabel = text(top, {
	Size = UDim2.new(1, -16, 0.35, 0),
	Position = UDim2.new(0, 8, 0.62, 0),
	Text = "+0/s",
	TextColor3 = Color3.fromRGB(150, 255, 150),
})
local capLabel = text(gui, {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 92),
	Size = UDim2.fromOffset(260, 28),
	Text = "Schleime: 0/10",
})

------------------------------------------------------------------------
-- Panels
------------------------------------------------------------------------
local panels = {}
local function panel(title: string): Frame
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = UDim2.fromOffset(380, 360)
	f.BackgroundColor3 = Color3.fromRGB(45, 30, 80)
	f.Visible = false
	corner(f, 18)
	stroke(f, nil, 4)
	local sizeLimit = Instance.new("UISizeConstraint")
	sizeLimit.MaxSize = Vector2.new(380, 360)
	sizeLimit.Parent = f
	text(f, { Size = UDim2.new(1, -60, 0, 40), Position = UDim2.fromOffset(12, 8), Text = title, TextXAlignment = Enum.TextXAlignment.Left })
	local close = button(f, "X", Color3.fromRGB(230, 70, 70), function()
		f.Visible = false
	end)
	close.Size = UDim2.fromOffset(40, 40)
	close.Position = UDim2.new(1, -48, 0, 8)
	local body = Instance.new("ScrollingFrame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(12, 56)
	body.Size = UDim2.new(1, -24, 1, -68)
	body.ScrollBarThickness = 6
	body.AutomaticCanvasSize = Enum.AutomaticSize.Y
	body.CanvasSize = UDim2.new()
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 8)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = body
	body.Parent = f
	f.Parent = gui
	table.insert(panels, f)
	return f
end

local function toggle(f: Frame)
	local open = not f.Visible
	for _, p in panels do
		p.Visible = false
	end
	f.Visible = open
	if open then
		f.Size = UDim2.fromOffset(300, 280)
		TweenService:Create(f, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Size = UDim2.fromOffset(380, 360) }):Play()
	end
end

-- Upgrades
local upgradePanel = panel("⚡ Upgrades")
local upgradeButtons = {}
for i, key in { "Capacity", "Luck", "Speed", "AutoMerge", "Pet" } do
	local b = button(upgradePanel.Body, "", Color3.fromRGB(80, 170, 255), function()
		ActionRemote:FireServer("Upgrade", key)
	end)
	b.LayoutOrder = i
	b.Size = UDim2.new(1, -8, 0, 56)
	upgradeButtons[key] = b
end

-- Rebirth
local rebirthPanel = panel("🌀 Rebirth")
local rebirthInfo = text(rebirthPanel.Body, { Size = UDim2.new(1, -8, 0, 140), TextWrapped = true, Text = "" })
rebirthInfo.LayoutOrder = 1
local rebirthBtn = button(rebirthPanel.Body, "REBIRTH", Color3.fromRGB(255, 170, 40), function()
	ActionRemote:FireServer("Rebirth")
end)
rebirthBtn.LayoutOrder = 2
rebirthBtn.Size = UDim2.new(1, -8, 0, 60)

-- Codes & Shop
local shopPanel = panel("🎁 Codes & Shop")
local box = Instance.new("TextBox")
box.LayoutOrder = 1
box.Size = UDim2.new(1, -8, 0, 50)
box.PlaceholderText = "Code eingeben..."
box.Text = ""
box.Font = FONT
box.TextScaled = true
box.BackgroundColor3 = Color3.fromRGB(240, 240, 255)
box.TextColor3 = Color3.fromRGB(40, 30, 70)
corner(box)
box.Parent = shopPanel.Body
local redeem = button(shopPanel.Body, "Einlösen", Color3.fromRGB(90, 200, 120), function()
	ActionRemote:FireServer("Code", box.Text)
	box.Text = ""
end)
redeem.LayoutOrder = 2
redeem.Size = UDim2.new(1, -8, 0, 48)
local pass2x = button(shopPanel.Body, "💰 2x Münzen (Game Pass)", Color3.fromRGB(255, 120, 200), function()
	ActionRemote:FireServer("BuyPass", "DoubleCoins")
end)
pass2x.LayoutOrder = 3
pass2x.Size = UDim2.new(1, -8, 0, 52)
local passVip = button(shopPanel.Body, "👑 VIP: Glück + Platz", Color3.fromRGB(170, 100, 255), function()
	ActionRemote:FireServer("BuyPass", "VIP")
end)
passVip.LayoutOrder = 4
passVip.Size = UDim2.new(1, -8, 0, 52)

-- Sammelbuch (Index): treibt das "alle sammeln"-Gefühl
local indexPanel = panel("📖 Schleim-Index")
local indexRows = {}
for tier, info in Config.Tiers do
	local row = text(indexPanel.Body, { Size = UDim2.new(1, -8, 0, 32), TextXAlignment = Enum.TextXAlignment.Left, Text = "" })
	row.LayoutOrder = tier
	indexRows[tier] = { row = row, info = info }
end

------------------------------------------------------------------------
-- Untere Leiste
------------------------------------------------------------------------
local bar = Instance.new("Frame")
bar.AnchorPoint = Vector2.new(0.5, 1)
bar.Position = UDim2.new(0.5, 0, 1, -10)
bar.Size = UDim2.new(0.95, 0, 0, 70)
bar.BackgroundTransparency = 1
bar.Parent = gui
local sizeLimit = Instance.new("UISizeConstraint")
sizeLimit.MaxSize = Vector2.new(720, 70)
sizeLimit.Parent = bar
local barList = Instance.new("UIListLayout")
barList.FillDirection = Enum.FillDirection.Horizontal
barList.HorizontalAlignment = Enum.HorizontalAlignment.Center
barList.Padding = UDim.new(0, 8)
barList.Parent = bar

local function barButton(label: string, color: Color3, fn: () -> ())
	local b = button(bar, label, color, fn)
	b.Size = UDim2.new(1 / 6, -8, 1, 0)
	return b
end

local mergeBtn = barButton("🧬 Fusion", Color3.fromRGB(90, 220, 120), function()
	ActionRemote:FireServer("Merge")
end)
barButton("⚡ Upgrades", Color3.fromRGB(80, 170, 255), function()
	toggle(upgradePanel)
end)
barButton("🌀 Rebirth", Color3.fromRGB(255, 170, 40), function()
	toggle(rebirthPanel)
end)
barButton("📖 Index", Color3.fromRGB(200, 120, 255), function()
	toggle(indexPanel)
end)
local dailyBtn = barButton("📅 Täglich", Color3.fromRGB(255, 210, 60), function()
	ActionRemote:FireServer("Daily")
end)
barButton("🎁 Shop", Color3.fromRGB(255, 110, 170), function()
	toggle(shopPanel)
end)

------------------------------------------------------------------------
-- Meldungen
------------------------------------------------------------------------
local toastHolder = Instance.new("Frame")
toastHolder.AnchorPoint = Vector2.new(0.5, 0)
toastHolder.Position = UDim2.new(0.5, 0, 0, 130)
toastHolder.Size = UDim2.fromOffset(420, 200)
toastHolder.BackgroundTransparency = 1
toastHolder.Parent = gui
local toastList = Instance.new("UIListLayout")
toastList.HorizontalAlignment = Enum.HorizontalAlignment.Center
toastList.Padding = UDim.new(0, 4)
toastList.Parent = toastHolder

NotifyRemote.OnClientEvent:Connect(function(msg: string, color: Color3)
	local t = text(toastHolder, { Size = UDim2.new(1, 0, 0, 36), Text = msg, TextColor3 = color, TextTransparency = 1 })
	TweenService:Create(t, TweenInfo.new(0.2), { TextTransparency = 0 }):Play()
	task.delay(2.5, function()
		TweenService:Create(t, TweenInfo.new(0.4), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		task.wait(0.4)
		t:Destroy()
	end)
end)

------------------------------------------------------------------------
-- Zustand anzeigen
------------------------------------------------------------------------
local function hasPair(slimes): boolean
	for tier = 1, Config.MaxTier - 1 do
		if slimes[tier] >= 2 then
			return true
		end
	end
	return false
end

local function refresh()
	if not state then
		return
	end
	incomeLabel.Text = "+" .. Util.format(state.income) .. "/s  (x" .. state.multiplier .. ")"
	capLabel.Text = "Schleime: " .. Util.totalSlimes(state) .. "/" .. state.capacity

	for key, b in upgradeButtons do
		local u = Config.Upgrades[key]
		local level = state.upgrades[key]
		if level >= u.max then
			b.Text = u.label .. " - MAX"
			b.BackgroundColor3 = Color3.fromRGB(100, 100, 120)
		else
			local cost = Util.upgradeCost(key, level)
			b.Text = u.label .. "  (Lv " .. level .. ")  🪙" .. Util.format(cost)
			b.BackgroundColor3 = state.coins >= cost and Color3.fromRGB(80, 200, 120) or Color3.fromRGB(80, 120, 180)
		end
	end

	local cost = Util.rebirthCost(state.rebirths)
	local nextMult = 1 + (state.rebirths + 1) * Config.RebirthBonus
	rebirthInfo.Text = string.format(
		"Rebirths: %d\nKosten: 🪙%s\nNeuer Bonus: x%s Einkommen\nAlle 3 Rebirths: bessere wilde Schleime!\n(Auto-Fusion bleibt)",
		state.rebirths,
		Util.format(cost),
		tostring(nextMult)
	)
	rebirthBtn.BackgroundColor3 = state.coins >= cost and Color3.fromRGB(255, 170, 40) or Color3.fromRGB(110, 100, 90)

	for tier, r in indexRows do
		if tier <= state.bestTier then
			local extra = ""
			if state.golden[tier] > 0 then
				extra ..= "  ✨" .. state.golden[tier]
			end
			if state.shadow[tier] > 0 then
				extra ..= "  🌑" .. state.shadow[tier]
			end
			r.row.Text = tier .. ". " .. r.info.name .. "  x" .. state.slimes[tier] .. extra .. "   (+" .. Util.format(r.info.income) .. "/s)"
			r.row.TextColor3 = r.info.color
		else
			r.row.Text = tier .. ". ???"
			r.row.TextColor3 = Color3.fromRGB(130, 130, 150)
		end
	end

	-- Hinweise, damit neue Spieler sofort wissen, was zu tun ist
	mergeBtn.Text = hasPair(state.slimes) and "🧬 FUSION!" or "🧬 Fusion"
	local dailyReady = os.time() - state.daily.last >= Config.DailyCooldown
	dailyBtn.Text = dailyReady and "📅 BEREIT!" or "📅 Täglich"
end

StateRemote.OnClientEvent:Connect(function(newState)
	state = newState
	refresh()
end)

-- Pulsierender Fusion-Button, wenn ein Paar bereit ist
task.spawn(function()
	while true do
		task.wait(0.6)
		if state and hasPair(state.slimes) then
			local scale = mergeBtn:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
			scale.Parent = mergeBtn
			scale.Scale = 1.1
			TweenService:Create(scale, TweenInfo.new(0.5), { Scale = 1 }):Play()
		end
	end
end)

------------------------------------------------------------------------
-- Animationen: Münzzähler & hüpfende Schleime
------------------------------------------------------------------------
local bouncy: { [BasePart]: { base: CFrame, phase: number } } = {}

local function track(p: Instance)
	if p:IsA("BasePart") then
		bouncy[p] = { base = p.CFrame, phase = math.random() * math.pi * 2 }
	end
end
for _, p in CollectionService:GetTagged("Bouncy") do
	track(p)
end
CollectionService:GetInstanceAddedSignal("Bouncy"):Connect(track)
CollectionService:GetInstanceRemovedSignal("Bouncy"):Connect(function(p)
	bouncy[p :: BasePart] = nil
end)

RunService.RenderStepped:Connect(function(dt)
	if state then
		displayedCoins += (state.coins - displayedCoins) * math.min(dt * 8, 1)
		coinsLabel.Text = "🪙 " .. Util.format(displayedCoins)
	end
	local t = os.clock()
	for p, info in bouncy do
		local w = t * 4 + info.phase
		local h = math.abs(math.sin(w)) * 1.2
		p.CFrame = info.base * CFrame.new(0, h, 0) * CFrame.Angles(0, w * 0.2, 0)
	end
end)

------------------------------------------------------------------------
-- Haustiere: lokal gerendert für alle Spieler (flüssig, kein Server-Lag)
------------------------------------------------------------------------
local petFolder = Instance.new("Folder")
petFolder.Name = "Pets"
petFolder.Parent = workspace

type Pet = { part: Part, tier: number, pos: Vector3, jumpTo: Vector3?, jumpStart: number }
local pets: { [Player]: Pet } = {}

local function makePet(tier: number): Part
	local info = Config.Tiers[tier]
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Ball
	p.Size = Vector3.new(2.2, 1.9, 2.2)
	p.Color = info.color
	p.Material = Enum.Material.Glass
	p.Transparency = 0.1
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	for _, side in { -1, 1 } do
		local eye = Instance.new("Part")
		eye.Shape = Enum.PartType.Ball
		eye.Size = Vector3.new(0.45, 0.45, 0.45)
		eye.Color = Color3.new(0, 0, 0)
		eye.Anchored = false
		eye.CanCollide = false
		eye.Massless = true
		eye.CFrame = p.CFrame * CFrame.new(side * 0.45, 0.25, -0.95)
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = p
		weld.Part1 = eye
		weld.Parent = eye
		eye.Parent = p
	end
	p.Parent = petFolder
	return p
end

PetCatchRemote.OnClientEvent:Connect(function(owner: Player, pos: Vector3)
	local pet = pets[owner]
	if pet then
		pet.jumpTo = pos
		pet.jumpStart = os.clock()
	end
end)

RunService.RenderStepped:Connect(function(dt)
	local t = os.clock()
	for _, other in Players:GetPlayers() do
		local level = other:GetAttribute("PetLevel") or 0
		local tier = other:GetAttribute("PetTier") or 1
		local root = other.Character and other.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local pet = pets[other]
		if level <= 0 or not root then
			if pet then
				pet.part:Destroy()
				pets[other] = nil
			end
			continue
		end
		if not pet or pet.tier ~= tier then
			if pet then
				pet.part:Destroy()
			end
			pet = { part = makePet(tier), tier = tier, pos = root.Position, jumpTo = nil, jumpStart = 0 }
			pets[other] = pet
		end
		-- Folgt seitlich hinter dem Spieler, hüpft dabei
		local target = (root.CFrame * CFrame.new(3, -1.5, 3)).Position
		pet.pos = pet.pos:Lerp(target, math.min(dt * 6, 1))
		local pos = pet.pos + Vector3.new(0, math.abs(math.sin(t * 6)) * 0.8, 0)
		-- Fang-Sprung: 0.35s hin zum Schleim und zurück
		if pet.jumpTo then
			local k = (t - pet.jumpStart) / 0.35
			if k >= 1 then
				pet.jumpTo = nil
			else
				local arc = math.sin(k * math.pi)
				pos = pos:Lerp(pet.jumpTo, arc) + Vector3.new(0, arc * 4, 0)
			end
		end
		local look = Vector3.new(root.Position.X, pos.Y, root.Position.Z)
		if (look - pos).Magnitude > 0.1 then
			pet.part.CFrame = CFrame.lookAt(pos, look)
		else
			pet.part.CFrame = CFrame.new(pos)
		end
	end
	for other, pet in pets do
		if not other.Parent then
			pet.part:Destroy()
			pets[other] = nil
		end
	end
end)

------------------------------------------------------------------------
-- Spieler gegen Spieler: Schubsen, Schild, Klau-Anzeige
------------------------------------------------------------------------
local UserInputService = game:GetService("UserInputService")
local KnockRemote = remotes:WaitForChild("Knock") :: RemoteEvent
local PushFxRemote = remotes:WaitForChild("PushFx") :: RemoteEvent

-- Große Aktionsknöpfe rechts (gut mit dem Daumen am Handy erreichbar)
local actionsFrame = Instance.new("Frame")
-- Rechts mittig: frei vom Sprung-Knopf (rechts unten) am Handy
actionsFrame.AnchorPoint = Vector2.new(1, 0.5)
actionsFrame.Position = UDim2.new(1, -12, 0.5, -30)
actionsFrame.Size = UDim2.fromOffset(90, 190)
actionsFrame.BackgroundTransparency = 1
actionsFrame.Parent = gui
local actionsList = Instance.new("UIListLayout")
actionsList.Padding = UDim.new(0, 10)
actionsList.VerticalAlignment = Enum.VerticalAlignment.Center
actionsList.SortOrder = Enum.SortOrder.LayoutOrder
actionsList.Parent = actionsFrame

local pushReadyAt = 0
local function doPush()
	if os.clock() < pushReadyAt then
		return
	end
	pushReadyAt = os.clock() + Config.Push.cooldown
	ActionRemote:FireServer("Push")
end

local shieldBtn = button(actionsFrame, "🛡️\nSchild", Color3.fromRGB(80, 160, 255), function()
	ActionRemote:FireServer("Shield")
end)
shieldBtn.LayoutOrder = 1
shieldBtn.Size = UDim2.fromOffset(88, 88)
local pushBtn = button(actionsFrame, "👊\nSchubsen", Color3.fromRGB(255, 90, 90), doPush)
pushBtn.LayoutOrder = 2
pushBtn.Size = UDim2.fromOffset(88, 88)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.F or input.KeyCode == Enum.KeyCode.ButtonX then
		doPush()
	end
end)

-- Großer Hinweis, während man einen geklauten Schleim trägt
local carryLabel = text(gui, {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 125),
	Size = UDim2.fromOffset(420, 44),
	Text = "",
	TextColor3 = Color3.fromRGB(255, 220, 80),
	Visible = false,
})

local function refreshPvP()
	if not state then
		return
	end
	if state.shieldLeft > 0 then
		shieldBtn.Text = "🛡️\n" .. state.shieldLeft .. "s"
		shieldBtn.BackgroundColor3 = Color3.fromRGB(80, 200, 255)
	elseif state.shieldCooldown > 0 then
		shieldBtn.Text = "🛡️\n⏳" .. state.shieldCooldown .. "s"
		shieldBtn.BackgroundColor3 = Color3.fromRGB(90, 100, 130)
	else
		shieldBtn.Text = "🛡️\nSchild"
		shieldBtn.BackgroundColor3 = Color3.fromRGB(80, 160, 255)
	end
	carryLabel.Visible = state.carrying
	carryLabel.Text = "🦹 Bring ihn zu deiner Farm! " .. state.carryLeft .. "s"
	toastHolder.Position = UDim2.new(0.5, 0, 0, state.carrying and 175 or 130)
end
StateRemote.OnClientEvent:Connect(refreshPvP)

RunService.Heartbeat:Connect(function()
	local left = pushReadyAt - os.clock()
	pushBtn.Text = left > 0 and ("👊\n" .. string.format("%.1f", left)) or "👊\nSchubsen"
	pushBtn.BackgroundColor3 = left > 0 and Color3.fromRGB(130, 90, 90) or Color3.fromRGB(255, 90, 90)
end)

-- Geschubst werden: Rückstoß auf den eigenen Charakter (der Client steuert seine Physik)
KnockRemote.OnClientEvent:Connect(function(velocity: Vector3)
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hrp or not hum then
		return
	end
	hum.PlatformStand = true
	hrp.AssemblyLinearVelocity = velocity + Vector3.new(0, 35, 0)
	hrp.AssemblyAngularVelocity = Vector3.new(math.random(-8, 8), 0, math.random(-8, 8))
	task.delay(0.7, function()
		hum.PlatformStand = false
		hum:ChangeState(Enum.HumanoidStateType.GettingUp)
	end)
end)

-- Schubs-Effekt: Druckwelle
PushFxRemote.OnClientEvent:Connect(function(pos: Vector3)
	local ring = Instance.new("Part")
	ring.Shape = Enum.PartType.Cylinder
	ring.Size = Vector3.new(0.3, 2, 2)
	ring.CFrame = CFrame.new(pos - Vector3.new(0, 2.5, 0)) * CFrame.Angles(0, 0, math.rad(90))
	ring.Material = Enum.Material.Neon
	ring.Color = Color3.fromRGB(255, 255, 255)
	ring.Transparency = 0.2
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.Parent = workspace
	local d = Config.Push.range * 2
	TweenService:Create(ring, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.3, d, d),
		Transparency = 1,
	}):Play()
	task.delay(0.4, function()
		ring:Destroy()
	end)
end)

-- Am eigenen Nest keine "Klauen"-Aufforderung zeigen
local function hideOwnPrompt(inst: Instance)
	if inst:IsA("ProximityPrompt") and inst:GetAttribute("OwnerId") == player.UserId then
		inst.Enabled = false
	end
end
local worldFolder = workspace:WaitForChild("SchleimWelt")
for _, inst in worldFolder:GetDescendants() do
	hideOwnPrompt(inst)
end
worldFolder.DescendantAdded:Connect(hideOwnPrompt)

-- Handy/Tablet: Menüleiste als Spalte links mittig, damit sie nicht über dem Joystick liegt
if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
	bar.AnchorPoint = Vector2.new(0, 0.5)
	bar.Position = UDim2.new(0, 8, 0.5, 10)
	bar.Size = UDim2.fromOffset(92, 290)
	sizeLimit.MaxSize = Vector2.new(92, 290)
	barList.FillDirection = Enum.FillDirection.Vertical
	barList.VerticalAlignment = Enum.VerticalAlignment.Center
	barList.Padding = UDim.new(0, 6)
	for _, child in bar:GetChildren() do
		if child:IsA("TextButton") then
			child.Size = UDim2.new(1, 0, 1 / 6, -6)
		end
	end
end

-- Diebes-Fusion: Lichtsäule über dem Dieb, für alle sichtbar
local HeistFxRemote = remotes:WaitForChild("HeistFx") :: RemoteEvent
HeistFxRemote.OnClientEvent:Connect(function(thief: Player, golden: boolean)
	local hrp = thief.Character and thief.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end
	local beam = Instance.new("Part")
	beam.Shape = Enum.PartType.Cylinder
	beam.Size = Vector3.new(60, 4, 4)
	beam.CFrame = CFrame.new(hrp.Position + Vector3.new(0, 28, 0)) * CFrame.Angles(0, 0, math.rad(90))
	beam.Material = Enum.Material.Neon
	beam.Color = golden and Color3.fromRGB(255, 205, 40) or Color3.fromRGB(140, 255, 120)
	beam.Transparency = 0.2
	beam.Anchored = true
	beam.CanCollide = false
	beam.CanQuery = false
	beam.CanTouch = false
	beam.Parent = workspace
	TweenService:Create(beam, TweenInfo.new(1.2), { Size = Vector3.new(60, 12, 12), Transparency = 1 }):Play()
	task.delay(1.3, function()
		beam:Destroy()
	end)
end)
