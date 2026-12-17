local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local Remotes = GameSystem:WaitForChild("Remotes")
local Values = GameSystem:WaitForChild("Values")
local Config = GameSystem:WaitForChild("Config")
local ItemCatalog = require(GameSystem:WaitForChild("ItemCatalog"))

local ClientModules = script.Parent:WaitForChild("ClientModules")
local UIFactory = require(ClientModules:WaitForChild("UIFactory"))
local Notifications = require(ClientModules:WaitForChild("Notifications"))

local Theme = UIFactory.Theme
local create = UIFactory.Create

local leaderstats = player:WaitForChild("leaderstats")
local coinsValue = leaderstats:WaitForChild("Coins")
local coinFolder = Workspace:WaitForChild("ArenaCoins")

local INVENTORY_KEYS = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three }
local BID_HOTKEY = Enum.KeyCode.B
local QUICK_BID_EXTRAS = { 0, 10 }
local QUICK_BID_TAGS = { "BIETEN", "+10" }
local CLIENT_BID_COOLDOWN = 0.25
local CLIENT_USE_COOLDOWN = 0.5
local STATE_TITLES = {
	Waiting = "WARTEN",
	Intermission = "PAUSE",
	InRound = "RUNDE",
	RoundEnd = "RUNDENENDE",
}
local AUCTION_SHOWN = UDim2.new(0.5, 0, 1, -16)
local AUCTION_HIDDEN = UDim2.new(0.5, 0, 1, 340)

pcall(function()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
end)

local oldGui = playerGui:FindFirstChild("AuctionArenaUI")
if oldGui then
	oldGui:Destroy()
end

local screenGui = create("ScreenGui", {
	Name = "AuctionArenaUI",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local uiScales = {}
local scaleFactors = {}
local function addScale(guiObject, factor)
	local uiScale = create("UIScale", { Parent = guiObject })
	table.insert(uiScales, uiScale)
	scaleFactors[uiScale] = factor or 1
end

local function updateScale()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local scale = math.clamp(camera.ViewportSize.Y / 900, 0.6, 1)
	for _, uiScale in ipairs(uiScales) do
		uiScale.Scale = scale * scaleFactors[uiScale]
	end
end

local chaosFlash = create("Frame", {
	Name = "ChaosFlash",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Theme.Red,
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ZIndex = 0,
	Parent = screenGui,
})

local topBar = UIFactory.Panel({
	Name = "TopBar",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 8),
	Size = UDim2.fromOffset(460, 74),
	Parent = screenGui,
})
addScale(topBar)

local stateLabel = UIFactory.Label({
	Name = "State",
	Position = UDim2.fromOffset(14, 8),
	Size = UDim2.fromOffset(150, 28),
	Font = Theme.FontBlack,
	TextColor3 = Theme.Gold,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "WARTEN",
	Parent = topBar,
})

local timerLabel = UIFactory.Label({
	Name = "Timer",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 4),
	Size = UDim2.fromOffset(110, 36),
	Font = Theme.FontBlack,
	Text = "0:00",
	Parent = topBar,
})

local aliveLabel = UIFactory.Label({
	Name = "Alive",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 8),
	Size = UDim2.fromOffset(150, 28),
	TextXAlignment = Enum.TextXAlignment.Right,
	TextColor3 = Theme.Cyan,
	Text = "",
	Parent = topBar,
})

local infoLabel = UIFactory.Label({
	Name = "Info",
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -6),
	Size = UDim2.new(1, -28, 0, 22),
	Font = Theme.FontRegular,
	TextColor3 = Theme.SubText,
	Parent = topBar,
})

local notificationContainer = Notifications.Init(screenGui)
addScale(notificationContainer)

local coinPanel = UIFactory.Panel({
	Name = "CoinPanel",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 16, 1, -16),
	Size = UDim2.fromOffset(210, 64),
	Parent = screenGui,
})
addScale(coinPanel)

local coinLabel = UIFactory.Label({
	Name = "Coins",
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 1, -16),
	Font = Theme.FontBlack,
	TextColor3 = Theme.Gold,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "💰 0",
	Parent = coinPanel,
})

local statusRow = create("Frame", {
	Name = "StatusRow",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 16, 1, -90),
	Size = UDim2.fromOffset(330, 30),
	BackgroundTransparency = 1,
	Parent = screenGui,
})
addScale(statusRow)
create("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, 6),
	Parent = statusRow,
})

local function createChip(name, color, order)
	local chip = UIFactory.Panel({
		Name = name,
		Size = UDim2.fromOffset(106, 30),
		LayoutOrder = order,
		Visible = false,
		Parent = statusRow,
	})
	local chipLabel = UIFactory.Label({
		Name = "Label",
		Position = UDim2.fromOffset(6, 4),
		Size = UDim2.new(1, -12, 1, -8),
		TextColor3 = color,
		Parent = chip,
	})
	return chip, chipLabel
