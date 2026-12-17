local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local Config = GameSystem:WaitForChild("Config")

local ClientModules = script.Parent:WaitForChild("ClientModules")
local UIFactory = require(ClientModules:WaitForChild("UIFactory"))

local Theme = UIFactory.Theme
local create = UIFactory.Create

local PROMPT_COOLDOWN = 1
local PANEL_TWEEN = TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local VIP_CHAT_PREFIX = "<font color=\"#FFC828\"><b>[VIP]</b></font> "

local OFFERS = {
	{
		Key = "VIP",
		ConfigName = "GamePassVIP",
		InfoType = Enum.InfoType.GamePass,
		Attribute = "VIP",
		Icon = "⭐",
		Title = "VIP",
		Color = Theme.Gold,
		Describe = function()
			local multiplier = Config:FindFirstChild("VIPCoinMultiplier")
			return string.format(
				"%dx Münzen beim Einsammeln + goldenes VIP-Schild",
				multiplier and multiplier.Value or 2
			)
		end,
	},
	{
		Key = "Starter",
		ConfigName = "GamePassStarter",
		InfoType = Enum.InfoType.GamePass,
		Attribute = "StarterPass",
		Icon = "💼",
		Title = "STARTKAPITAL",
		Color = Theme.Cyan,
		Describe = function()
			local bonus = Config:FindFirstChild("StarterBonusCoins")
			return string.format("+%d Münzen bei jedem Rundenstart – für immer", bonus and bonus.Value or 15)
		end,
	},
	{
		Key = "CoinPack",
		ConfigName = "ProductCoinPack",
		InfoType = Enum.InfoType.Product,
		Attribute = nil,
		Icon = "💰",
		Title = "MÜNZPAKET",
		Color = Theme.Green,
		Describe = function()
			local amount = Config:FindFirstChild("CoinPackAmount")
			return string.format(
				"+%d Münzen sofort (sonst beim nächsten Start) – mehrfach kaufbar",
				amount and amount.Value or 25
			)
		end,
	},
}

local function getOfferId(offer)
	local value = Config:FindFirstChild(offer.ConfigName)
	if value and typeof(value.Value) == "number" then
		return math.floor(value.Value)
	end
	return 0
end

local oldGui = playerGui:FindFirstChild("AuctionArenaShop")
if oldGui then
	oldGui:Destroy()
end

local shopGui = create("ScreenGui", {
	Name = "AuctionArenaShop",
	ResetOnSpawn = false,
	IgnoreGuiInset = false,
	DisplayOrder = 8,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local uiScales = {}
local function addScale(guiObject)
	local uiScale = create("UIScale", { Parent = guiObject })
	table.insert(uiScales, uiScale)
	return uiScale
end

local shopButton = UIFactory.Button({
	Name = "ShopButton",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -16, 0, 8),
	Size = UDim2.fromOffset(124, 50),
	BackgroundColor3 = Theme.Gold,
	TextColor3 = Theme.Background,
	Text = "🛒 SHOP",
	Visible = false,
	Parent = shopGui,
})
addScale(shopButton)

local panel = UIFactory.Panel({
	Name = "ShopPanel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(540, 420),
	BackgroundTransparency = 0.02,
	Visible = false,
	Parent = shopGui,
})
local panelScale = addScale(panel)
UIFactory.Stroke(panel, Theme.Gold, 3, 0)

UIFactory.Label({
	Name = "Title",
	Position = UDim2.fromOffset(20, 14),
	Size = UDim2.new(1, -100, 0, 40),
	Font = Theme.FontBlack,
	TextColor3 = Theme.Gold,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "🛒 SHOP",
	Parent = panel,
})

local closeButton = UIFactory.Button({
	Name = "Close",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 14),
	Size = UDim2.fromOffset(44, 44),
	BackgroundColor3 = Theme.Red,
	Text = "✕",
	Parent = panel,
})

local list = create("Frame", {
	Name = "Offers",
	Position = UDim2.fromOffset(16, 70),
	Size = UDim2.new(1, -32, 1, -86),
	BackgroundTransparency = 1,
	Parent = panel,
})
create("UIListLayout", {
	FillDirection = Enum.FillDirection.Vertical,
	SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, 10),
	Parent = list,
})

local cards = {}
local lastPromptTime = 0

local function isOwned(card)
	return card.Offer.Attribute ~= nil and player:GetAttribute(card.Offer.Attribute) == true
end

local function refreshCard(card)
	local offerId = getOfferId(card.Offer)
	card.Frame.Visible = offerId > 0
	card.Description.Text = card.Offer.Describe()
	if isOwned(card) then
		card.Button.Text = "✔ GEKAUFT"
		UIFactory.SetButtonEnabled(card.Button, false)
	else
		card.Button.Text = card.PriceText or "KAUFEN"
		UIFactory.SetButtonEnabled(card.Button, offerId > 0)
	end
end

