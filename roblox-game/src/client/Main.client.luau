-- Slime Fusion – Client: HUD, Menüs, Meldungen und hüpfende Schleime. Läuft auf PC, Handy und Konsole.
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
-- Sounds
------------------------------------------------------------------------
local SoundService = game:GetService("SoundService")
local soundCache: { [string]: Sound } = {}

-- 2D-Sound (UI) oder 3D-Sound an einer Position
local function playSound(name: string, pos: Vector3?, pitchJitter: number?)
	local cfg = Config.Sounds[name]
	if not cfg or cfg.id == "" then
		return
	end
	local pitch = cfg.pitch * (1 + (math.random() - 0.5) * (pitchJitter or 0.1))
	if pos then
		local holder = Instance.new("Part")
		holder.Anchored = true
		holder.CanCollide = false
		holder.CanQuery = false
		holder.CanTouch = false
		holder.Transparency = 1
		holder.Size = Vector3.one
		holder.Position = pos
		local snd = Instance.new("Sound")
		snd.SoundId = cfg.id
		snd.Volume = cfg.volume
		snd.PlaybackSpeed = pitch
		snd.RollOffMaxDistance = 120
		snd.Parent = holder
		holder.Parent = workspace
		snd:Play()
		task.delay(3, function()
			holder:Destroy()
		end)
		return
	end
	local snd = soundCache[name]
	if not snd then
		snd = Instance.new("Sound")
		snd.SoundId = cfg.id
		snd.Volume = cfg.volume
		snd.Parent = SoundService
		soundCache[name] = snd
	end
	snd.PlaybackSpeed = pitch
	SoundService:PlayLocalSound(snd)
end

-- Hintergrundmusik (falls in Config eingetragen)
if Config.Sounds.Music.id ~= "" then
	local music = Instance.new("Sound")
	music.SoundId = Config.Sounds.Music.id
	music.Volume = Config.Sounds.Music.volume
	music.Looped = true
	music.Parent = SoundService
	music:Play()
end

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

-- Farbverlauf: oben heller, unten dunkler (wirkt mit jeder Hintergrundfarbe, auch wenn sie sich ändert)
local function shade(parent: Instance, top: Color3?, bottom: Color3?)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(top or Color3.new(1, 1, 1), bottom or Color3.fromRGB(150, 150, 160))
	g.Rotation = 90
	g.Parent = parent
end

-- Glanzstreifen oben, wie bei Bonbon-Knöpfen
local function gloss(parent: GuiObject, radius: UDim?)
	local f = Instance.new("Frame")
	f.Name = "Gloss"
	f.AnchorPoint = Vector2.new(0.5, 0)
	f.Position = UDim2.new(0.5, 0, 0, 3)
	f.Size = UDim2.new(1, -10, 0.45, 0)
	f.BackgroundColor3 = Color3.new(1, 1, 1)
	f.BorderSizePixel = 0
	f.Active = false
	local c = Instance.new("UICorner")
	c.CornerRadius = radius or UDim.new(0, 10)
	c.Parent = f
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Transparency = NumberSequence.new(0.55, 1)
	g.Parent = f
	f.Parent = parent
	return f
end

local function textOutline(parent: Instance, t: number?)
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	s.Color = Color3.fromRGB(30, 20, 50)
	s.Thickness = t or 2
	s.Parent = parent
end

