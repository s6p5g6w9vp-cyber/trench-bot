-- Paranormal Janitors – Bildschirm-Anzeige (Client): Timer, Sauberkeit, Angst, Geld,
-- Meldungen, Spind-Menü, Upgrade-Shop und Auswertung am Rundenende. Läuft auf PC, Handy und Konsole.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local SocialService = game:GetService("SocialService")

local Config = require(ReplicatedStorage.Shared.Config)

local player = Players.LocalPlayer
local remotes = ReplicatedStorage:WaitForChild("Remotes")
local ActionRemote = remotes:WaitForChild("Action") :: RemoteEvent
local NotifyRemote = remotes:WaitForChild("Notify") :: RemoteEvent
local ResultsRemote = remotes:WaitForChild("Results") :: RemoteEvent

local TITLE = Enum.Font.Creepster
local BODY = Enum.Font.FredokaOne
local INK = Color3.fromRGB(10, 8, 20)
local SLIME = Color3.fromRGB(110, 255, 120)
local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

------------------------------------------------------------------------
-- UI-Bausteine
------------------------------------------------------------------------
local function corner(parent: Instance, r: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r or 12)
	c.Parent = parent
end
local function stroke(parent: Instance, color: Color3?, t: number?)
	local s = Instance.new("UIStroke")
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Color = color or INK
	s.Thickness = t or 3
	s.Parent = parent
end
local function shade(parent: Instance, top: Color3?, bottom: Color3?)
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Color = ColorSequence.new(top or Color3.new(1, 1, 1), bottom or Color3.fromRGB(150, 150, 160))
	g.Parent = parent
end
local function gloss(parent: GuiObject)
	local f = Instance.new("Frame")
	f.Name = "Gloss"
	f.AnchorPoint = Vector2.new(0.5, 0)
	f.Position = UDim2.new(0.5, 0, 0, 3)
	f.Size = UDim2.new(1, -10, 0.42, 0)
	f.BackgroundColor3 = Color3.new(1, 1, 1)
	f.BorderSizePixel = 0
	corner(f, 9)
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Transparency = NumberSequence.new(0.65, 1)
	g.Parent = f
	f.Parent = parent
end
local function text(parent: Instance, props: any): TextLabel
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Font = BODY
	t.TextScaled = true
	t.TextColor3 = Color3.new(1, 1, 1)
	local s = Instance.new("UIStroke")
	s.Color = INK
	s.Thickness = 2
	s.Parent = t
	for k, v in props do
		(t :: any)[k] = v
	end
	t.Parent = parent
	return t
end
local function button(parent: Instance, label: string, color: Color3, onClick: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Font = BODY
	b.TextScaled = true
	b.Text = label
	b.TextColor3 = Color3.new(1, 1, 1)
	b.BackgroundColor3 = color
	b.AutoButtonColor = true
	corner(b, 12)
	stroke(b, INK, 3)
	shade(b)
	gloss(b)
	local ts = Instance.new("UIStroke")
	ts.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	ts.Color = INK
	ts.Thickness = 2
	ts.Parent = b
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.PaddingTop = UDim.new(0, 5)
	pad.PaddingBottom = UDim.new(0, 5)
	pad.Parent = b
	local scale = Instance.new("UIScale")
	scale.Parent = b
	b.MouseEnter:Connect(function()
		local base = scale:GetAttribute("Base") or 1
		TweenService:Create(scale, TweenInfo.new(0.1), { Scale = base * 1.05 }):Play()
	end)
	b.MouseLeave:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.1), { Scale = scale:GetAttribute("Base") or 1 }):Play()
	end)
	b.Activated:Connect(function()
		local base = scale:GetAttribute("Base") or 1
		scale.Scale = base * 0.92
		TweenService:Create(scale, TweenInfo.new(0.15, Enum.EasingStyle.Back), { Scale = base }):Play()
		onClick()
	end)
	b.Parent = parent
	return b
