-- Speichern/Laden mit Sitzungssperre, Retries, Autosave und sauberem Shutdown.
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

-- Sitzungssperre: Ein Spielstand gehört immer nur einem Server.
-- Verhindert Datenverlust, wenn jemand schnell den Server wechselt
-- (der neue Server wartet, bis der alte fertig gespeichert hat).
local LOCK_TIMEOUT = 90 -- Sekunden: so alte Sperren gelten als verwaist (Server abgestürzt)
local offline: { [Player]: boolean } = {} -- Studio ohne API-Zugriff: spielen ohne Speichern

local function key(player: Player): string
	return "p_" .. player.UserId
end

function DataService.load(player: Player)
	if not store then
		sessions[player] = defaultData()
		offline[player] = true
		return sessions[player]
	end
	local loaded = nil
	for attempt = 1, 8 do
		local blocked = false
		local ok, err = pcall(function()
			store:UpdateAsync(key(player), function(old)
				if type(old) == "table" and old.lock and old.lock.job ~= game.JobId
					and os.time() - (old.lock.t or 0) < LOCK_TIMEOUT and attempt < 8 then
					blocked = true
					return nil -- nicht schreiben, anderer Server speichert noch
				end
				local data = type(old) == "table" and reconcile(old, defaultData()) or defaultData()
				data.lock = { job = game.JobId, t = os.time() }
				loaded = data
				return data
			end)
		end)
		if ok and not blocked and loaded then
			break
		end
		if not ok then
			warn("[DataService] Laden fehlgeschlagen: " .. tostring(err))
			if RunService:IsStudio() then
				-- Meist: "Enable Studio Access to API Services" ist aus -> trotzdem testen können
				warn("[DataService] Studio ohne API-Zugriff: Es wird NICHT gespeichert.")
				loaded = defaultData()
				offline[player] = true
				break
			end
		end
		loaded = nil
		task.wait(blocked and 3 or attempt)
	end
	if not loaded then
		player:Kick("Could not load your data. Please rejoin in a moment.")
		return nil
	end
	if not player.Parent then
		-- Spieler ist schon wieder weg: Sperre freigeben
		sessions[player] = loaded
		DataService.release(player)
		return nil
	end
	sessions[player] = loaded
	return loaded
end

function DataService.get(player: Player)
	return sessions[player]
end

local function write(player: Player, releasing: boolean)
	local data = sessions[player]
	if not data or not store or offline[player] then
		return
	end
	data.lastOnline = os.time()
	data.lock = (not releasing) and { job = game.JobId, t = os.time() } or nil
	for attempt = 1, 4 do
		local ok, err = pcall(function()
			store:UpdateAsync(key(player), function(old)
				-- Nie den Stand eines anderen Servers überschreiben, der die Sperre übernommen hat
				if type(old) == "table" and old.lock and old.lock.job ~= game.JobId then
					return nil
				end
				return data
			end, { player.UserId })
		end)
		if ok then
			break
		end
		warn("[DataService] Speichern fehlgeschlagen (" .. attempt .. "): " .. tostring(err))
		task.wait(attempt)
	end
	if leaderStore then
		pcall(function()
			leaderStore:SetAsync(tostring(player.UserId), math.floor(data.totalCoins))
		end)
	end
end

function DataService.save(player: Player)
	write(player, false)
end

function DataService.release(player: Player)
	if sessions[player] then
		write(player, true)
	end
	sessions[player] = nil
	offline[player] = nil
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
			DataService.release(player)
			pending -= 1
		end)
	end
	local start = os.clock()
	while pending > 0 and os.clock() - start < 25 do
		task.wait(0.2)
	end
end)

return DataService