local function text(parent: Instance, props: any): TextLabel
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Font = FONT
	t.TextScaled = true
	t.TextColor3 = Color3.new(1, 1, 1)
	t.TextStrokeTransparency = 1
	textOutline(t)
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
	b.TextStrokeTransparency = 1
	b.BackgroundColor3 = color
	b.AutoButtonColor = true
	corner(b, 14)
	stroke(b, Color3.fromRGB(25, 15, 45), 3.5)
	textOutline(b)
	shade(b)
	gloss(b)
	-- leicht größer beim Drüberfahren (PC)
	local scale = Instance.new("UIScale")
	scale.Parent = b
	b.MouseEnter:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.12), { Scale = 1.06 }):Play()
	end)
	b.MouseLeave:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.12), { Scale = 1 }):Play()
	end)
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
		playSound("Click", nil, 0.05)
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
top.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
corner(top, 18)
stroke(top, Color3.fromRGB(25, 15, 45), 4)
shade(top, Color3.fromRGB(110, 70, 190), Color3.fromRGB(50, 30, 95))
gloss(top, UDim.new(0, 14))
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
	Text = "Slimes: 0/10",
})
-- Event-Countdown: gibt allen einen Grund zu bleiben
local eventLabel = text(gui, {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 122),
	Size = UDim2.fromOffset(420, 26),
	Text = "",
	TextColor3 = Color3.fromRGB(255, 255, 255),
})
-- Nächstes Ziel: immer klar, worauf man hinarbeitet
local goalLabel = text(gui, {
	Position = UDim2.fromOffset(12, 60),
	Size = UDim2.fromOffset(330, 26),
	Text = "",
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.fromRGB(255, 240, 150),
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
	f.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	f.Visible = false
	corner(f, 20)
	stroke(f, Color3.fromRGB(25, 15, 45), 5)
	shade(f, Color3.fromRGB(95, 60, 160), Color3.fromRGB(40, 25, 75))
	-- Kopfzeile
	local head = Instance.new("Frame")
	head.Size = UDim2.new(1, 0, 0, 56)
	head.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	head.BorderSizePixel = 0
	corner(head, 20)
	shade(head, Color3.fromRGB(255, 120, 200), Color3.fromRGB(170, 70, 230))
	head.Parent = f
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
box.PlaceholderText = "Enter code..."
box.Text = ""
box.Font = FONT
box.TextScaled = true
box.BackgroundColor3 = Color3.fromRGB(240, 240, 255)
box.TextColor3 = Color3.fromRGB(40, 30, 70)
corner(box)
box.Parent = shopPanel.Body
local redeem = button(shopPanel.Body, "Redeem", Color3.fromRGB(90, 200, 120), function()
	ActionRemote:FireServer("Code", box.Text)
	box.Text = ""
end)
redeem.LayoutOrder = 2
redeem.Size = UDim2.new(1, -8, 0, 48)
local pass2x = button(shopPanel.Body, "💰 2x Coins (Game Pass)", Color3.fromRGB(255, 120, 200), function()
	ActionRemote:FireServer("BuyPass", "DoubleCoins")
end)
pass2x.LayoutOrder = 3
pass2x.Size = UDim2.new(1, -8, 0, 52)
local passVip = button(shopPanel.Body, "👑 VIP: Luck + Space", Color3.fromRGB(170, 100, 255), function()
	ActionRemote:FireServer("BuyPass", "VIP")
end)
passVip.LayoutOrder = 4
passVip.Size = UDim2.new(1, -8, 0, 52)
for i, product in Config.Products do
	local b = button(shopPanel.Body, product.label .. " (Robux)", Color3.fromRGB(255, 190, 40), function()
		ActionRemote:FireServer("BuyProduct", product.key)
	end)
	b.LayoutOrder = 4 + i
	b.Size = UDim2.new(1, -8, 0, 52)
end

-- Sammelbuch (Index): treibt das "alle sammeln"-Gefühl
local indexPanel = panel("📖 Slime Index")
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

local mergeBtn = barButton("🧬 Fuse", Color3.fromRGB(90, 220, 120), function()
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
local dailyBtn = barButton("📅 Daily", Color3.fromRGB(255, 210, 60), function()
	ActionRemote:FireServer("Daily")
end)
barButton("🎁 Shop", Color3.fromRGB(255, 110, 170), function()
	toggle(shopPanel)
end)

-- Fusionsmaschine und Verkaufsstände in der Welt (ProximityPrompt mit Attribut)
local panelsByName = { Upgrades = upgradePanel, Rebirth = rebirthPanel, Shop = shopPanel, Index = indexPanel }
game:GetService("ProximityPromptService").PromptTriggered:Connect(function(pp: ProximityPrompt)
	local action = pp:GetAttribute("Action")
	local panelName = pp:GetAttribute("Panel")
	if action == "Merge" then
		ActionRemote:FireServer("Merge")
	elseif panelName and panelsByName[panelName] then
		local f = panelsByName[panelName]
		if not f.Visible then
			toggle(f)
		end
	end
end)

------------------------------------------------------------------------
-- Meldungen
------------------------------------------------------------------------
local toastHolder = Instance.new("Frame")
toastHolder.AnchorPoint = Vector2.new(0.5, 0)
toastHolder.Position = UDim2.new(0.5, 0, 0, 160)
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
	incomeLabel.Text = "+" .. Util.format(state.income) .. "/s  (x" .. state.multiplier .. ")" .. (state.friendBoost > 0 and "  👫" or "")
	capLabel.Text = "Slimes: " .. Util.totalSlimes(state) .. "/" .. state.capacity
	if state.bestTier < Config.MaxTier then
		local have = state.slimes[state.bestTier]
		local nextName = Config.Tiers[state.bestTier + 1].name
		if have >= 2 then
			goalLabel.Text = "🎯 Fuse now: NEW " .. nextName .. " slime!"
			goalLabel.TextColor3 = Color3.fromRGB(150, 255, 150)
		else
			goalLabel.Text = "🎯 Next: " .. nextName .. " (" .. have .. "/2 " .. Config.Tiers[state.bestTier].name .. ")"
			goalLabel.TextColor3 = Color3.fromRGB(255, 240, 150)
		end
	else
		goalLabel.Text = "👑 All slimes found! Rebirth for more."
	end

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
		"Rebirths: %d\nCost: 🪙%s\nNew bonus: x%s income\nEvery 3 rebirths: better wild slimes!\n(Auto Fuse and pet stay)",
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
	mergeBtn.Text = hasPair(state.slimes) and "🧬 FUSE!" or "🧬 Fuse"
	local dailyReady = os.time() - state.daily.last >= Config.DailyCooldown
	dailyBtn.Text = dailyReady and "📅 READY!" or "📅 Daily"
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
local cullDirty = false
CollectionService:GetInstanceRemovedSignal("Bouncy"):Connect(function(p)
	bouncy[p :: BasePart] = nil
	cullDirty = true
end)

-- Nur Schleime in der Nähe der Kamera animieren (Liste alle 0.3s neu), alle auf einmal per BulkMoveTo
local ANIM_RANGE = 150
local activeParts: { BasePart } = {}
local activeInfo = {}
local activeCFrames: { CFrame } = {}
local rainbowParts: { BasePart } = {}
local lastCull = 0
local lastCoinText = ""

RunService.RenderStepped:Connect(function(dt)
	if state then
		displayedCoins += (state.coins - displayedCoins) * math.min(dt * 8, 1)
		local txt = "🪙 " .. Util.format(displayedCoins)
		if txt ~= lastCoinText then
			coinsLabel.Text = txt
			lastCoinText = txt
		end
	end
	local t = os.clock()
	if cullDirty or t - lastCull > 0.3 then
		lastCull = t
		cullDirty = false
		table.clear(activeParts)
		table.clear(activeInfo)
		table.clear(rainbowParts)
		local cam = workspace.CurrentCamera.CFrame.Position
		for p, info in bouncy do
			if p.Parent and (info.base.Position - cam).Magnitude < ANIM_RANGE then
				table.insert(activeParts, p)
				table.insert(activeInfo, info)
				if p:GetAttribute("Tier") == Config.MaxTier and not p:GetAttribute("Mutation") then
					table.insert(rainbowParts, p)
				end
			end
		end
	end
	table.clear(activeCFrames)
	for i, info in activeInfo do
		local w = t * 4 + info.phase
		local h = math.abs(math.sin(w)) * 1.2
		activeCFrames[i] = info.base * CFrame.new(0, h, 0) * CFrame.Angles(math.sin(w * 2) * 0.12, math.sin(w * 0.5) * 0.6, math.cos(w * 2) * 0.12)
	end
	if #activeParts > 0 then
		workspace:BulkMoveTo(activeParts, activeCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
	-- Rainbow God schimmert in allen Farben
	for i, p in rainbowParts do
		p.Color = Color3.fromHSV((t * 0.25 + i * 0.1) % 1, 0.75, 1)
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
actionsFrame.Size = UDim2.fromOffset(90, 290)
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

local shieldBtn = button(actionsFrame, "🛡️\nShield", Color3.fromRGB(80, 160, 255), function()
	ActionRemote:FireServer("Shield")
end)
shieldBtn.LayoutOrder = 1
shieldBtn.Size = UDim2.fromOffset(88, 88)
local giftBtn = button(actionsFrame, "🎁\n5:00", Color3.fromRGB(120, 110, 140), function()
	ActionRemote:FireServer("Gift")
end)
giftBtn.LayoutOrder = 0
giftBtn.Size = UDim2.fromOffset(88, 88)
local pushBtn = button(actionsFrame, "👊\nPush", Color3.fromRGB(255, 90, 90), doPush)
pushBtn.LayoutOrder = 2
pushBtn.Size = UDim2.fromOffset(88, 88)
for _, b in { giftBtn, shieldBtn, pushBtn } do
	(b:FindFirstChildOfClass("UICorner") :: UICorner).CornerRadius = UDim.new(1, 0)
	local gl = b:FindFirstChild("Gloss") :: Frame
	gl.Size = UDim2.new(0.7, 0, 0.38, 0)
	gl.Position = UDim2.new(0.5, 0, 0, 5);
	(gl:FindFirstChildOfClass("UICorner") :: UICorner).CornerRadius = UDim.new(1, 0)
end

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
	Position = UDim2.new(0.5, 0, 0, 152),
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
		shieldBtn.Text = "🛡️\nShield"
		shieldBtn.BackgroundColor3 = Color3.fromRGB(80, 160, 255)
	end
	-- Spielzeit-Geschenk
	if state.giftLeft < 0 then
		giftBtn.Visible = false
	elseif state.giftLeft == 0 then
		giftBtn.Visible = true
		giftBtn.Text = "🎁\nCLAIM!"
		giftBtn.BackgroundColor3 = Color3.fromRGB(255, 200, 40)
		local scale = giftBtn:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
		scale.Parent = giftBtn
		scale.Scale = 1.12
		TweenService:Create(scale, TweenInfo.new(0.6), { Scale = 1 }):Play()
	else
		giftBtn.Visible = true
		giftBtn.Text = string.format("🎁\n%d:%02d", state.giftLeft // 60, state.giftLeft % 60)
		giftBtn.BackgroundColor3 = Color3.fromRGB(120, 110, 140)
	end
	carryLabel.Visible = state.carrying
	carryLabel.Text = "🦹 Bring it to your farm! " .. state.carryLeft .. "s"
	local tutorialShown = state.tutorialStep < 4 and not state.carrying
	toastHolder.Position = UDim2.new(0.5, 0, 0, 160 + (state.carrying and 45 or 0) + (tutorialShown and 62 or 0))
end
StateRemote.OnClientEvent:Connect(refreshPvP)

RunService.Heartbeat:Connect(function()
	local left = pushReadyAt - os.clock()
	pushBtn.Text = left > 0 and ("👊\n" .. string.format("%.1f", left)) or "👊\nPush"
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
	-- Aktionsknöpfe rechts etwas kleiner, damit 3 Stück auch auf kleine Handys passen
	actionsFrame.Size = UDim2.fromOffset(76, 240)
	actionsFrame.Position = UDim2.new(1, -10, 0.5, -10)
	actionsList.Padding = UDim.new(0, 8)
	for _, b in { giftBtn, shieldBtn, pushBtn } do
		b.Size = UDim2.fromOffset(72, 72)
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

------------------------------------------------------------------------
-- Effekte & Sounds vom Server
------------------------------------------------------------------------
local FxRemote = remotes:WaitForChild("Fx") :: RemoteEvent

-- Kleine Glibber-Explosion
local function burst(pos: Vector3, color: Color3?, count: number?)
	for _ = 1, count or 8 do
		local b = Instance.new("Part")
		b.Shape = Enum.PartType.Ball
		b.Size = Vector3.one * (0.5 + math.random() * 0.6)
		b.Color = color or Color3.fromRGB(140, 255, 120)
		b.Material = Enum.Material.Neon
		b.Anchored = true
		b.CanCollide = false
		b.CanQuery = false
		b.CanTouch = false
		b.Position = pos
		b.Parent = workspace
		local dir = Vector3.new(math.random() - 0.5, math.random() * 0.8, math.random() - 0.5).Unit
		TweenService:Create(b, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = pos + dir * (4 + math.random() * 3),
			Size = Vector3.one * 0.1,
			Transparency = 1,
		}):Play()
		task.delay(0.5, function()
			b:Destroy()
		end)
	end
end

-- Kurzer Bildschirm-Blitz für große Momente
local flash = Instance.new("Frame")
flash.Size = UDim2.fromScale(1, 1)
flash.BackgroundColor3 = Color3.new(1, 1, 1)
flash.BackgroundTransparency = 1
flash.ZIndex = 50
flash.Parent = gui
local function screenFlash(color: Color3)
	flash.BackgroundColor3 = color
	flash.BackgroundTransparency = 0.55
	TweenService:Create(flash, TweenInfo.new(0.5), { BackgroundTransparency = 1 }):Play()
end

FxRemote.OnClientEvent:Connect(function(kind: string, pos: Vector3?, color: Color3?)
	if kind == "Catch" and pos then
		burst(pos, color)
		playSound("Catch", pos)
	elseif kind == "Push" and pos then
		playSound("Push", pos)
	elseif kind == "Fuse" then
		playSound("Fuse")
		task.delay(0.12, playSound, "Coin")
		screenFlash(Color3.fromRGB(150, 255, 150))
	elseif kind == "Discover" or kind == "Reward" then
		for i = 0, 2 do
			task.delay(i * 0.1, playSound, "Coin", nil, 0)
		end
		screenFlash(Color3.fromRGB(255, 230, 120))
	elseif kind == "Mutation" then
		for i = 0, 4 do
			task.delay(i * 0.08, playSound, "Coin", nil, 0.3)
		end
		screenFlash(Color3.fromRGB(255, 215, 60))
	elseif kind == "Alarm" then
		for i = 0, 3 do
			task.delay(i * 0.18, playSound, "Alarm", nil, 0)
		end
		screenFlash(Color3.fromRGB(255, 60, 60))
	elseif kind == "Coin" or kind == "Error" then
		playSound(kind)
	end
end)

------------------------------------------------------------------------
-- Großer Fusions-Moment: Karte mit Lichtstrahlen, Schleim mit Gesicht, Name
------------------------------------------------------------------------
local RevealRemote = remotes:WaitForChild("Reveal") :: RemoteEvent
local revealToken = 0
local function slimeIcon(parent: Instance, color: Color3, size: number)
	local body = Instance.new("Frame")
	body.AnchorPoint = Vector2.new(0.5, 0.5)
	body.Position = UDim2.fromScale(0.5, 0.5)
	body.Size = UDim2.fromOffset(size, size * 0.85)
	body.BackgroundColor3 = color
	corner(body, size)
	stroke(body, Color3.fromRGB(30, 20, 40), 4)
	body.Parent = parent
	local function dot(c: Color3, x: number, y: number, w: number, h: number)
		local d = Instance.new("Frame")
		d.AnchorPoint = Vector2.new(0.5, 0.5)
		d.Position = UDim2.fromScale(x, y)
		d.Size = UDim2.fromScale(w, h)
		d.BackgroundColor3 = c
		corner(d, size)
		d.Parent = body
		return d
	end
	for _, x in { 0.33, 0.67 } do
		dot(Color3.new(1, 1, 1), x, 0.42, 0.2, 0.26)
		dot(Color3.fromRGB(30, 20, 40), x, 0.45, 0.12, 0.15)
		dot(Color3.fromRGB(255, 110, 160), x + (x < 0.5 and -0.12 or 0.12), 0.64, 0.12, 0.08).BackgroundTransparency = 0.4
	end
	dot(Color3.fromRGB(110, 25, 55), 0.5, 0.68, 0.14, 0.13)
	-- Glanzpunkt
	dot(Color3.new(1, 1, 1), 0.28, 0.2, 0.14, 0.1).BackgroundTransparency = 0.35
	return body
end

RevealRemote.OnClientEvent:Connect(function(tier: number, isNew: boolean, count: number)
	local info = Config.Tiers[tier]
	if not info then
		return
	end
	revealToken += 1
	local token = revealToken
	local old = gui:FindFirstChild("Reveal")
	if old then
		old:Destroy()
	end
	local root = Instance.new("Frame")
	root.Name = "Reveal"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.45)
	root.Size = UDim2.fromOffset(0, 0)
	root.BackgroundTransparency = 1
	root.ZIndex = 40
	root.Parent = gui
	-- Lichtstrahlen
	local rays = Instance.new("Frame")
	rays.AnchorPoint = Vector2.new(0.5, 0.5)
	rays.Position = UDim2.fromScale(0.5, 0.42)
	rays.Size = UDim2.fromScale(1.6, 1.6)
	rays.BackgroundTransparency = 1
	rays.Parent = root
	for i = 0, 7 do
		local r = Instance.new("Frame")
		r.AnchorPoint = Vector2.new(0.5, 0.5)
		r.Position = UDim2.fromScale(0.5, 0.5)
		r.Size = UDim2.new(0.09, 0, 1, 0)
		r.Rotation = i * 22.5
		r.BorderSizePixel = 0
		r.BackgroundColor3 = isNew and Color3.fromRGB(255, 230, 120) or info.color
		r.BackgroundTransparency = 0.55
		r.Parent = rays
	end
	slimeIcon(root, info.color, 150).Position = UDim2.fromScale(0.5, 0.42)
	local header = text(root, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, -0.12),
		Size = UDim2.new(1.4, 0, 0.18, 0),
		Text = isNew and "⭐ NEW SLIME! ⭐" or ("🧬 FUSED x" .. count .. "!"),
		TextColor3 = isNew and Color3.fromRGB(255, 220, 60) or Color3.fromRGB(150, 255, 150),
	})
	header.ZIndex = 41
	local name = text(root, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.78),
		Size = UDim2.new(1.2, 0, 0.18, 0),
		Text = info.name .. "  •  +" .. Util.format(info.income) .. "/s",
		TextColor3 = info.color,
	})
	name.ZIndex = 41
	TweenService:Create(root, TweenInfo.new(0.45, Enum.EasingStyle.Back), { Size = UDim2.fromOffset(260, 260) }):Play()
	playSound("Fuse")
	if isNew then
		screenFlash(Color3.fromRGB(255, 230, 120))
		for i = 0, 4 do
			task.delay(0.15 + i * 0.09, playSound, "Coin", nil, 0.2)
		end
	else
		screenFlash(Color3.fromRGB(150, 255, 150))
	end
	task.spawn(function()
		local t0 = os.clock()
		while revealToken == token and root.Parent and os.clock() - t0 < 2.2 do
			rays.Rotation = (os.clock() - t0) * 40
			RunService.RenderStepped:Wait()
		end
		if revealToken == token and root.Parent then
			TweenService:Create(root, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Size = UDim2.fromOffset(0, 0) }):Play()
			task.wait(0.3)
			root:Destroy()
		end
	end)
end)