end
local function panelFrame(parent: Instance, size: UDim2, pos: UDim2, anchor: Vector2?): Frame
	local f = Instance.new("Frame")
	f.Size = size
	f.Position = pos
	f.AnchorPoint = anchor or Vector2.zero
	f.BackgroundColor3 = Color3.new(1, 1, 1)
	corner(f, 14)
	stroke(f, INK, 3)
	shade(f, Color3.fromRGB(40, 45, 70), Color3.fromRGB(16, 16, 30))
	f.Parent = parent
	return f
end
local function bar(parent: Instance, size: UDim2, pos: UDim2, color: Color3): (Frame, Frame)
	local back = Instance.new("Frame")
	back.Size = size
	back.Position = pos
	back.BackgroundColor3 = Color3.fromRGB(20, 20, 30)
	corner(back, 8)
	stroke(back, INK, 2)
	back.Parent = parent
	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = color
	corner(fill, 8)
	shade(fill)
	fill.Parent = back
	return back, fill
end
local function mmss(sec: number): string
	sec = math.max(0, math.floor(sec))
	return string.format("%d:%02d", sec // 60, sec % 60)
end

local UI_K = 1 -- Verkleinerung für kleine Bildschirme, siehe applyScale() unten

local gui = Instance.new("ScreenGui")
gui.Name = "JanitorHUD"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = player:WaitForChild("PlayerGui")

------------------------------------------------------------------------
-- Oben Mitte: Runde, Timer, Sauberkeit
------------------------------------------------------------------------
local top = panelFrame(gui, UDim2.fromOffset(360, 118), UDim2.new(0.5, 0, 0, 6), Vector2.new(0.5, 0))
local stateLabel = text(top, { Size = UDim2.new(1, -16, 0, 22), Position = UDim2.fromOffset(8, 4), Text = "LOBBY", TextColor3 = Color3.fromRGB(200, 200, 230) })
local timerLabel = text(top, { Size = UDim2.new(1, -16, 0, 34), Position = UDim2.fromOffset(8, 24), Text = "0:00", Font = TITLE, TextColor3 = SLIME })
local _, cleanFill = bar(top, UDim2.new(1, -20, 0, 22), UDim2.fromOffset(10, 62), SLIME)
local cleanLabel = text(cleanFill.Parent :: Frame, { Size = UDim2.fromScale(1, 1), Text = "Clean 0%", ZIndex = 3 })

-- Offene Aufgaben je Art
local trackerLabel = text(top, { Size = UDim2.new(1, -16, 0, 22), Position = UDim2.fromOffset(8, 90), Text = "", TextColor3 = Color3.fromRGB(220, 220, 240) })
local powerLabel = text(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 130), Size = UDim2.fromOffset(460, 26), Text = "", TextColor3 = Color3.fromRGB(255, 220, 90) })

------------------------------------------------------------------------
-- Links oben: Angst-Anzeige
------------------------------------------------------------------------
local fearPanel = panelFrame(gui, UDim2.fromOffset(230, 58), UDim2.fromOffset(10, 8))
text(fearPanel, { Size = UDim2.new(1, -16, 0, 20), Position = UDim2.fromOffset(8, 3), Text = "😨 FEAR", TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.fromRGB(220, 190, 255) })
local _, fearFill = bar(fearPanel, UDim2.new(1, -16, 0, 22), UDim2.fromOffset(8, 28), Color3.fromRGB(170, 90, 255))

------------------------------------------------------------------------
-- Rechts oben: Geld
------------------------------------------------------------------------
local cashPanel = panelFrame(gui, UDim2.fromOffset(150, 46), UDim2.new(1, -10, 0, 8), Vector2.new(1, 0))
local cashLabel = text(cashPanel, { Size = UDim2.new(1, -12, 1, -8), Position = UDim2.fromOffset(6, 4), Text = "$0", TextColor3 = Color3.fromRGB(130, 255, 150) })

-- Freunde einladen (mehr Spieler = mehr Spaß und +Geld-Bonus)
local inviteBtn = button(gui, "👥 Invite +10%", Color3.fromRGB(80, 120, 230), function()
	local ok, can = pcall(SocialService.CanSendGameInviteAsync, SocialService, player)
	if ok and can then
		pcall(SocialService.PromptGameInvite, SocialService, player)
	end
end)
inviteBtn.Size = UDim2.fromOffset(150, 38)
inviteBtn.AnchorPoint = Vector2.new(1, 0)
inviteBtn.Position = UDim2.new(1, -10, 0, 60)