end

local shieldChip, shieldChipLabel = createChip("ShieldChip", Theme.Cyan, 1)
shieldChipLabel.Text = "🛡️ Schild"
local goldChip, goldChipLabel = createChip("GoldChip", Theme.Gold, 2)
local immuneChip, immuneChipLabel = createChip("ImmuneChip", Theme.Green, 3)

local inventoryPanel = create("Frame", {
	Name = "Inventory",
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -16, 1, -16),
	Size = UDim2.fromOffset(244, 104),
	BackgroundTransparency = 1,
	Parent = screenGui,
})
addScale(inventoryPanel)

local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local inventoryTitle = UIFactory.Label({
	Name = "Title",
	Size = UDim2.new(1, 0, 0, 20),
	TextColor3 = Theme.SubText,
	Text = "INVENTAR  •  Tasten 1 / 2 / 3",
	Parent = inventoryPanel,
})

if isTouchOnly then
	coinPanel.AnchorPoint = Vector2.new(0, 0)
	coinPanel.Position = UDim2.new(0, 16, 0, 8)
	statusRow.AnchorPoint = Vector2.new(0, 0)
	statusRow.Position = UDim2.new(0, 16, 0, 80)
	inventoryPanel.AnchorPoint = Vector2.new(1, 0.5)
	inventoryPanel.Position = UDim2.new(1, -16, 0.42, 0)
	inventoryTitle.Text = "INVENTAR  •  antippen"
end

local slotRow = create("Frame", {
	Name = "Slots",
	Position = UDim2.fromOffset(0, 26),
	Size = UDim2.new(1, 0, 0, 76),
	BackgroundTransparency = 1,
	Parent = inventoryPanel,
})
create("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, 8),
	Parent = slotRow,
})

local inventorySlots = {}
for index = 1, ItemCatalog.MaxInventory do
	local slotButton, slotStroke = UIFactory.Button({
		Name = "Slot" .. index,
		Size = UDim2.fromOffset(76, 76),
		LayoutOrder = index,
		BackgroundColor3 = Theme.Panel,
		Text = "",
		Parent = slotRow,
	})
	slotStroke.Thickness = 2
	slotStroke.Transparency = 0

	UIFactory.Label({
		Name = "Key",
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(18, 18),
		TextColor3 = Theme.SubText,
		Text = tostring(index),
		Parent = slotButton,
	})

	local nameLabel = UIFactory.Label({
		Name = "ItemName",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.58),
		Size = UDim2.new(1, 0, 0.6, 0),
		Text = "Leer",
		TextColor3 = Theme.SubText,
		Parent = slotButton,
	})

	inventorySlots[index] = {
		Button = slotButton,
		Stroke = slotStroke,
		NameLabel = nameLabel,
	}
end

local auctionPanel, auctionStroke = UIFactory.Panel({
	Name = "AuctionPanel",
	AnchorPoint = Vector2.new(0.5, 1),
	Position = AUCTION_HIDDEN,
	Size = UDim2.fromOffset(480, 300),
	Visible = false,
	Parent = screenGui,
})
auctionStroke.Thickness = 3
addScale(auctionPanel, isTouchOnly and 0.72 or 1)

local categoryBadge = create("Frame", {
	Name = "CategoryBadge",
	Position = UDim2.fromOffset(14, 12),
	Size = UDim2.fromOffset(160, 24),
	BackgroundColor3 = Theme.Cyan,
	BorderSizePixel = 0,
	Parent = auctionPanel,
})
UIFactory.Corner(categoryBadge, 8)
local badgeLabel = UIFactory.Label({
	Name = "Label",
	Position = UDim2.fromOffset(6, 3),
	Size = UDim2.new(1, -12, 1, -6),
	Font = Theme.FontBlack,
	Text = "ITEM",
	Parent = categoryBadge,
})

local auctionTimeLabel = UIFactory.Label({
	Name = "TimeLeft",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 6),
	Size = UDim2.fromOffset(110, 40),
	Font = Theme.FontBlack,
	TextXAlignment = Enum.TextXAlignment.Right,
	Text = "0 s",
	Parent = auctionPanel,
})

local itemNameLabel = UIFactory.Label({
	Name = "ItemName",
	Position = UDim2.fromOffset(14, 42),
	Size = UDim2.new(1, -28, 0, 34),
	Font = Theme.FontBlack,
	Text = "",
	Parent = auctionPanel,
})

local descriptionLabel = UIFactory.Label({
	Name = "Description",
	Position = UDim2.fromOffset(14, 78),
	Size = UDim2.new(1, -28, 0, 20),
	Font = Theme.FontRegular,
	TextColor3 = Theme.SubText,
	Text = "",
	Parent = auctionPanel,
})

