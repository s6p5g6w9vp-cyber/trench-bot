local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local ItemCatalog = require(GameSystem:WaitForChild("ItemCatalog"))
local Config = GameSystem:WaitForChild("Config")

local PlayerDataService = {}

local MAX_COINS = 1000000
local MAX_BANKED_COINS = 100000
local MAX_INVENTORY = ItemCatalog.MaxInventory

local dataByPlayer = {}

local function syncInventory(player, data)
	player:SetAttribute("Inventory", table.concat(data.Inventory, ","))
end

function PlayerDataService.AddPlayer(player)
	local existing = dataByPlayer[player]
	if existing then
		return existing
	end

	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"

	local coinsValue = Instance.new("IntValue")
	coinsValue.Name = "Coins"
	coinsValue.Value = 0
	coinsValue.Parent = leaderstats

	local winsValue = Instance.new("IntValue")
	winsValue.Name = "Wins"
	winsValue.Value = 0
	winsValue.Parent = leaderstats

	leaderstats.Parent = player

	local data = {
		Coins = 0,
		Wins = 0,
		Alive = false,
		Inventory = {},
		Shield = false,
		CoinMultiplierUntil = 0,
		ChaosImmuneUntil = 0,
		RescueGraceUntil = 0,
		LastBidTime = 0,
		LastUseTime = 0,
		PersistenceLoaded = false,
		BankedCoins = 0,
		CoinsValue = coinsValue,
		WinsValue = winsValue,
	}
	dataByPlayer[player] = data

	player:SetAttribute("Alive", false)
	player:SetAttribute("HasShield", false)
	player:SetAttribute("Inventory", "")
	player:SetAttribute("GoldRushEnds", 0)
	player:SetAttribute("ChaosImmuneEnds", 0)

	return data
end

function PlayerDataService.RemovePlayer(player)
	dataByPlayer[player] = nil
end

function PlayerDataService.Get(player)
	return dataByPlayer[player]
end

function PlayerDataService.GetCoins(player)
	local data = dataByPlayer[player]
	return data and data.Coins or 0
end

function PlayerDataService.SetCoins(player, amount)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	data.Coins = math.clamp(math.floor(amount), 0, MAX_COINS)
	data.CoinsValue.Value = data.Coins
end

function PlayerDataService.AddCoins(player, amount)
	local data = dataByPlayer[player]
	if not data or amount <= 0 then
		return
	end
	PlayerDataService.SetCoins(player, data.Coins + amount)
end

function PlayerDataService.TrySpendCoins(player, amount)
	local data = dataByPlayer[player]
	if not data or amount < 0 or data.Coins < amount then
		return false
	end
	PlayerDataService.SetCoins(player, data.Coins - amount)
	return true
end

function PlayerDataService.SetAlive(player, alive)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	data.Alive = alive
	player:SetAttribute("Alive", alive)
end

function PlayerDataService.IsAlive(player)
	local data = dataByPlayer[player]
	return data ~= nil and data.Alive == true and player.Parent == Players
end

function PlayerDataService.GetAlivePlayers()
	local alive = {}
	for player, data in pairs(dataByPlayer) do
		if data.Alive and player.Parent == Players then
			table.insert(alive, player)
		end
	end
	return alive
end

function PlayerDataService.AddWin(player)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	data.Wins += 1
	data.WinsValue.Value = data.Wins
end

function PlayerDataService.SetWins(player, wins)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	data.Wins = math.max(0, math.floor(wins))
	data.WinsValue.Value = data.Wins
end

function PlayerDataService.SetShield(player, enabled)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	data.Shield = enabled
	player:SetAttribute("HasShield", enabled)
end

function PlayerDataService.HasShield(player)
	local data = dataByPlayer[player]
	return data ~= nil and data.Shield == true
end

function PlayerDataService.SetGoldRush(player, duration)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	data.CoinMultiplierUntil = os.clock() + duration
	player:SetAttribute("GoldRushEnds", Workspace:GetServerTimeNow() + duration)