------------------------------------------------------------------------
-- Meldungen
------------------------------------------------------------------------
local toasts = Instance.new("Frame")
toasts.AnchorPoint = Vector2.new(0.5, 0)
toasts.Position = UDim2.new(0.5, 0, 0, 160)
toasts.Size = UDim2.fromOffset(520, 220)
toasts.BackgroundTransparency = 1
toasts.Parent = gui
local tl = Instance.new("UIListLayout")
tl.Padding = UDim.new(0, 4)
tl.HorizontalAlignment = Enum.HorizontalAlignment.Center
tl.Parent = toasts

local function notify(msg: string, color: Color3?)
	local t = text(toasts, { Size = UDim2.new(1, 0, 0, 30), Text = msg, TextColor3 = color or Color3.new(1, 1, 1), TextTransparency = 1 })
	TweenService:Create(t, TweenInfo.new(0.2), { TextTransparency = 0 }):Play()
	task.delay(4, function()
		TweenService:Create(t, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
		task.wait(0.45)
		t:Destroy()
	end)
	while #toasts:GetChildren() > 6 do
		for _, c in toasts:GetChildren() do
			if c:IsA("TextLabel") then
				c:Destroy()
				break
			end
		end
	end
end
NotifyRemote.OnClientEvent:Connect(notify)

------------------------------------------------------------------------
-- Tragen: Hinweis + Ablegen-Knopf
------------------------------------------------------------------------
local carryFrame = panelFrame(gui, UDim2.fromOffset(380, 50), UDim2.new(0.5, 0, 1, -190), Vector2.new(0.5, 0))
carryFrame.Visible = false
local carryLabel = text(carryFrame, { Size = UDim2.new(1, -120, 1, -10), Position = UDim2.fromOffset(8, 5), Text = "", TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.fromRGB(210, 170, 255) })
local dropBtn = button(carryFrame, isTouch and "Drop" or "Drop [G]", Color3.fromRGB(200, 80, 90), function()
	ActionRemote:FireServer("Drop")
end)
dropBtn.Size = UDim2.fromOffset(100, 38)
dropBtn.Position = UDim2.new(1, -106, 0, 6)

-- Werkzeug-Hinweis unten
local toolHint = text(gui, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -94), Size = UDim2.fromOffset(520, 26), Text = "", TextColor3 = Color3.fromRGB(220, 220, 240) })
local HINTS = {
	Mop = isTouch and "🧽 Tap green slime to wipe it" or "🧽 Click green slime to wipe it",
	Vacuum = isTouch and "🌀 Tap to start/stop sucking, aim with the camera" or "🌀 Hold the mouse button to suck up orbs, cobwebs and dust",
	Flashlight = isTouch and "🔦 Tap to switch on/off" or "🔦 Click to switch on/off – shine it at the ghost or a paralyzed friend",
	Gloves = "🧤 Use the prompts on cursed items and fallen furniture",
}

------------------------------------------------------------------------
-- Fenster: Spind, Shop, Auswertung
------------------------------------------------------------------------
local windows = {}
local function window(title: string, w: number, h: number): (Frame, Frame)
	local f = panelFrame(gui, UDim2.fromOffset(w, h), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
	f.Visible = false
	f.ZIndex = 10
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(w, h)
	limit.Parent = f
	local head = Instance.new("Frame")
	head.Size = UDim2.new(1, 0, 0, 52)
	head.BackgroundColor3 = Color3.new(1, 1, 1)
	head.BorderSizePixel = 0
	corner(head, 14)
	shade(head, Color3.fromRGB(80, 200, 110), Color3.fromRGB(30, 110, 60))
	head.Parent = f
	text(head, { Size = UDim2.new(1, -70, 1, -10), Position = UDim2.fromOffset(14, 5), Text = title, Font = TITLE, TextXAlignment = Enum.TextXAlignment.Left })
	local close = button(head, "X", Color3.fromRGB(220, 60, 70), function()
		f.Visible = false
	end)
	close.Size = UDim2.fromOffset(40, 40)
	close.Position = UDim2.new(1, -46, 0, 6)
	local body = Instance.new("ScrollingFrame")
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(12, 62)
	body.Size = UDim2.new(1, -24, 1, -72)
	body.ScrollBarThickness = 6
	body.AutomaticCanvasSize = Enum.AutomaticSize.Y
	body.CanvasSize = UDim2.new()
	body.BorderSizePixel = 0
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 8)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = body
	body.Parent = f
	table.insert(windows, f)
	return f, body
