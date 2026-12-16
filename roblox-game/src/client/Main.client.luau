-- Client: HUD, Menüs, Meldungen und hüpfende Schleime. Läuft auf PC, Handy und Konsole.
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
for i, key in { "Capacity", "Luck", "Speed", "AutoMerge" } do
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
	capLabel.Text = "Schleime: " .. Util.slimeCount(state.slimes) .. "/" .. state.capacity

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
			r.row.Text = tier .. ". " .. r.info.name .. "  x" .. state.slimes[tier] .. "   (+" .. Util.format(r.info.income) .. "/s)"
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