local bidInfoLabel = UIFactory.Label({
	Name = "BidInfo",
	Position = UDim2.fromOffset(14, 102),
	Size = UDim2.new(1, -28, 0, 24),
	TextColor3 = Theme.Gold,
	Text = "",
	Parent = auctionPanel,
})

local timeBarBack = create("Frame", {
	Name = "TimeBar",
	Position = UDim2.fromOffset(14, 132),
	Size = UDim2.new(1, -28, 0, 8),
	BackgroundColor3 = Theme.Background,
	BorderSizePixel = 0,
	Parent = auctionPanel,
})
UIFactory.Corner(timeBarBack, 4)
local timeBarFill = create("Frame", {
	Name = "Fill",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Theme.Cyan,
	BorderSizePixel = 0,
	Parent = timeBarBack,
})
UIFactory.Corner(timeBarFill, 4)

local statusBanner = create("Frame", {
	Name = "StatusBanner",
	Position = UDim2.fromOffset(14, 148),
	Size = UDim2.new(1, -28, 0, 34),
	BackgroundColor3 = Theme.PanelLight,
	BorderSizePixel = 0,
	Parent = auctionPanel,
})
UIFactory.Corner(statusBanner, 8)

local quickBidRow = create("Frame", {
	Name = "QuickBids",
	Position = UDim2.fromOffset(14, 190),
	Size = UDim2.new(1, -28, 0, 58),
	BackgroundTransparency = 1,
	Parent = auctionPanel,
})
create("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, 8),
	Parent = quickBidRow,
})

local quickBidButtons = {}
for index = 1, #QUICK_BID_EXTRAS do
	local color = index == 1 and Theme.Gold or Theme.Cyan
	local button = UIFactory.Button({
		Name = "QuickBid" .. index,
		Size = UDim2.new(index == 1 and 0.58 or 0.42, -4, 1, 0),
		LayoutOrder = index,
		BackgroundColor3 = color,
		TextColor3 = Theme.Background,
		Text = QUICK_BID_TAGS[index],
		Parent = quickBidRow,
	})
	button:SetAttribute("Amount", 0)
	quickBidButtons[index] = button
end

local customRow = create("Frame", {
	Name = "CustomBid",
	Position = UDim2.fromOffset(14, 254),
	Size = UDim2.new(1, -28, 0, 40),
	BackgroundTransparency = 1,
	Parent = auctionPanel,
})
create("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, 8),
	Parent = customRow,
})

local customBidBox = UIFactory.TextBox({
	Name = "Amount",
	Size = UDim2.new(0.62, -4, 1, 0),
	LayoutOrder = 1,
	PlaceholderText = "Eigenes Gebot...",
	Parent = customRow,
})

local customBidButton = UIFactory.Button({
	Name = "BidButton",
	Size = UDim2.new(0.38, -4, 1, 0),
	LayoutOrder = 2,
	BackgroundColor3 = Theme.Magenta,
	Text = "BIETEN",
	Parent = customRow,
})

local hintLabel = UIFactory.Label({
	Name = "Hint",
	Position = UDim2.fromOffset(8, 4),
	Size = UDim2.new(1, -16, 1, -8),
	Font = Theme.FontBlack,
	TextColor3 = Theme.Text,
	Text = "",
	Parent = statusBanner,
})

if isTouchOnly then
	-- Am Handy nur die zwei großen Knöpfe – eigenes Gebot per Tastatur ist dort zu umständlich
	customRow.Visible = false
	auctionPanel.Size = UDim2.fromOffset(480, 258)
end

local chaosBanner = create("CanvasGroup", {
	Name = "ChaosBanner",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.32),
	Size = UDim2.fromOffset(560, 150),
	BackgroundColor3 = Theme.Panel,
	BackgroundTransparency = 0.05,
	BorderSizePixel = 0,
	GroupTransparency = 1,
	Visible = false,
	Parent = screenGui,
})
UIFactory.Corner(chaosBanner, 14)
local chaosStroke = UIFactory.Stroke(chaosBanner, Theme.Red, 3, 0)
local chaosBannerScale = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled and 0.7 or 1
addScale(chaosBanner, chaosBannerScale)
if chaosBannerScale < 1 then
	chaosBanner.AnchorPoint = Vector2.new(0.5, 0)
	chaosBanner.Position = UDim2.new(0.5, 0, 0, 64)
end

UIFactory.Label({
	Name = "Title",
	Position = UDim2.fromOffset(16, 10),
	Size = UDim2.new(1, -32, 0, 22),
	Font = Theme.FontBlack,
	TextColor3 = Theme.Red,
	Text = "⚠ CHAOS-EVENT ⚠",
	Parent = chaosBanner,
})

local chaosNameLabel = UIFactory.Label({
	Name = "EventName",
	Position = UDim2.fromOffset(16, 34),
	Size = UDim2.new(1, -32, 0, 44),
	Font = Theme.FontBlack,
	Text = "",
	Parent = chaosBanner,
})