end

function PlayerDataService.GetCoinMultiplier(player)
	local data = dataByPlayer[player]
	if not data then
		return 1
	end
	local multiplier = 1
	if player:GetAttribute("VIP") == true then
		local vipMultiplier = Config:FindFirstChild("VIPCoinMultiplier")
		multiplier = vipMultiplier and math.max(1, vipMultiplier.Value) or 2
	end
	if os.clock() < data.CoinMultiplierUntil then
		multiplier *= 2
	end
	return multiplier
end

function PlayerDataService.AddBankedCoins(player, amount)
	local data = dataByPlayer[player]
	if not data or typeof(amount) ~= "number" or amount <= 0 then
		return
	end
	data.BankedCoins = math.clamp(math.floor(data.BankedCoins + amount), 0, MAX_BANKED_COINS)
end

function PlayerDataService.GetBankedCoins(player)
	local data = dataByPlayer[player]
	return data and data.BankedCoins or 0
end

function PlayerDataService.TakeBankedCoins(player)
	local data = dataByPlayer[player]
	if not data then
		return 0
	end
	local amount = data.BankedCoins
	data.BankedCoins = 0
	return amount
end

function PlayerDataService.SetChaosImmune(player, duration)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	data.ChaosImmuneUntil = os.clock() + duration
	player:SetAttribute("ChaosImmuneEnds", Workspace:GetServerTimeNow() + duration)
end

function PlayerDataService.IsChaosImmune(player)
	local data = dataByPlayer[player]
	return data ~= nil and os.clock() < data.ChaosImmuneUntil
end

function PlayerDataService.SetRescueGrace(player, duration)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	data.RescueGraceUntil = os.clock() + duration
end

function PlayerDataService.IsInRescueGrace(player)
	local data = dataByPlayer[player]
	return data ~= nil and os.clock() < data.RescueGraceUntil
end

function PlayerDataService.HasInventorySpace(player)
	local data = dataByPlayer[player]
	return data ~= nil and #data.Inventory < MAX_INVENTORY
end

function PlayerDataService.AddInventoryItem(player, itemId)
	local data = dataByPlayer[player]
	if not data or #data.Inventory >= MAX_INVENTORY then
		return false
	end
	table.insert(data.Inventory, itemId)
	syncInventory(player, data)
	return true
end

function PlayerDataService.RemoveInventoryItem(player, itemId)
	local data = dataByPlayer[player]
	if not data then
		return false
	end
	local index = table.find(data.Inventory, itemId)
	if not index then
		return false
	end
	table.remove(data.Inventory, index)
	syncInventory(player, data)
	return true
end

function PlayerDataService.GetInventory(player)
	local data = dataByPlayer[player]
	if not data then
		return {}
	end
	return table.clone(data.Inventory)
end

function PlayerDataService.ClearInventory(player)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	table.clear(data.Inventory)
	syncInventory(player, data)
end

local function resetTemporaryState(player, data)
	data.CoinMultiplierUntil = 0
	data.ChaosImmuneUntil = 0
	data.RescueGraceUntil = 0
	data.LastBidTime = 0
	data.LastUseTime = 0
	player:SetAttribute("GoldRushEnds", 0)
	player:SetAttribute("ChaosImmuneEnds", 0)
	PlayerDataService.SetShield(player, false)
	PlayerDataService.ClearInventory(player)
end

function PlayerDataService.ResetForRound(player, startingCoins)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	resetTemporaryState(player, data)
	PlayerDataService.SetCoins(player, startingCoins)
	PlayerDataService.SetAlive(player, true)
end

function PlayerDataService.ResetAfterRound(player)
	local data = dataByPlayer[player]
	if not data then
		return
	end
	resetTemporaryState(player, data)
	PlayerDataService.SetAlive(player, false)
end

return PlayerDataService
