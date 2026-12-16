-- Speichern/Laden mit Retries, Autosave und sauberem Shutdown.
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Config = require(game.ReplicatedStorage.Shared.Config)

local DataService = {}

local STORE_NAME = "SchleimFusion_v1"
local store = nil
local leaderStore = nil
pcall(function()
	store = DataStoreService:GetDataStore(STORE_NAME)
	leaderStore = DataStoreService:GetOrderedDataStore(STORE_NAME .. "_Leader")
end)

local sessions: { [Player]: any } = {}

local function defaultData()
	local slimes = {}
	for i = 1, Config.MaxTier do
		slimes[i] = 0
	end
	local golden, shadow = table.clone(slimes), table.clone(slimes)
	return {
		golden = golden,
		shadow = shadow,
		coins = 0,
		totalCoins = 0,
		rebirths = 0,
		slimes = slimes,
		bestTier = 1,
		upgrades = { Capacity = 0, Luck = 0, Speed = 0, AutoMerge = 0, Pet = 0 },
		daily = { last = 0, streak = 0 },
		codes = {},
		tutorial = { step = 1, count = 0 },
		lastOnline = 0,
		receipts = {},
		invited = {}, -- UserIds (als Text) von Freunden, die über eine Einladung kamen
		favoriteRewarded = false,
	}
end

-- Fehlende Felder bei älteren Spielständen ergänzen
local function reconcile(data, template)
	for k, v in template do
		if data[k] == nil then
			data[k] = v
		elseif type(v) == "table" and type(data[k]) == "table" then
			reconcile(data[k], v)
		end
	end
	return data
end

local function retry(fn)
	for attempt = 1, 4 do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn("[DataService] Versuch " .. attempt .. " fehlgeschlagen: " .. tostring(result))
		task.wait(attempt)
	end
	return false, nil
end

function DataService.load(player: Player)
	local data = defaultData()
	if store then
		local ok, saved = retry(function()
			return store:GetAsync("p_" .. player.UserId)
		end)
		if not ok then
			player:Kick("Spielstand konnte nicht geladen werden. Bitte erneut beitreten.")
			return nil
		end
		if type(saved) == "table" then
			data = reconcile(saved, defaultData())
		end
	end
	sessions[player] = data
	return data
end

function DataService.get(player: Player)
	return sessions[player]
end

function DataService.save(player: Player)
	local data = sessions[player]
	if not data or not store then
		return
	end
	data.lastOnline = os.time()
	retry(function()
		store:SetAsync("p_" .. player.UserId, data, { player.UserId })
	end)
	if leaderStore then
		pcall(function()
			leaderStore:SetAsync(tostring(player.UserId), math.floor(data.totalCoins))
		end)
	end
end

function DataService.release(player: Player)
	DataService.save(player)
	sessions[player] = nil
end

function DataService.topPlayers(count: number)
	if not leaderStore then
		return {}
	end
	local ok, pages = pcall(function()
		return leaderStore:GetSortedAsync(false, count)
	end)
	if not ok then
		return {}
	end
	return pages:GetCurrentPage()
end

function DataService.defaultData()
	return defaultData()
end

-- Autosave
task.spawn(function()
	while true do
		task.wait(120)
		for player in sessions do
			task.spawn(DataService.save, player)
		end
	end
end)

game:BindToClose(function()
	if RunService:IsStudio() and not store then
		return
	end
	local pending = 0
	for _, player in Players:GetPlayers() do
		pending += 1
		task.spawn(function()
			DataService.save(player)
			pending -= 1
		end)
	end
	local start = os.clock()
	while pending > 0 and os.clock() - start < 25 do
		task.wait(0.2)
	end
end)

return DataService