------------------------------------------------------------------------
-- Server-Events: Countdown, goldener Himmel, Schleime fallen vom Himmel
------------------------------------------------------------------------
local Lighting = game:GetService("Lighting")
local goldTint = Instance.new("ColorCorrectionEffect")
goldTint.Name = "GoldenHourTint"
goldTint.Enabled = false
goldTint.TintColor = Color3.fromRGB(255, 225, 160)
goldTint.Saturation = 0.15
goldTint.Parent = Lighting
local function mmss(sec: number): string
	sec = math.max(0, math.floor(sec))
	return string.format("%d:%02d", sec // 60, sec % 60)
end
local lastRainDrop = 0
RunService.Heartbeat:Connect(function()
	local now = workspace:GetServerTimeNow()
	local key = workspace:GetAttribute("EventKey")
	if key then
		local ev
		for _, e in Config.Events.list do
			if e.key == key then
				ev = e
			end
		end
		local left = (workspace:GetAttribute("EventEnds") or now) - now
		eventLabel.Text = (ev and ev.name or "EVENT") .. "!  " .. mmss(left) .. "  " .. (ev and ev.desc or "")
		eventLabel.TextColor3 = Color3.fromRGB(255, 220, 60):Lerp(Color3.new(1, 1, 1), (math.sin(os.clock() * 6) + 1) / 4)
		goldTint.Enabled = key == "Golden"
		-- fallende Schleime als Effekt
		if key == "Rain" and os.clock() - lastRainDrop > 0.12 then
			lastRainDrop = os.clock()
			local a, r = math.random() * math.pi * 2, math.sqrt(math.random()) * Config.FieldRadius
			local target = Vector3.new(math.cos(a) * r, 2, math.sin(a) * r)
			local cam = workspace.CurrentCamera
			if cam and (cam.CFrame.Position - target).Magnitude < 220 then
				local tier = Config.Tiers[math.random(1, 3)]
				local drop = Instance.new("Part")
				drop.Shape = Enum.PartType.Ball
				drop.Size = Vector3.one * 2.2
				drop.Color = tier.color
				drop.Material = Enum.Material.Glass
				drop.Anchored = true
				drop.CanCollide = false
				drop.CanQuery = false
				drop.CanTouch = false
				drop.Position = target + Vector3.new(0, 70, 0)
				drop.Parent = workspace
				local tw = TweenService:Create(drop, TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Position = target })
				tw.Completed:Connect(function()
					burst(target, tier.color, 6)
					drop:Destroy()
				end)
				tw:Play()
			end
		end
	else
		goldTint.Enabled = false
		local at = workspace:GetAttribute("NextEventAt")
		local name = workspace:GetAttribute("NextEventName")
		if at and name then
			eventLabel.Text = name .. " in " .. mmss(at - now)
			eventLabel.TextColor3 = Color3.fromRGB(230, 230, 255)
		else
			eventLabel.Text = ""
		end
	end
end)