local chaosDescriptionLabel = UIFactory.Label({
	Name = "Description",
	Position = UDim2.fromOffset(16, 80),
	Size = UDim2.new(1, -32, 0, 22),
	Font = Theme.FontRegular,
	TextColor3 = Theme.Text,
	Text = "",
	Parent = chaosBanner,
})

local chaosTriggerLabel = UIFactory.Label({
	Name = "TriggeredBy",
	Position = UDim2.fromOffset(16, 104),
	Size = UDim2.new(1, -32, 0, 20),
	TextColor3 = Theme.SubText,
	Text = "",
	Parent = chaosBanner,
})

local chaosBarBack = create("Frame", {
	Name = "DurationBar",
	Position = UDim2.new(0, 16, 1, -18),
	Size = UDim2.new(1, -32, 0, 8),
	BackgroundColor3 = Theme.Background,
	BorderSizePixel = 0,
	Parent = chaosBanner,
})
UIFactory.Corner(chaosBarBack, 4)
local chaosBarFill = create("Frame", {
	Name = "Fill",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Theme.Red,
	BorderSizePixel = 0,
	Parent = chaosBarBack,
})
UIFactory.Corner(chaosBarFill, 4)

local auctionState = {
	Active = false,
	Entry = nil,
	Duration = 1,
	TimeLeft = 0,
	CurrentBid = 0,
	HighestBidder = nil,
}
local panelToken = 0
local chaosToken = 0
local shakeToken = 0
local lastBidSent = 0
local lastUseSent = 0
local lastCoins = coinsValue.Value

local function isLocalAlive()
	return player:GetAttribute("Alive") == true
end

local function getInventory()
	local raw = player:GetAttribute("Inventory")
	local items = {}
	if typeof(raw) == "string" and raw ~= "" then
		for itemId in string.gmatch(raw, "[^,]+") do
			table.insert(items, itemId)
		end
	end
	return items
end

local function formatTime(seconds)
	seconds = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function computeMinimumBid()
	if not auctionState.Entry then
		return 0
	end
	if auctionState.HighestBidder then
		return auctionState.CurrentBid + Config.MinBidIncrement.Value
	end
	return auctionState.Entry.StartBid
end

local function refreshAuctionPanel()
	if not auctionState.Active or not auctionState.Entry then
		return
	end
	local entry = auctionState.Entry
	local minimumBid = computeMinimumBid()

	auctionTimeLabel.Text = string.format("%d s", math.max(auctionState.TimeLeft, 0))
	auctionTimeLabel.TextColor3 = auctionState.TimeLeft <= 3 and Theme.Red or Theme.Text

	if auctionState.HighestBidder then
		bidInfoLabel.Text = string.format("Höchstgebot: %d 💰 von %s", auctionState.CurrentBid, auctionState.HighestBidder)
	else
		bidInfoLabel.Text = string.format("Noch kein Gebot • Start: %d 💰", entry.StartBid)
	end

	TweenService:Create(timeBarFill, TweenInfo.new(0.3), {
		Size = UDim2.fromScale(math.clamp(auctionState.TimeLeft / auctionState.Duration, 0, 1), 1),
	}):Play()

	local alive = isLocalAlive()
	local isHighest = auctionState.HighestBidder ~= nil and auctionState.HighestBidder == player.DisplayName
	local inventoryFull = entry.Kind == "Usable" and #getInventory() >= ItemCatalog.MaxInventory
	local coins = coinsValue.Value

	for index, button in ipairs(quickBidButtons) do
		local amount = minimumBid + QUICK_BID_EXTRAS[index]
		button:SetAttribute("Amount", amount)
		if index == 1 then
			button.Text = string.format("BIETEN  %d 💰", amount)
		else
			button.Text = string.format("%s → %d 💰", QUICK_BID_TAGS[index], amount)
		end
		UIFactory.SetButtonEnabled(button, alive and not isHighest and not inventoryFull and coins >= amount)
	end
	UIFactory.SetButtonEnabled(customBidButton, alive and not isHighest and not inventoryFull and coins >= minimumBid)

	local statusText, statusColor
	if not alive then
		statusText, statusColor = "Nur Spieler in der Arena können bieten", Theme.PanelLight
	elseif isHighest then
		statusText, statusColor = "✅ DU FÜHRST!", Theme.Green
	elseif inventoryFull then
		statusText, statusColor = "Inventar voll – benutze zuerst ein Item", Theme.Orange
	elseif coins < minimumBid then
		statusText, statusColor = string.format("Zu wenig Münzen – du hast %d 💰", coins), Theme.Red
	elseif auctionState.HighestBidder then
		statusText, statusColor = string.format("⚡ %s führt – überbiete!", auctionState.HighestBidder), Theme.Orange
	else
		statusText = isTouchOnly and "👉 Tippe BIETEN!" or "👉 Klick BIETEN oder Taste [B]"
		statusColor = Theme.Cyan
	end
	hintLabel.Text = statusText
	hintLabel.TextColor3 = statusColor == Theme.PanelLight and Theme.SubText or Theme.Background
	statusBanner.BackgroundColor3 = statusColor