local function loadPrice(card)
	local offerId = getOfferId(card.Offer)
	if offerId <= 0 then
		return
	end
	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfo(offerId, card.Offer.InfoType)
	end)
	if ok and typeof(info) == "table" and typeof(info.PriceInRobux) == "number" then
		card.PriceText = string.format("R$ %d", info.PriceInRobux)
	end
	refreshCard(card)
end

local function promptPurchase(card)
	if not UIFactory.IsButtonEnabled(card.Button) or isOwned(card) then
		return
	end
	local now = os.clock()
	if now - lastPromptTime < PROMPT_COOLDOWN then
		return
	end
	lastPromptTime = now

	local offerId = getOfferId(card.Offer)
	if offerId <= 0 then
		return
	end
	if card.Offer.InfoType == Enum.InfoType.GamePass then
		MarketplaceService:PromptGamePassPurchase(player, offerId)
	else
		MarketplaceService:PromptProductPurchase(player, offerId)
	end
end

for index, offer in ipairs(OFFERS) do
	local frame = UIFactory.Panel({
		Name = offer.Key,
		LayoutOrder = index,
		Size = UDim2.new(1, 0, 0, 98),
		BackgroundColor3 = Theme.PanelLight,
		Parent = list,
	})
	UIFactory.Stroke(frame, offer.Color, 2, 0.2)

	UIFactory.Label({
		Name = "Icon",
		Position = UDim2.fromOffset(10, 14),
		Size = UDim2.fromOffset(70, 70),
		Text = offer.Icon,
		Parent = frame,
	})
	UIFactory.Label({
		Name = "Name",
		Position = UDim2.fromOffset(90, 10),
		Size = UDim2.new(1, -250, 0, 34),
		Font = Theme.FontBlack,
		TextColor3 = offer.Color,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = offer.Title,
		Parent = frame,
	})
	local description = UIFactory.Label({
		Name = "Description",
		Position = UDim2.fromOffset(90, 46),
		Size = UDim2.new(1, -250, 0, 42),
		Font = Theme.FontRegular,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = frame,
	})
	local button = UIFactory.Button({
		Name = "Buy",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(140, 56),
		BackgroundColor3 = offer.Color,
		TextColor3 = Theme.Background,
		Text = "KAUFEN",
		Parent = frame,
	})

	local card = {
		Offer = offer,
		Frame = frame,
		Description = description,
		Button = button,
		PriceText = nil,
	}
	table.insert(cards, card)

	button.Activated:Connect(function()
		promptPurchase(card)
	end)
	if offer.Attribute then
		player:GetAttributeChangedSignal(offer.Attribute):Connect(function()
			refreshCard(card)
		end)
	end
	refreshCard(card)
	task.spawn(loadPrice, card)
end

local function refreshShopVisibility()
	local anyOffer = false
	for _, card in ipairs(cards) do
		if getOfferId(card.Offer) > 0 then
			anyOffer = true
		end
	end
	shopButton.Visible = anyOffer
	if not anyOffer then
		panel.Visible = false
	end
end

for _, offer in ipairs(OFFERS) do
	local value = Config:FindFirstChild(offer.ConfigName)
	if value then
		value.Changed:Connect(function()
			for _, card in ipairs(cards) do
				if card.Offer == offer then
					card.PriceText = nil
					refreshCard(card)
					task.spawn(loadPrice, card)
				end
			end
			refreshShopVisibility()
		end)
	end
end
refreshShopVisibility()

local function updateScale()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local viewport = camera.ViewportSize
	local scale = math.clamp(math.min(viewport.Y / 900, viewport.X / 1200), 0.55, 1)
	for _, uiScale in ipairs(uiScales) do
		uiScale.Scale = scale
	end
	local fit = math.min((viewport.Y - 40) / 420, (viewport.X - 40) / 540)
	panelScale.Scale = math.clamp(fit, 0.5, 1)
end

local function setPanelOpen(open)
	if open then
		for _, card in ipairs(cards) do
			refreshCard(card)
		end
		local targetScale = panelScale.Scale
		panelScale.Scale = targetScale * 0.85
		panel.Visible = true
		TweenService:Create(panelScale, PANEL_TWEEN, { Scale = targetScale }):Play()
	else
		panel.Visible = false
		updateScale()
	end
end

shopButton.Activated:Connect(function()
	setPanelOpen(not panel.Visible)
end)
closeButton.Activated:Connect(function()
	setPanelOpen(false)
end)

local function bindCamera(camera)
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
	end
	updateScale()
end
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	bindCamera(Workspace.CurrentCamera)
end)
bindCamera(Workspace.CurrentCamera)

if TextChatService.ChatVersion == Enum.ChatVersion.TextChatService then
	TextChatService.OnIncomingMessage = function(message)
		local source = message.TextSource
		if not source then
			return nil
		end
		local sender = Players:GetPlayerByUserId(source.UserId)
		if not sender or sender:GetAttribute("VIP") ~= true then
			return nil
		end
		local properties = Instance.new("TextChatMessageProperties")
		properties.PrefixText = VIP_CHAT_PREFIX .. message.PrefixText
		return properties
	end
end