end
local function open(f: Frame)
	for _, w in windows do
		w.Visible = false
	end
	f.Visible = true
	local s = f:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	s.Parent = f
	s.Scale = 0.8 * UI_K
	TweenService:Create(s, TweenInfo.new(0.2, Enum.EasingStyle.Back), { Scale = UI_K }):Play()
end

-- Spind
local lockerWin, lockerBody = window("Equipment Locker", 420, 400)
for i, key in Config.ToolOrder do
	local info = Config.Tools[key]
	local b = button(lockerBody, info.icon .. "  " .. info.label, Color3.fromRGB(60, 120, 200), function()
		ActionRemote:FireServer("TakeTool", key)
	end)
	b.LayoutOrder = i * 2
	b.Size = UDim2.new(1, -8, 0, 46)
	local d = text(lockerBody, { Size = UDim2.new(1, -8, 0, 30), Text = info.desc, TextColor3 = Color3.fromRGB(190, 190, 215), Font = Enum.Font.Gotham })
	d.LayoutOrder = i * 2 + 1
end
local allBtn = button(lockerBody, "🧰 Take everything", Color3.fromRGB(70, 190, 100), function()
	for _, key in Config.ToolOrder do
		ActionRemote:FireServer("TakeTool", key)
		task.wait(0.25)
	end
end)
allBtn.LayoutOrder = 0
allBtn.Size = UDim2.new(1, -8, 0, 46)

-- Shop
local shopWin, shopBody = window("Van Terminal – Upgrades", 440, 420)
local shopButtons = {}
for i, key in Config.UpgradeOrder do
	local up = Config.Upgrades[key]
	local b = button(shopBody, "", Color3.fromRGB(70, 160, 100), function()
		ActionRemote:FireServer("Buy", key)
	end)
	b.LayoutOrder = i
	b.Size = UDim2.new(1, -8, 0, 64)
	shopButtons[key] = { button = b, up = up }
end
-- Robux-Bereich
text(shopBody, { Size = UDim2.new(1, -8, 0, 30), Text = "⭐ Support the crew", TextColor3 = Color3.fromRGB(255, 220, 120), LayoutOrder = 100 })
local passBtn = button(shopBody, "💰 2x Cash forever (Game Pass)", Color3.fromRGB(200, 150, 40), function()
	ActionRemote:FireServer("BuyPass")
end)
passBtn.LayoutOrder = 101
passBtn.Size = UDim2.new(1, -8, 0, 46)
for i, p in Config.Products do
	local b = button(shopBody, p.label, Color3.fromRGB(60, 150, 90), function()
		ActionRemote:FireServer("BuyProduct", p.key)
	end)
	b.LayoutOrder = 101 + i
	b.Size = UDim2.new(1, -8, 0, 46)
end
local function refreshShop()
	local cash = player:GetAttribute("Cash") or 0
	for key, e in shopButtons do
		local level = player:GetAttribute("Up_" .. key) or 0
		local now = e.up.values[level + 1]
		local price = e.up.prices[level + 1]
		if price then
			local nextV = e.up.values[level + 2]
			e.button.Text = string.format("%s  (%s → %s%s)\n$%d", e.up.name, tostring(now), tostring(nextV), e.up.unit, price)
			e.button.BackgroundColor3 = cash >= price and Color3.fromRGB(70, 180, 100) or Color3.fromRGB(90, 90, 110)
		else
			e.button.Text = e.up.name .. "  (" .. tostring(now) .. e.up.unit .. ")\nMAX"
			e.button.BackgroundColor3 = Color3.fromRGB(120, 100, 40)
		end
	end
end

