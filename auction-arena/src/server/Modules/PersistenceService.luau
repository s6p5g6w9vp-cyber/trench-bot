local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PlayerDataService = require(script.Parent:WaitForChild("PlayerDataService"))
local Remotes = ReplicatedStorage:WaitForChild("GameSystem"):WaitForChild("Remotes")

local PersistenceService = {}

local PLAYER_STORE_NAME = "AuctionArena_PlayerData_v1"
local ORDERED_STORE_NAME = "AuctionArena_GlobalWins_v1"
local KEY_PREFIX = "Player_"
local MAX_RETRIES = 3
local AUTOSAVE_INTERVAL = 120
local SHUTDOWN_TIMEOUT = 25

local playerStore = nil
local orderedStore = nil
local pendingSaves = 0
local initialized = false

local storesAvailable, storeError = pcall(function()
	playerStore = DataStoreService:GetDataStore(PLAYER_STORE_NAME)
	orderedStore = DataStoreService:GetOrderedDataStore(ORDERED_STORE_NAME)
end)
if not storesAvailable then
	warn("[AuctionArena] DataStores nicht verfügbar: " .. tostring(storeError))
end

local function getKey(userId)
	return KEY_PREFIX .. tostring(userId)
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
			task.wait(attempt * 2)
		end
	end
	return false, lastError
end

function PersistenceService.GetOrderedStore()
	if storesAvailable then
		return orderedStore
	end
	return nil
end

function PersistenceService.GetUserIdFromKey(key)
	if typeof(key) ~= "string" then
		return nil
	end
	return tonumber(string.match(key, "^" .. KEY_PREFIX .. "(%-?%d+)$"))
end

function PersistenceService.LoadPlayer(player)
	PlayerDataService.AddPlayer(player)
	if not storesAvailable then
		return
	end

	local ok, stored = withRetries(function()
		return playerStore:GetAsync(getKey(player.UserId))
	end)

	if player.Parent ~= Players then
		return
	end
	local data = PlayerDataService.Get(player)
	if not data then
		return
	end

	if not ok then
		warn(string.format("[AuctionArena] Laden fehlgeschlagen für %s: %s", player.Name, tostring(stored)))
		Remotes.Notify:FireClient(
			player,
			"⚠️ Deine Siege konnten nicht geladen werden – diese Sitzung wird nicht gespeichert.",
			"Warning"
		)
		return
	end

	local storedWins = 0
	if typeof(stored) == "table" and typeof(stored.Wins) == "number" then
		storedWins = stored.Wins
	end
	PlayerDataService.SetWins(player, storedWins + data.Wins)
	if typeof(stored) == "table" and typeof(stored.BankedCoins) == "number" and stored.BankedCoins > 0 then
		PlayerDataService.AddBankedCoins(player, stored.BankedCoins)
	end
	data.PersistenceLoaded = true
end

function PersistenceService.SavePlayer(player)
	local data = PlayerDataService.Get(player)
	if not storesAvailable or not data or not data.PersistenceLoaded or player.UserId <= 0 then
		return false
	end

	local wins = data.Wins
	local bankedCoins = data.BankedCoins
	local key = getKey(player.UserId)
	local playerName = player.Name
	pendingSaves += 1

	local ok, result = withRetries(function()
		return playerStore:UpdateAsync(key, function(oldRecord)
			local record = typeof(oldRecord) == "table" and oldRecord or {}
			local oldWins = typeof(record.Wins) == "number" and record.Wins or 0
			record.Wins = math.max(wins, oldWins)
			record.BankedCoins = bankedCoins
			record.Version = 1
			return record
		end)
	end)

	if ok and typeof(result) == "table" then
		local finalWins = typeof(result.Wins) == "number" and result.Wins or wins
		local orderedOk, orderedError = withRetries(function()
			orderedStore:SetAsync(key, finalWins)
		end)
		if not orderedOk then
			warn(string.format("[AuctionArena] Bestenliste-Update fehlgeschlagen für %s: %s", playerName, tostring(orderedError)))
		end
	elseif not ok then
		warn(string.format("[AuctionArena] Speichern fehlgeschlagen für %s: %s", playerName, tostring(result)))
	end

	pendingSaves -= 1
	return ok
end

function PersistenceService.Init()
	if initialized then
		return
	end
	initialized = true

	Players.PlayerAdded:Connect(function(player)
		PersistenceService.LoadPlayer(player)
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(PersistenceService.LoadPlayer, player)
	end

	task.spawn(function()
		while true do
			task.wait(AUTOSAVE_INTERVAL)
			for _, player in ipairs(Players:GetPlayers()) do
				task.spawn(PersistenceService.SavePlayer, player)
			end
		end
	end)

	game:BindToClose(function()
		for _, player in ipairs(Players:GetPlayers()) do
			task.spawn(PersistenceService.SavePlayer, player)
		end
		local startTime = os.clock()
		while pendingSaves > 0 and os.clock() - startTime < SHUTDOWN_TIMEOUT do
			task.wait(0.25)
		end
	end)
end

return PersistenceService