KnockRemote.OnClientEvent:Connect(function()
	playSound("Hit")
	screenFlash(Color3.fromRGB(255, 120, 120))
end)

------------------------------------------------------------------------
-- Tutorial: Hinweis oben + Leitstrahl zum nächsten Schleim
------------------------------------------------------------------------
local tutorialBox = Instance.new("Frame")
tutorialBox.AnchorPoint = Vector2.new(0.5, 0)
tutorialBox.Position = UDim2.new(0.5, 0, 0, 154)
tutorialBox.Size = UDim2.fromOffset(440, 54)
tutorialBox.BackgroundColor3 = Color3.fromRGB(255, 200, 40)
tutorialBox.Visible = false
corner(tutorialBox, 14)
stroke(tutorialBox)
tutorialBox.Parent = gui
local tutorialText = text(tutorialBox, {
	Size = UDim2.new(1, -16, 1, -8),
	Position = UDim2.fromOffset(8, 4),
	TextColor3 = Color3.fromRGB(40, 25, 60),
	TextStrokeTransparency = 1,
	Text = "",
})

local beamTarget = Instance.new("Part")
beamTarget.Anchored = true
beamTarget.CanCollide = false
beamTarget.CanQuery = false
beamTarget.CanTouch = false
beamTarget.Transparency = 1
beamTarget.Size = Vector3.one
beamTarget.Parent = workspace
local targetAttachment = Instance.new("Attachment")
targetAttachment.Parent = beamTarget
local beam = Instance.new("Beam")
beam.Attachment1 = targetAttachment
beam.Color = ColorSequence.new(Color3.fromRGB(255, 220, 60))
beam.Width0 = 0.6
beam.Width1 = 0.6
beam.FaceCamera = true
beam.LightEmission = 1
beam.Transparency = NumberSequence.new(0.2)
beam.Enabled = false
beam.Parent = beamTarget