-- Spind/Terminal öffnen sich über die ProximityPrompts im Van
ProximityPromptService.PromptTriggered:Connect(function(pp: ProximityPrompt)
	local which = pp:GetAttribute("OpenUI")
	if which == "Locker" then
		open(lockerWin)
	elseif which == "Shop" then
		refreshShop()
		open(shopWin)
	end
end)

-- Auswertung
local resultsWin, resultsBody = window("Shift Report", 440, 430)
local resultsText = text(resultsBody, { Size = UDim2.new(1, -8, 0, 300), Text = "", TextScaled = false, TextSize = 20, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, TextXAlignment = Enum.TextXAlignment.Left, RichText = true })
ResultsRemote.OnClientEvent:Connect(function(r)
	local reasons = {
		clean = "✨ House is spotless! Great job!",
		time = "⏱ Time is up!",
		left = "🚐 The crew drove off early.",
		empty = "Shift cancelled.",
	}
	local lines = { "<b>" .. (reasons[r.reason] or "") .. "</b>", "", "Time: " .. mmss(r.timeUsed), "Cleanliness: <b>" .. r.clean .. "%</b> (" .. r.done .. "/" .. r.total .. " tasks)" }
	for _, kind in { "Stain", "Orb", "Cursed", "Furniture" } do
		local k = r.byKind[kind]
		if k then
			table.insert(lines, "  • " .. Config.TaskNames[kind] .. ": " .. k.done .. "/" .. k.total)
		end
	end
	table.insert(lines, "")
	table.insert(lines, "Your tasks: " .. r.personalTasks)
	table.insert(lines, "Team pay: $" .. r.team .. "   Your bonus: $" .. r.personal)
	if (r.friendBonus or 0) > 0 then
		table.insert(lines, "👥 Friends bonus: +" .. r.friendBonus .. "%")
	end
	if r.double then
		table.insert(lines, "💰 2x Cash pass active")
	end
	table.insert(lines, '<font color="#82ff96"><b>Earned: $' .. r.earned .. "</b></font>   (total $" .. r.cash .. ")")
	resultsText.Text = table.concat(lines, "\n")
	open(resultsWin)
	task.delay(Config.ResultsTime, function()
		resultsWin.Visible = false
	end)
end)

-- Test-Menü (nur für Admins / in Studio sichtbar)
local adminWin, adminBody = window("🛠 Test Menu", 380, 460)
local adminCmds = {
	{ "start", "▶ Start shift now" },
	{ "finish", "✨ Complete all tasks" },
	{ "time", "⏱ 20 seconds left" },
	{ "cash", "💵 +$1000" },
	{ "fear", "😱 Freeze me (test rescue)" },
	{ "power", "⚡ Power outage" },
	{ "ghost", "👻 Ghost to me" },
	{ "tutorial", "📖 Show tutorial again" },
	{ "reset", "🗑 Reset my cash + upgrades" },
}
for i, c in adminCmds do
	local b = button(adminBody, c[2], Color3.fromRGB(90, 90, 160), function()
		ActionRemote:FireServer("Admin", c[1])
	end)
	b.LayoutOrder = i
	b.Size = UDim2.new(1, -8, 0, 42)
end
local adminBtn = button(gui, "🛠", Color3.fromRGB(90, 90, 160), function()
	if adminWin.Visible then
		adminWin.Visible = false
	else
		open(adminWin)
	end
end)
adminBtn.Size = UDim2.fromOffset(46, 46)
adminBtn.Position = UDim2.fromOffset(10, 74)
local function updateAdmin()
	adminBtn.Visible = player:GetAttribute("IsAdmin") == true
end
updateAdmin()
player:GetAttributeChangedSignal("IsAdmin"):Connect(updateAdmin)

-- Taste G: ablegen
UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.G then
		ActionRemote:FireServer("Drop")
	end
end)