end

local function showAuctionPanel()
	panelToken += 1
	auctionPanel.Visible = true
	TweenService:Create(auctionPanel, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Position = AUCTION_SHOWN,
	}):Play()
end

local function hideAuctionPanel(delayTime)
	panelToken += 1
	local token = panelToken
	task.delay(delayTime, function()
		if token ~= panelToken then
			return
		end
		local tween = TweenService:Create(auctionPanel, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = AUCTION_HIDDEN,
		})
		tween.Completed:Connect(function()
			if token == panelToken then
				auctionPanel.Visible = false
			end
		end)
		tween:Play()
	end)
end

local function applyEntryVisuals(entry)
	itemNameLabel.Text = entry.Name
	itemNameLabel.TextColor3 = entry.Color
	descriptionLabel.Text = entry.Description
	auctionStroke.Color = entry.Color
	timeBarFill.BackgroundColor3 = entry.Color

	if entry.Category == "Chaos" then
		badgeLabel.Text = "⚠ CHAOS"
		categoryBadge.BackgroundColor3 = Theme.Red
	elseif entry.Kind == "Usable" then
		badgeLabel.Text = "ITEM • BENUTZBAR"
		categoryBadge.BackgroundColor3 = Theme.Magenta
	else
		badgeLabel.Text = "ITEM • SOFORT"
		categoryBadge.BackgroundColor3 = Theme.Cyan
	end
end

local function beginAuction(entry, duration, timeLeft, currentBid, highestBidder)
	auctionState.Active = true
	auctionState.Entry = entry
	auctionState.Duration = math.max(duration, 1)
	auctionState.TimeLeft = timeLeft
	auctionState.CurrentBid = currentBid
	auctionState.HighestBidder = highestBidder

	applyEntryVisuals(entry)
	timeBarFill.Size = UDim2.fromScale(math.clamp(timeLeft / auctionState.Duration, 0, 1), 1)
	customBidBox.Text = ""
	showAuctionPanel()
	refreshAuctionPanel()
end

local function placeBid(amount)
	if not auctionState.Active or typeof(amount) ~= "number" then
		return
	end
	amount = math.floor(amount)
	if amount < 1 then
		return
	end
	local now = os.clock()
	if now - lastBidSent < CLIENT_BID_COOLDOWN then
		return
	end
	lastBidSent = now
	Remotes.PlaceBid:FireServer(amount)
end

local function submitCustomBid()
	if not UIFactory.IsButtonEnabled(customBidButton) then
		return
	end
	local amount = tonumber(customBidBox.Text)
	if not amount then
		Notifications.Show("Bitte gib eine Zahl ein.", "Error")
		return
	end
	local minimumBid = computeMinimumBid()
	if amount < minimumBid then
		Notifications.Show(string.format("Mindestgebot: %d Münzen.", minimumBid), "Error")
		return
	end
	if amount > coinsValue.Value then
		Notifications.Show("Nicht genug Münzen.", "Error")
		return
	end
	placeBid(amount)
	customBidBox.Text = ""
end

local function refreshInventory()
	local items = getInventory()
	for index, slot in ipairs(inventorySlots) do
		local entry = items[index] and ItemCatalog.Get(items[index])
		if entry then
			slot.Button:SetAttribute("ItemId", entry.Id)
			slot.NameLabel.Text = entry.Name
			slot.NameLabel.TextColor3 = entry.Color
			slot.Stroke.Color = entry.Color
			slot.Stroke.Transparency = 0
			UIFactory.SetButtonColor(slot.Button, Theme.PanelLight)
		else
			slot.Button:SetAttribute("ItemId", nil)
			slot.NameLabel.Text = "Leer"
			slot.NameLabel.TextColor3 = Theme.SubText
			slot.Stroke.Color = Color3.new(0, 0, 0)
			slot.Stroke.Transparency = 0.6
			UIFactory.SetButtonColor(slot.Button, Theme.Panel)
		end
	end
	refreshAuctionPanel()
end

local function useSlot(index)
	local itemId = getInventory()[index]
	if not itemId or not isLocalAlive() then
		return
	end
	local now = os.clock()
	if now - lastUseSent < CLIENT_USE_COOLDOWN then
		return
	end
	lastUseSent = now
	Remotes.UseItem:FireServer(itemId)

	local slot = inventorySlots[index]
	if slot then
		slot.Button.BackgroundColor3 = Color3.new(1, 1, 1)
		TweenService:Create(slot.Button, TweenInfo.new(0.3), {
			BackgroundColor3 = slot.Button:GetAttribute("BaseColor"),
		}):Play()
	end