local function nearestWild(from: Vector3): Vector3?
	local wild = workspace:FindFirstChild("SchleimWelt") and workspace.SchleimWelt:FindFirstChild("WildSlimes")
	if not wild then
		return nil
	end
	local best, bestDist = nil, math.huge
	for _, slime in wild:GetChildren() do
		if slime:IsA("BasePart") then
			local d = (slime.Position - from).Magnitude
			if d < bestDist then
				best, bestDist = slime.Position, d
			end
		end
	end
	return best
end

local pulseTime = 0
RunService.Heartbeat:Connect(function(dt)
	if not state or state.tutorialStep >= 4 then
		tutorialBox.Visible = false
		beam.Enabled = false
		return
	end
	tutorialBox.Visible = not state.carrying
	local step = state.tutorialStep
	if step == 1 then
		tutorialText.Text = "👉 Walk into slimes in the purple field to catch them! (" .. state.tutorialCount .. "/" .. Config.Tutorial.catchGoal .. ")"
	elseif step == 2 then
		tutorialText.Text = "👉 You have matching slimes! Press 🧬 FUSE!"
	else
		tutorialText.Text = "👉 Open ⚡ Upgrades and buy something!"
	end
	-- Leitstrahl nur in Schritt 1
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local target = step == 1 and hrp and nearestWild(hrp.Position)
	if hrp and target then
		local a0 = hrp:FindFirstChild("TutorialAttachment") :: Attachment?
		if not a0 then
			a0 = Instance.new("Attachment")
			a0.Name = "TutorialAttachment"
			a0.Parent = hrp
		end
		beam.Attachment0 = a0
		beamTarget.Position = target
		beam.Enabled = true
	else
		beam.Enabled = false
	end
	-- Pulsierender Rand am Hinweis
	pulseTime += dt
	tutorialBox.BackgroundColor3 = Color3.fromRGB(255, 200 + math.floor(math.sin(pulseTime * 5) * 30), 40)
end)

