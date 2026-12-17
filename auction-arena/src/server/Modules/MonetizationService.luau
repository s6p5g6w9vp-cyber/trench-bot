local DataStoreService = game:GetService("DataStoreService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PlayerDataService = require(script.Parent:WaitForChild("PlayerDataService"))
local PersistenceService = require(script.Parent:WaitForChild("PersistenceService"))

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local Config = GameSystem:WaitForChild("Config")
local Remotes = GameSystem:WaitForChild("Remotes")

local MonetizationService = {}

local RECEIPT_STORE_NAME = "AuctionArena_Receipts_v1"
local MAX_RETRIES = 3
local VIP_ATTRIBUTE = "VIP"
local STARTER_ATTRIBUTE = "StarterPass"
local VIP_TAG_NAME = "VIPTag"
local VIP_GOLD = Color3.fromRGB(255, 200, 40)

local PASSES = {
	{ ConfigName = "GamePassVIP", Attribute = VIP_ATTRIBUTE, Message = "⭐ VIP aktiviert! Ab jetzt doppelte Münzen!" },
	{
		ConfigName = "GamePassStarter",
		Attribute = STARTER_ATTRIBUTE,
		Message = "💰 Startkapital aktiviert! Ab der nächsten Runde startest du mit mehr Münzen!",
	},
}

local receiptStore = nil
local receiptStoreAvailable = pcall(function()
	receiptStore = DataStoreService:GetDataStore(RECEIPT_STORE_NAME)
end)

local processedReceipts = {}
local initialized = false

local function getConfigId(name)
	local value = Config:FindFirstChild(name)
	if value and typeof(value.Value) == "number" then
		return math.floor(value.Value)
	end
	return 0
end

local function getConfigNumber(name, default)
	local value = Config:FindFirstChild(name)
	if value and typeof(value.Value) == "number" then
		return value.Value
	end
	return default
end

local function withRetries(callback)
	local lastError = nil
	for attempt = 1, MAX_RETRIES do
		local ok, result = pcall(callback)
		if ok then
			return true, result
		end
		lastError = result
		if attempt < MAX_RETRIES then
			task.wait(attempt)
		end
	end
	return false, lastError
end

local function removeVipTag(character)
	local head = character and character:FindFirstChild("Head")
	local tag = head and head:FindFirstChild(VIP_TAG_NAME)
	if tag then
		tag:Destroy()
	end
end

local function applyVipTag(player)
	local character = player.Character
	if not character then
		return
	end
	if player:GetAttribute(VIP_ATTRIBUTE) ~= true then
		removeVipTag(character)
		return
	end
	local head = character:WaitForChild("Head", 10)
	if not head or head:FindFirstChild(VIP_TAG_NAME) then
		return
	end

	local billboard = Instance.new("BillboardGui")
	billboard.Name = VIP_TAG_NAME
	billboard.Size = UDim2.fromOffset(90, 26)
	billboard.StudsOffset = Vector3.new(0, 2.6, 0)
	billboard.MaxDistance = 120
	billboard.LightInfluence = 0

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = VIP_GOLD
	label.TextStrokeTransparency = 0.2
	label.Text = "⭐ VIP"
	label.Parent = billboard

	billboard.Parent = head
end

local function refreshPass(player, pass)
	local passId = getConfigId(pass.ConfigName)
	if passId <= 0 then
		player:SetAttribute(pass.Attribute, false)
		return
	end
	local ok, owns = withRetries(function()
		return MarketplaceService:UserOwnsGamePassAsync(player.UserId, passId)
	end)
	if player.Parent ~= Players then
		return
	end
	if not ok then
		warn(string.format("[AuctionArena] Game-Pass-Prüfung fehlgeschlagen für %s: %s", player.Name, tostring(owns)))
		return
	end
	if owns == true then
		player:SetAttribute(pass.Attribute, true)
	elseif player:GetAttribute(pass.Attribute) == nil then
		player:SetAttribute(pass.Attribute, false)
	end
end

local function onPlayerAdded(player)
	player:GetAttributeChangedSignal(VIP_ATTRIBUTE):Connect(function()
		applyVipTag(player)
	end)
	player.CharacterAdded:Connect(function()
		applyVipTag(player)
	end)
	for _, pass in ipairs(PASSES) do
		task.spawn(refreshPass, player, pass)
	end
end

local function onGamePassPurchaseFinished(player, passId, purchased)
	if not purchased or typeof(passId) ~= "number" then
		return
	end
	for _, pass in ipairs(PASSES) do
		local configuredId = getConfigId(pass.ConfigName)
		if configuredId > 0 and configuredId == passId then
			-- Vom Server erneut bestätigen lassen, statt dem Ereignis blind zu vertrauen
			task.spawn(function()
				refreshPass(player, pass)
				if player:GetAttribute(pass.Attribute) == true then
					Remotes.Notify:FireClient(player, pass.Message, "Success")
				end
			end)
			return
		end
	end
end

local function grantCoinPack(player)
	local amount = math.max(1, math.floor(getConfigNumber("CoinPackAmount", 25)))
	if PlayerDataService.IsAlive(player) then
		PlayerDataService.AddCoins(player, amount)
		Remotes.Notify:FireClient(player, string.format("💰 +%d Münzen gekauft!", amount), "Success")
	else
		PlayerDataService.AddBankedCoins(player, amount)
		Remotes.Notify:FireClient(
			player,
			string.format("💰 +%d Münzen gespeichert – du bekommst sie beim nächsten Rundenstart!", amount),
			"Success"
		)
		task.spawn(PersistenceService.SavePlayer, player)
	end
end

local function processReceipt(receiptInfo)
	local purchaseId = receiptInfo.PurchaseId
	if processedReceipts[purchaseId] then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	local player = Players:GetPlayerByUserId(receiptInfo.PlayerId)
	if not player or not PlayerDataService.Get(player) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local coinPackId = getConfigId("ProductCoinPack")
	if coinPackId <= 0 or receiptInfo.ProductId ~= coinPackId then
		warn(string.format("[AuctionArena] Unbekanntes Produkt %s gekauft", tostring(receiptInfo.ProductId)))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	if receiptStoreAvailable then
		local ok, alreadyGranted = withRetries(function()
			return receiptStore:GetAsync(purchaseId)
		end)
		if not ok then
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		if alreadyGranted then
			processedReceipts[purchaseId] = true
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end
	end

	grantCoinPack(player)
	processedReceipts[purchaseId] = true

	if receiptStoreAvailable then
		local ok, saveError = withRetries(function()
			receiptStore:SetAsync(purchaseId, {
				UserId = receiptInfo.PlayerId,
				ProductId = receiptInfo.ProductId,
				Time = os.time(),
			})
		end)
		if not ok then
			warn(string.format("[AuctionArena] Kaufbeleg konnte nicht gespeichert werden: %s", tostring(saveError)))
		end
	end

	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function MonetizationService.GetStartingBonus(player)
	if player:GetAttribute(STARTER_ATTRIBUTE) == true then
		return math.max(0, math.floor(getConfigNumber("StarterBonusCoins", 15)))
	end
	return 0
end

function MonetizationService.Init()
	if initialized then
		return
	end
	initialized = true

	MarketplaceService.ProcessReceipt = processReceipt
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(onGamePassPurchaseFinished)

	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(onPlayerAdded, player)
		task.spawn(applyVipTag, player)
	end
end

return MonetizationService