end

local function spawnCoinPopup(difference)
	local popup = create("TextLabel", {
		Name = "CoinPopup",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 140, 0, 10),
		Size = UDim2.fromOffset(70, 26),
		BackgroundTransparency = 1,
		Font = Theme.FontBlack,
		TextScaled = true,
		Text = (difference > 0 and "+" or "") .. tostring(difference),
		TextColor3 = difference > 0 and Theme.Green or Theme.Red,
		TextStrokeTransparency = 0.4,
		Parent = coinPanel,
	})
	local tween = TweenService:Create(popup, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.new(0, 140, 0, -30),
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	})
	tween.Completed:Connect(function()
		popup:Destroy()
	end)
	tween:Play()
end

local function onCoinsChanged()
	local value = coinsValue.Value
	coinLabel.Text = "💰 " .. tostring(value)
	local difference = value - lastCoins
	lastCoins = value
	if difference ~= 0 and isLocalAlive() then
		spawnCoinPopup(difference)
	end
	refreshAuctionPanel()
end

local function updateHud()
	local state = Values.GameState.Value
	local title = STATE_TITLES[state] or state
	if state == "InRound" then
		title = "RUNDE " .. tostring(Values.RoundNumber.Value)
	end
	stateLabel.Text = title
	timerLabel.Text = formatTime(Values.Timer.Value)
	timerLabel.TextColor3 = (state == "InRound" and Values.Timer.Value <= 10) and Theme.Red or Theme.Text
	aliveLabel.Visible = state == "InRound"
	aliveLabel.Text = string.format("👥 %d am Leben", Values.AlivePlayers.Value)

	if state == "Waiting" then
		infoLabel.Text = string.format("Mindestens %d Spieler benötigt", Config.MinPlayers.Value)
	elseif state == "Intermission" then
		infoLabel.Text = "Gleich geht's los – mach dich bereit!"
	elseif state == "InRound" then
		if Values.AuctionActive.Value then
			infoLabel.Text = "🔨 Auktion läuft – jetzt bieten!"
		else
			infoLabel.Text = string.format("Nächste Auktion in %d s", Values.NextAuctionIn.Value)
		end
	elseif state == "RoundEnd" then
		if Values.LastWinner.Value ~= "" then
			infoLabel.Text = "🏆 Sieger: " .. Values.LastWinner.Value
		else
			infoLabel.Text = "Kein Sieger in dieser Runde"
		end
	else
		infoLabel.Text = ""
	end
end

local function updateStatusChips()
	local now = Workspace:GetServerTimeNow()
	shieldChip.Visible = player:GetAttribute("HasShield") == true

	local goldLeft = (player:GetAttribute("GoldRushEnds") or 0) - now
	goldChip.Visible = goldLeft > 0
	if goldLeft > 0 then
		goldChipLabel.Text = string.format("✨ x2 • %d s", math.ceil(goldLeft))
	end

	local immuneLeft = (player:GetAttribute("ChaosImmuneEnds") or 0) - now
	immuneChip.Visible = immuneLeft > 0
	if immuneLeft > 0 then
		immuneChipLabel.Text = string.format("🔰 Immun • %d s", math.ceil(immuneLeft))
	end
end

local function startCameraShake(duration, intensity)
	shakeToken += 1
	local token = shakeToken
	local endTime = os.clock() + duration
	local connection
	connection = RunService.RenderStepped:Connect(function()
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if token ~= shakeToken or os.clock() >= endTime then
			if humanoid and token == shakeToken then
				humanoid.CameraOffset = Vector3.zero
			end
			connection:Disconnect()
			return
		end
		if humanoid then
			humanoid.CameraOffset = Vector3.new(
				(math.random() - 0.5) * 2 * intensity,
				(math.random() - 0.5) * 2 * intensity,
				0
			)
		end
	end)
end