------------------------------------------------------------------------
-- 📨 Freunde einladen (offizielle Roblox-Einladung)
------------------------------------------------------------------------
local SocialService = game:GetService("SocialService")
local AvatarEditorService = game:GetService("AvatarEditorService")

local inviteBtn = button(gui, "📨 Invite\n+Bonus", Color3.fromRGB(80, 190, 255), function()
	local ok, canInvite = pcall(SocialService.CanSendGameInviteAsync, SocialService, player)
	if ok and canInvite then
		pcall(SocialService.PromptGameInvite, SocialService, player)
	else
		playSound("Error")
	end
end)
inviteBtn.AnchorPoint = Vector2.new(0, 0)
inviteBtn.Position = UDim2.new(0.5, 170, 0, 8)
inviteBtn.Size = UDim2.fromOffset(120, 56)

------------------------------------------------------------------------
-- ⭐ Favorisieren: einmal nach einigen Minuten Spielzeit fragen
------------------------------------------------------------------------
local favFrame = Instance.new("Frame")
favFrame.AnchorPoint = Vector2.new(0.5, 0.5)
favFrame.Position = UDim2.fromScale(0.5, 0.45)
favFrame.Size = UDim2.fromOffset(340, 170)
favFrame.BackgroundColor3 = Color3.fromRGB(45, 30, 80)
favFrame.Visible = false
corner(favFrame, 18)
stroke(favFrame, nil, 4)
favFrame.Parent = gui
text(favFrame, {
	Size = UDim2.new(1, -20, 0, 70),
	Position = UDim2.fromOffset(10, 10),
	TextWrapped = true,
	Text = "Enjoying Slime Fusion? ⭐\nFavorite it for free coins!",
})
local favYes = button(favFrame, "⭐ Favorite", Color3.fromRGB(255, 200, 40), function()
	favFrame.Visible = false
	pcall(AvatarEditorService.PromptSetFavorite, AvatarEditorService, game.PlaceId, Enum.AvatarItemType.Asset, true)
end)
favYes.Position = UDim2.fromOffset(16, 98)
favYes.Size = UDim2.new(0.6, -20, 0, 56)
local favNo = button(favFrame, "Later", Color3.fromRGB(110, 100, 130), function()
	favFrame.Visible = false
end)
favNo.Position = UDim2.new(0.6, 4, 0, 98)
favNo.Size = UDim2.new(0.4, -20, 0, 56)