------------------------------------------------------------------------
-- Laufende Aktualisierung
------------------------------------------------------------------------
local shownFear = 0
RunService.RenderStepped:Connect(function(dt)
	local char = player.Character
	local now = workspace:GetServerTimeNow()
	local st = ReplicatedStorage:GetAttribute("RoundState") or "Lobby"
	local ends = ReplicatedStorage:GetAttribute("RoundEnds") or now
	local clean = ReplicatedStorage:GetAttribute("Clean") or 0
	local done = ReplicatedStorage:GetAttribute("TasksDone") or 0
	local total = ReplicatedStorage:GetAttribute("TasksTotal") or 0
	if st == "Lobby" then
		stateLabel.Text = "🚐 LOBBY – gear up at the locker, then press START"
		timerLabel.Text = "Shift in " .. mmss(ends - now)
		timerLabel.TextColor3 = Color3.fromRGB(200, 220, 255)
	elseif st == "Playing" then
		stateLabel.Text = "👻 SHIFT IN PROGRESS"
		local left = ends - now
		timerLabel.Text = "⏱ " .. mmss(left)
		timerLabel.TextColor3 = left < 60 and Color3.fromRGB(255, 90, 90) or SLIME
	else
		stateLabel.Text = "📋 SHIFT REPORT"
		timerLabel.Text = "Next shift soon..."
		timerLabel.TextColor3 = Color3.fromRGB(200, 200, 230)
	end
	cleanFill.Size = cleanFill.Size:Lerp(UDim2.fromScale(clean / 100, 1), math.min(1, dt * 6))
	cleanLabel.Text = st == "Lobby" and "Clean –" or ("Clean " .. clean .. "%  (" .. done .. "/" .. total .. ")")

	local fear = player:GetAttribute("Fear") or 0
	shownFear += (fear - shownFear) * math.min(1, dt * 8)
	fearFill.Size = UDim2.fromScale(shownFear / 100, 1)
	fearFill.BackgroundColor3 = Color3.fromRGB(170, 90, 255):Lerp(Color3.fromRGB(255, 50, 60), shownFear / 100)

	cashLabel.Text = "$" .. tostring(player:GetAttribute("Cash") or 0)

	if st == "Playing" then
		local parts = {}
		for _, k in { { "Stain", "🧽" }, { "Orb", "🌀" }, { "Cursed", "📦" }, { "Furniture", "🪑" } } do
			table.insert(parts, k[2] .. " " .. tostring(ReplicatedStorage:GetAttribute("Left_" .. k[1]) or 0))
		end
		trackerLabel.Text = "Left:  " .. table.concat(parts, "    ")
	else
		trackerLabel.Text = ""
	end

	-- Ziel-Hinweis: was soll ich gerade tun?
	local power = ReplicatedStorage:GetAttribute("Power")
	local hint = ""
	if st == "Playing" and player:GetAttribute("GhostSees") then
		hint = isTouch and "👻 THE GHOST SEES YOU! Tap 🔦 and turn the camera to it!" or "👻 THE GHOST SEES YOU! Press 3 for 🔦 and aim at it!"
	elseif st == "Playing" and power == false then
		hint = "⚡ POWER OUT – fix the fuse box in the hallway!"
	elseif st == "Playing" and clean >= 100 then
		hint = "🚐 Spotless! Everyone back to the van!"
	elseif st == "Lobby" then
		local count = 0
		local bp = player:FindFirstChild("Backpack")
		for _, key in Config.ToolOrder do
			if (bp and bp:FindFirstChild(key)) or (char and char:FindFirstChild(key)) then
				count += 1
			end
		end
		hint = count < #Config.ToolOrder and "🧰 Grab your tools at the blue LOCKER" or "▶ Press the big red START button when your crew is ready"
	end
	powerLabel.Text = hint

	local carrying = player:GetAttribute("Carrying")
	carryFrame.Visible = carrying ~= nil
	if carrying then
		carryLabel.Text = "📦 " .. carrying .. " → green zone at the van"
	end

	local tool = char and char:FindFirstChildOfClass("Tool")
	toolHint.Text = tool and HINTS[tool.Name] or ""
end)

player:GetAttributeChangedSignal("Cash"):Connect(function()
	if shopWin.Visible then
		refreshShop()
	end
end)
for _, key in Config.UpgradeOrder do
	player:GetAttributeChangedSignal("Up_" .. key):Connect(refreshShop)
end