local function showChaos(payload)
	if typeof(payload) ~= "table" then
		return
	end
	local entry = ItemCatalog.Get(payload.Id)
	local color = entry and entry.Color or Theme.Red
	local duration = typeof(payload.Duration) == "number" and payload.Duration or 3

	chaosToken += 1
	local token = chaosToken

	chaosNameLabel.Text = tostring(payload.Name or "Chaos")
	chaosNameLabel.TextColor3 = color
	chaosDescriptionLabel.Text = tostring(payload.Description or "")
	if payload.TriggeredBy == player.DisplayName then
		chaosTriggerLabel.Text = "Von dir ausgelöst – du bist immun!"
		chaosTriggerLabel.TextColor3 = Theme.Green
	else
		chaosTriggerLabel.Text = "Ausgelöst von " .. tostring(payload.TriggeredBy or "?")
		chaosTriggerLabel.TextColor3 = Theme.SubText
	end
	chaosStroke.Color = color
	chaosBarFill.BackgroundColor3 = color

	chaosBanner.Visible = true
	chaosBanner.GroupTransparency = 1
	TweenService:Create(chaosBanner, TweenInfo.new(0.25), { GroupTransparency = 0 }):Play()

	chaosBarFill.Size = UDim2.fromScale(1, 1)
	TweenService:Create(chaosBarFill, TweenInfo.new(math.max(duration, 0.1), Enum.EasingStyle.Linear), {
		Size = UDim2.fromScale(0, 1),
	}):Play()

	chaosFlash.BackgroundColor3 = color
	chaosFlash.BackgroundTransparency = 0.55
	TweenService:Create(chaosFlash, TweenInfo.new(0.8), { BackgroundTransparency = 1 }):Play()

	if payload.Id == "MeteorShower" then
		startCameraShake(duration, 0.35)
	end

	task.delay(math.max(duration, 3.5), function()
		if token ~= chaosToken then
			return
		end
		local tween = TweenService:Create(chaosBanner, TweenInfo.new(0.4), { GroupTransparency = 1 })
		tween.Completed:Connect(function()
			if token == chaosToken then
				chaosBanner.Visible = false
			end
		end)
		tween:Play()
	end)
end

local spinningCoins = {}

local function trackCoin(coin)
	if coin:IsA("BasePart") then
		spinningCoins[coin] = {
			Position = coin.Position,
			Phase = math.random() * math.pi * 2,
		}
	end
end

coinFolder.ChildAdded:Connect(trackCoin)
coinFolder.ChildRemoved:Connect(function(coin)
	spinningCoins[coin] = nil
end)
for _, coin in ipairs(coinFolder:GetChildren()) do
	trackCoin(coin)
end

RunService.RenderStepped:Connect(function()
	local t = os.clock()
	for coin, info in pairs(spinningCoins) do
		if coin.Parent then
			coin.CFrame = CFrame.new(info.Position + Vector3.new(0, math.sin(t * 3 + info.Phase) * 0.3, 0))
				* CFrame.Angles(0, t * 3 + info.Phase, 0)
		else
			spinningCoins[coin] = nil
		end
	end
end)

for _, button in ipairs(quickBidButtons) do
	button.Activated:Connect(function()
		if UIFactory.IsButtonEnabled(button) then
			placeBid(button:GetAttribute("Amount"))
		end
	end)
end

customBidButton.Activated:Connect(submitCustomBid)

customBidBox:GetPropertyChangedSignal("Text"):Connect(function()
	local cleaned = string.sub(string.gsub(customBidBox.Text, "%D", ""), 1, 7)
	if cleaned ~= customBidBox.Text then
		customBidBox.Text = cleaned
	end
end)

customBidBox.FocusLost:Connect(function(enterPressed)
	if enterPressed then
		submitCustomBid()
	end
end)

for index, slot in ipairs(inventorySlots) do
	slot.Button.Activated:Connect(function()
		useSlot(index)
	end)
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end
	if input.KeyCode == BID_HOTKEY then
		local minButton = quickBidButtons[1]
		if auctionState.Active and UIFactory.IsButtonEnabled(minButton) then
			placeBid(minButton:GetAttribute("Amount"))
		end
		return
	end
	for index, keyCode in ipairs(INVENTORY_KEYS) do
		if input.KeyCode == keyCode then
			useSlot(index)
			return
		end
	end
end)

Remotes.AuctionStarted.OnClientEvent:Connect(function(payload)
	if typeof(payload) ~= "table" then
		return
	end
	local entry = ItemCatalog.Get(payload.Id)
	if not entry then
		return
	end
	local duration = typeof(payload.Duration) == "number" and payload.Duration or Config.AuctionDuration.Value
	beginAuction(entry, duration, duration, 0, nil)
	Notifications.Show("🔨 Neue Auktion: " .. entry.Name, "Info", 2.5)
end)

Remotes.AuctionUpdate.OnClientEvent:Connect(function(payload)
	if typeof(payload) ~= "table" then
		return
	end
	local currentBid = typeof(payload.CurrentBid) == "number" and payload.CurrentBid or 0
	local timeLeft = typeof(payload.TimeLeft) == "number" and payload.TimeLeft or 0
	local highestBidder = typeof(payload.HighestBidder) == "string" and payload.HighestBidder or nil

	if not auctionState.Active or not auctionState.Entry or auctionState.Entry.Id ~= payload.Id then
		local entry = ItemCatalog.Get(payload.Id)
		if not entry then
			return
		end
		beginAuction(entry, Config.AuctionDuration.Value, timeLeft, currentBid, highestBidder)
		return
	end

	auctionState.CurrentBid = currentBid
	auctionState.TimeLeft = timeLeft
	auctionState.HighestBidder = highestBidder
	refreshAuctionPanel()
end)