AvatarEditorService.PromptSetFavoriteCompleted:Connect(function(result)
	if result == Enum.AvatarPromptResult.Success then
		ActionRemote:FireServer("Favorited")
	end
end)

task.delay(Config.Social.favoritePromptAfter, function()
	if state and not state.favoriteRewarded and game.PlaceId ~= 0 then
		favFrame.Visible = true
		playSound("Coin")
	end
end)

------------------------------------------------------------------------
-- 🛠 Test-Menü (nur in Studio oder für den Besitzer sichtbar)
------------------------------------------------------------------------
local function buildAdminMenu()
	local adminPanel = panel("🛠 Test Menu")
	local fpsLabel = text(adminPanel.Body, { Size = UDim2.new(1, -8, 0, 30), Text = "FPS: -", TextColor3 = Color3.fromRGB(150, 255, 150) })
	fpsLabel.LayoutOrder = 0
	local commands = {
		{ "coins", "💰 + lots of coins" },
		{ "slime", "🟢 + next slime tier" },
		{ "mutation", "✨ + Gold & Shadow slime" },
		{ "gift", "🎁 Gift ready now" },
		{ "daily", "📅 Daily reward ready" },
		{ "shield", "🛡️ Remove my shield (test stealing)" },
		{ "tutorial", "🎓 Restart tutorial" },
		{ "offline", "💤 Test offline earnings (then rejoin)" },
		{ "event", "🌧️ Start next event now" },
		{ "reset", "🗑️ RESET my progress" },
	}
	for i, c in commands do
		local b = button(adminPanel.Body, c[2], i == #commands and Color3.fromRGB(200, 60, 60) or Color3.fromRGB(90, 90, 140), function()
			ActionRemote:FireServer("Admin", c[1])
		end)
		b.LayoutOrder = i
		b.Size = UDim2.new(1, -8, 0, 44)
	end
	local open = button(gui, "🛠", Color3.fromRGB(60, 60, 80), function()
		toggle(adminPanel)
	end)
	open.AnchorPoint = Vector2.new(1, 0)
	open.Position = UDim2.new(0.5, -170, 0, 8)
	open.Size = UDim2.fromOffset(52, 52)

	-- FPS-Anzeige, um Ruckler zu finden
	local frames, since = 0, os.clock()
	RunService.RenderStepped:Connect(function()
		frames += 1
		local now = os.clock()
		if now - since >= 1 then
			fpsLabel.Text = string.format("FPS: %d   Slimes animated: %d", frames / (now - since), #activeParts)
			frames, since = 0, now
		end
	end)
end

if player:GetAttribute("IsAdmin") then
	buildAdminMenu()
else
	local conn
	conn = player:GetAttributeChangedSignal("IsAdmin"):Connect(function()
		if player:GetAttribute("IsAdmin") then
			conn:Disconnect()
			buildAdminMenu()
		end
	end)
end