------------------------------------------------------------------------
-- Eigene Werkzeugleiste (4 Plätze, auch am Handy; Roblox zeigt dort nur 3)
------------------------------------------------------------------------
pcall(function()
	game:GetService("StarterGui"):SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
end)
local toolbar = Instance.new("Frame")
toolbar.AnchorPoint = Vector2.new(0.5, 1)
toolbar.Position = UDim2.new(0.5, 0, 1, -8)
toolbar.Size = UDim2.fromOffset(4 * 84 + 3 * 8, 80)
toolbar.BackgroundTransparency = 1
toolbar.Parent = gui
local tl2 = Instance.new("UIListLayout")
tl2.FillDirection = Enum.FillDirection.Horizontal
tl2.Padding = UDim.new(0, 8)
tl2.HorizontalAlignment = Enum.HorizontalAlignment.Center
tl2.Parent = toolbar
local slotButtons = {}
local function findTool(key: string): Tool?
	local char = player.Character
	local bp = player:FindFirstChild("Backpack")
	return (char and char:FindFirstChild(key) :: Tool) or (bp and bp:FindFirstChild(key) :: Tool) or nil
end
local function toggleTool(key: string)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum or player:GetAttribute("Frozen") then
		return
	end
	local tool = findTool(key)
	if not tool then
		notify("🧰 Get the " .. Config.Tools[key].label .. " at the blue LOCKER in the van!", Color3.fromRGB(255, 200, 120))
		return
	end
	if tool.Parent == char then
		hum:UnequipTools()
	else
		hum:EquipTool(tool)
	end
end
for i, key in Config.ToolOrder do
	local info = Config.Tools[key]
	local b = button(toolbar, info.icon .. "\n" .. (isTouch and "" or i .. " ") .. key, Color3.fromRGB(60, 70, 110), function()
		toggleTool(key)
	end)
	b.Size = UDim2.fromOffset(84, 76)
	b.LayoutOrder = i
	slotButtons[key] = b
end
UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	local keys = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four }
	for i, kc in keys do
		if input.KeyCode == kc and Config.ToolOrder[i] then
			toggleTool(Config.ToolOrder[i])
		end
	end
end)
RunService.Heartbeat:Connect(function()
	local char = player.Character
	for key, b in slotButtons do
		local tool = findTool(key)
		if not tool then
			b.BackgroundColor3 = Color3.fromRGB(45, 45, 60)
			b.TextTransparency = 0.5
		elseif char and tool.Parent == char then
			b.BackgroundColor3 = Color3.fromRGB(70, 190, 100)
			b.TextTransparency = 0
		else
			b.BackgroundColor3 = Color3.fromRGB(60, 90, 170)
			b.TextTransparency = 0
		end
	end
end)

-- Kleine Bildschirme (Handy): alles verkleinern, auch die Abstände. Wird bei jeder
-- Größenänderung neu berechnet (beim Start kennt Roblox die echte Größe oft noch nicht).
local isWindow = {}
for _, w in windows do
	isWindow[w] = true
end
local basePos: { [GuiObject]: UDim2 } = {}
local function applyScale()
	local size = gui.AbsoluteSize
	if size.X < 10 or size.Y < 10 then
		return
	end
	UI_K = math.clamp(math.min(size.Y / 720, size.X / 1280), 0.45, 1)
	for _, c in gui:GetChildren() do
		if c:IsA("GuiObject") and not isWindow[c] then
			local sc = c:FindFirstChild("AutoScale") :: UIScale
			if not sc then
				-- Knöpfe haben schon einen UIScale für den Hover-Effekt: den mitbenutzen
				sc = c:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
				sc.Name = "AutoScale"
				sc.Parent = c
			end
			sc.Scale = UI_K
			sc:SetAttribute("Base", UI_K)
			basePos[c] = basePos[c] or c.Position
			local p = basePos[c]
			c.Position = UDim2.new(p.X.Scale, p.X.Offset * UI_K, p.Y.Scale, p.Y.Offset * UI_K)
		elseif isWindow[c] and c.Visible then
			local sc = c:FindFirstChildOfClass("UIScale")
			if sc then
				sc.Scale = UI_K
			end
		end
	end
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyScale)
applyScale()
task.delay(1, applyScale)