Remotes.AuctionEnded.OnClientEvent:Connect(function(payload)
	if typeof(payload) ~= "table" then
		return
	end
	auctionState.Active = false
	auctionState.HighestBidder = nil

	for _, button in ipairs(quickBidButtons) do
		UIFactory.SetButtonEnabled(button, false)
	end
	UIFactory.SetButtonEnabled(customBidButton, false)
	auctionTimeLabel.Text = "0 s"
	timeBarFill.Size = UDim2.fromScale(0, 1)
	hintLabel.Text = ""

	if payload.Cancelled then
		bidInfoLabel.Text = "Auktion abgebrochen"
	elseif payload.Sold then
		local winnerName = tostring(payload.WinnerName)
		local price = typeof(payload.Price) == "number" and payload.Price or 0
		bidInfoLabel.Text = string.format("🔨 VERKAUFT an %s für %d 💰", winnerName, price)
		if winnerName ~= player.DisplayName then
			Notifications.Show(string.format("🔨 %s ersteigert %s für %d 💰", winnerName, tostring(payload.Name), price), "Info")
		end
	else
		bidInfoLabel.Text = "Nicht verkauft – niemand hat geboten."
	end

	if auctionPanel.Visible then
		hideAuctionPanel(2.5)
	end
end)

Remotes.ChaosEvent.OnClientEvent:Connect(showChaos)

Remotes.Notify.OnClientEvent:Connect(function(text, kind)
	if typeof(text) == "string" then
		Notifications.Show(text, typeof(kind) == "string" and kind or "Info")
	end
end)

local KILL_FEED_MAX = 3
local KILL_FEED_DURATION = 4
local killFeed = create("Frame", {
	Name = "KillFeed",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -16, 0, 64),
	Size = UDim2.fromOffset(260, 3 * 30),
	BackgroundTransparency = 1,
	Parent = screenGui,
})
addScale(killFeed)
create("UIListLayout", {
	FillDirection = Enum.FillDirection.Vertical,
	HorizontalAlignment = Enum.HorizontalAlignment.Right,
	SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, 4),
	Parent = killFeed,
})
local killFeedEntries = {}
local killFeedCounter = 0

local function removeKillFeedEntry(entry)
	local index = table.find(killFeedEntries, entry)
	if index then
		table.remove(killFeedEntries, index)
	end
	if entry.Parent then
		local tween = TweenService:Create(entry, TweenInfo.new(0.25), { GroupTransparency = 1 })
		tween.Completed:Connect(function()
			entry:Destroy()
		end)
		tween:Play()
	end
end

local function addKillFeedEntry(text)
	killFeedCounter += 1
	local entry = create("CanvasGroup", {
		Name = "Entry",
		Size = UDim2.fromOffset(260, 26),
		BackgroundColor3 = Theme.Panel,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		LayoutOrder = killFeedCounter,
		Parent = killFeed,
	})
	UIFactory.Corner(entry, 8)
	UIFactory.Label({
		Position = UDim2.fromOffset(8, 3),
		Size = UDim2.new(1, -16, 1, -6),
		TextXAlignment = Enum.TextXAlignment.Right,
		Font = Theme.Font,
		Text = text,
		Parent = entry,
	})
	table.insert(killFeedEntries, entry)
	while #killFeedEntries > KILL_FEED_MAX do
		removeKillFeedEntry(killFeedEntries[1])
	end
	task.delay(KILL_FEED_DURATION, function()
		removeKillFeedEntry(entry)
	end)
end

Remotes.PlayerEliminated.OnClientEvent:Connect(function(playerName, remaining)
	if typeof(playerName) ~= "string" or playerName == player.DisplayName then
		return
	end
	addKillFeedEntry(string.format("💀 %s raus • %d übrig", playerName, tonumber(remaining) or 0))
end)

for _, valueObject in ipairs(Values:GetChildren()) do
	if valueObject:IsA("ValueBase") then
		valueObject.Changed:Connect(updateHud)
	end
end

coinsValue.Changed:Connect(onCoinsChanged)
player:GetAttributeChangedSignal("Inventory"):Connect(refreshInventory)
player:GetAttributeChangedSignal("Alive"):Connect(refreshAuctionPanel)

local function bindCamera()
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
	end
	updateScale()
end
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
bindCamera()

task.spawn(function()
	while screenGui.Parent do
		updateStatusChips()
		task.wait(0.2)
	end
end)

coinLabel.Text = "💰 " .. tostring(coinsValue.Value)
updateHud()
refreshInventory()

if Values.AuctionActive.Value then
	local entry = ItemCatalog.Get(Values.CurrentAuctionItem.Value)
	if entry then
		local highestBidder = Values.HighestBidder.Value ~= "" and Values.HighestBidder.Value or nil
		beginAuction(entry, Config.AuctionDuration.Value, Values.AuctionTimer.Value, Values.CurrentBid.Value, highestBidder)
	end
end
