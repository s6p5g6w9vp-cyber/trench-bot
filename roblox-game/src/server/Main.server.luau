-- Hauptlogik: Fangen, Fusionieren, Einkommen, Upgrades, Rebirth, Daily, Codes, Game Passes.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")
local CollectionService = game:GetService("CollectionService")

local Config = require(ReplicatedStorage.Shared.Config)
local Util = require(ReplicatedStorage.Shared.Util)
local DataService = require(script.Parent.DataService)
local World = require(script.Parent.World)

local world = World.build()

-- Remotes
local remotes = Instance.new("Folder")
remotes.Name = "Remotes"
remotes.Parent = ReplicatedStorage
local function remote(name: string): RemoteEvent
	local r = Instance.new("RemoteEvent")
	r.Name = name
	r.Parent = remotes
	return r
end
local StateRemote = remote("State") -- Server -> Client: kompletter Zustand
local NotifyRemote = remote("Notify") -- Server -> Client: Meldung
local ActionRemote = remote("Action") -- Client -> Server: Aktion

-- Laufzeitdaten pro Spieler (nicht gespeichert)
type Session = { plot: any?, double: boolean, vip: boolean, lastAction: number }
local live: { [Player]: Session } = {}

local function notify(player: Player, text: string, color: Color3?)
	NotifyRemote:FireClient(player, text, color or Color3.fromRGB(255, 255, 255))
end

local function pushState(player: Player)
	local data = DataService.get(player)
	local s = live[player]
	if not data or not s then
		return
	end
	StateRemote:FireClient(player, {
		coins = data.coins,
		rebirths = data.rebirths,
		slimes = data.slimes,
		bestTier = data.bestTier,
		upgrades = data.upgrades,
		daily = data.daily,
		capacity = Util.capacity(data, s.vip),
		income = Util.baseIncome(data.slimes) * Util.multiplier(data, s.double),
		multiplier = Util.multiplier(data, s.double),
		serverTime = os.time(),
	})
	local ls = player:FindFirstChild("leaderstats")
	if ls then
		local coinsValue = ls:FindFirstChild("Münzen") :: StringValue?
		local rebValue = ls:FindFirstChild("Rebirths") :: IntValue?
		if coinsValue then
			coinsValue.Value = Util.format(data.coins)
		end
		if rebValue then
			rebValue.Value = data.rebirths
		end
	end
end

-- Grundstück: sichtbare Schleime neu aufbauen (die besten zuerst)
local function renderPlot(player: Player)
	local data = DataService.get(player)
	local s = live[player]
	if not data or not s or not s.plot then
		return
	end
	local plot = s.plot
	plot.slimes:ClearAllChildren()
	local shown = 0
	local half = Config.PlotSize / 2 - 4
	for tier = Config.MaxTier, 1, -1 do
		for _ = 1, data.slimes[tier] do
			if shown >= Config.MaxVisibleSlimesPerPlot then
				break
			end
			shown += 1
			local slime = World.makeSlime(tier)
			local x = math.random() * half * 2 - half
			local z = math.random() * half * 2 - half
			slime.CFrame = plot.base.CFrame * CFrame.new(x, slime.Size.Y / 2 + 0.5, z)
			CollectionService:AddTag(slime, "Bouncy")
			slime.Parent = plot.slimes
		end
	end
	plot.signText.Text = player.DisplayName .. "s Schleimfarm\n" .. Util.format(Util.baseIncome(data.slimes) * Util.multiplier(data, s.double)) .. "/s"
end

local function addSlime(player: Player, tier: number): boolean
	local data = DataService.get(player)
	local s = live[player]
	if not data or not s then
		return false
	end
	if Util.slimeCount(data.slimes) >= Util.capacity(data, s.vip) then
		return false
	end
	data.slimes[tier] += 1
	if tier > data.bestTier then
		data.bestTier = tier
		notify(player, "NEU ENTDECKT: " .. Config.Tiers[tier].name .. "!", Config.Tiers[tier].color)
	end
	return true
end

-- Fusioniert alle Paare von unten nach oben (kaskadiert)
local function mergeAll(player: Player): number
	local data = DataService.get(player)
	if not data then
		return 0
	end
	local merges = 0
	for tier = 1, Config.MaxTier - 1 do
		local pairsCount = data.slimes[tier] // 2
		if pairsCount > 0 then
			data.slimes[tier] -= pairsCount * 2
			data.slimes[tier + 1] += pairsCount
			merges += pairsCount
			if tier + 1 > data.bestTier then
				data.bestTier = tier + 1
				notify(player, "NEU ENTDECKT: " .. Config.Tiers[tier + 1].name .. "!", Config.Tiers[tier + 1].color)
			end
		end
	end
	return merges
end

------------------------------------------------------------------------
-- Wilde Schleime
------------------------------------------------------------------------
local function rollTier(luck: number, rebirths: number): number
	-- Grundstufe steigt mit Rebirths, Glück würfelt Bonus-Stufen
	local tier = math.min(1 + rebirths // 3, Config.MaxTier)
	local chance = 0.08 + luck * 0.5
	while tier < Config.MaxTier and math.random() < chance do
		tier += 1
		chance *= 0.5
	end
	return tier
end

local function spawnWild()
	local roll = math.random()
	local tier = roll < 0.03 and 3 or roll < 0.15 and 2 or 1
	local slime = World.makeSlime(tier, 3)
	local r = math.sqrt(math.random()) * (Config.FieldRadius - 6)
	local a = math.random() * math.pi * 2
	slime.CFrame = CFrame.new(math.cos(a) * r, 2.6, math.sin(a) * r)
	slime.CanTouch = true
	CollectionService:AddTag(slime, "Bouncy")
	slime.Parent = world.wild

	local taken = false
	slime.Touched:Connect(function(hit)
		if taken then
			return
		end
		local player = Players:GetPlayerFromCharacter(hit.Parent)
		if not player then
			return
		end
		local data = DataService.get(player)
		local s = live[player]
		if not data or not s then
			return
		end
		-- Wild-Stufe + Bonus vom eigenen Glück/Rebirth
		local bonus = rollTier(Util.luck(data, s.vip), data.rebirths) - 1
		local finalTier = math.min(tier + bonus, Config.MaxTier)
		if not addSlime(player, finalTier) then
			if os.clock() - s.lastAction > 2 then
				s.lastAction = os.clock()
				notify(player, "Farm voll! Fusioniere oder kaufe mehr Platz.", Color3.fromRGB(255, 120, 120))
			end
			return
		end
		taken = true
		slime:Destroy()
		local d = DataService.get(player)
		if d.upgrades.AutoMerge > 0 then
			mergeAll(player)
		end
		renderPlot(player)
		pushState(player)
		task.delay(Config.WildRespawnSeconds, spawnWild)
	end)
end

for _ = 1, Config.WildSlimeCount do
	spawnWild()
end

------------------------------------------------------------------------
-- Aktionen vom Client (alles serverseitig validiert)
------------------------------------------------------------------------
local actions = {}

function actions.Merge(player: Player)
	local merges = mergeAll(player)
	if merges > 0 then
		notify(player, merges .. "x fusioniert!", Color3.fromRGB(150, 255, 150))
		renderPlot(player)
	else
		notify(player, "Du brauchst 2 gleiche Schleime.", Color3.fromRGB(255, 200, 120))
	end
end

function actions.Upgrade(player: Player, key: any)
	local data = DataService.get(player)
	if type(key) ~= "string" or not Config.Upgrades[key] then
		return
	end
	local u = Config.Upgrades[key]
	local level = data.upgrades[key]
	if level >= u.max then
		return notify(player, "Maximal!", Color3.fromRGB(255, 200, 120))
	end
	local cost = Util.upgradeCost(key, level)
	if data.coins < cost then
		return notify(player, "Nicht genug Münzen.", Color3.fromRGB(255, 120, 120))
	end
	data.coins -= cost
	data.upgrades[key] = level + 1
	if key == "Speed" then
		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.WalkSpeed = u.start + data.upgrades.Speed * u.step
		end
	end
	notify(player, u.label .. " gekauft!", Color3.fromRGB(150, 255, 150))
end

function actions.Rebirth(player: Player)
	local data = DataService.get(player)
	local cost = Util.rebirthCost(data.rebirths)
	if data.coins < cost then
		return notify(player, "Rebirth kostet " .. Util.format(cost) .. " Münzen.", Color3.fromRGB(255, 120, 120))
	end
	local fresh = DataService.defaultData()
	data.coins = 0
	data.slimes = fresh.slimes
	data.upgrades.Capacity = 0
	data.upgrades.Luck = 0
	data.upgrades.Speed = 0
	-- AutoMerge bleibt als Belohnung erhalten
	data.rebirths += 1
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.WalkSpeed = Config.Upgrades.Speed.start
	end
	renderPlot(player)
	notify(player, "REBIRTH! Einkommen jetzt x" .. Util.multiplier(data, false), Color3.fromRGB(255, 220, 80))
end

function actions.Daily(player: Player)
	local data = DataService.get(player)
	local now = os.time()
	local since = now - data.daily.last
	if since < Config.DailyCooldown then
		return notify(player, "Komm später wieder!", Color3.fromRGB(255, 200, 120))
	end
	data.daily.streak = since > Config.DailyStreakReset and 1 or data.daily.streak + 1
	data.daily.last = now
	local rewards = Config.DailyRewards
	local reward = rewards[math.min(data.daily.streak, #rewards)] * (1 + data.rebirths)
	data.coins += reward
	data.totalCoins += reward
	notify(player, "Tag " .. data.daily.streak .. ": +" .. Util.format(reward) .. " Münzen!", Color3.fromRGB(255, 220, 80))
end

function actions.Code(player: Player, code: any)
	local data = DataService.get(player)
	if type(code) ~= "string" or #code > 30 then
		return
	end
	code = string.upper(code)
	local reward = Config.Codes[code]
	if not reward then
		return notify(player, "Ungültiger Code.", Color3.fromRGB(255, 120, 120))
	end
	if data.codes[code] then
		return notify(player, "Schon eingelöst.", Color3.fromRGB(255, 200, 120))
	end
	data.codes[code] = true
	data.coins += reward
	data.totalCoins += reward
	notify(player, "Code eingelöst: +" .. Util.format(reward), Color3.fromRGB(150, 255, 150))
end

function actions.BuyPass(player: Player, name: any)
	local id = Config.GamePasses[name]
	if type(id) == "number" and id > 0 then
		MarketplaceService:PromptGamePassPurchase(player, id)
	else
		notify(player, "Bald verfügbar!", Color3.fromRGB(255, 200, 120))
	end
end

ActionRemote.OnServerEvent:Connect(function(player, action, arg)
	local s = live[player]
	if not s or type(action) ~= "string" or not actions[action] or not DataService.get(player) then
		return
	end
	-- Spam-Schutz
	if os.clock() - s.lastAction < 0.15 then
		return
	end
	s.lastAction = os.clock()
	actions[action](player, arg)
	pushState(player)
end)

------------------------------------------------------------------------
-- Game Passes
------------------------------------------------------------------------
local function ownsPass(player: Player, id: number): boolean
	if id <= 0 then
		return false
	end
	local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, id)
	return ok and owns
end

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, id, purchased)
	local s = live[player]
	if not purchased or not s then
		return
	end
	if id == Config.GamePasses.DoubleCoins then
		s.double = true
	elseif id == Config.GamePasses.VIP then
		s.vip = true
	end
	notify(player, "Danke für deinen Kauf! 💜", Color3.fromRGB(255, 150, 255))
	renderPlot(player)
	pushState(player)
end)

------------------------------------------------------------------------
-- Spieler beitreten / verlassen
------------------------------------------------------------------------
local function onPlayerAdded(player: Player)
	local data = DataService.load(player)
	if not data or not player.Parent then
		return
	end

	local s: Session = {
		plot = nil,
		double = ownsPass(player, Config.GamePasses.DoubleCoins),
		vip = ownsPass(player, Config.GamePasses.VIP),
		lastAction = 0,
	}
	live[player] = s

	for _, plot in world.plots do
		if not plot.owner then
			plot.owner = player
			s.plot = plot
			break
		end
	end

	local ls = Instance.new("Folder")
	ls.Name = "leaderstats"
	local coins = Instance.new("StringValue")
	coins.Name = "Münzen"
	coins.Parent = ls
	local reb = Instance.new("IntValue")
	reb.Name = "Rebirths"
	reb.Parent = ls
	ls.Parent = player

	player.CharacterAdded:Connect(function(char)
		local hum = char:WaitForChild("Humanoid") :: Humanoid
		hum.WalkSpeed = Config.Upgrades.Speed.start + data.upgrades.Speed * Config.Upgrades.Speed.step
		if s.plot then
			task.wait()
			char:PivotTo(s.plot.base.CFrame * CFrame.new(0, 5, -Config.PlotSize / 2 + 6))
		end
	end)
	if player.Character then
		task.spawn(function()
			local hum = player.Character:FindFirstChildOfClass("Humanoid")
			if hum then
				hum.WalkSpeed = Config.Upgrades.Speed.start + data.upgrades.Speed * Config.Upgrades.Speed.step
			end
		end)
	end

	renderPlot(player)
	pushState(player)
	if data.daily.last == 0 or os.time() - data.daily.last >= Config.DailyCooldown then
		task.delay(3, notify, player, "🎁 Deine tägliche Belohnung wartet!", Color3.fromRGB(255, 220, 80))
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, p in Players:GetPlayers() do
	task.spawn(onPlayerAdded, p)
end

Players.PlayerRemoving:Connect(function(player)
	local s = live[player]
	if s and s.plot then
		s.plot.owner = nil
		s.plot.slimes:ClearAllChildren()
		s.plot.signText.Text = "Freies Grundstück"
	end
	live[player] = nil
	DataService.release(player)
end)

------------------------------------------------------------------------
-- Einkommen jede Sekunde
------------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(1)
		for player, s in live do
			local data = DataService.get(player)
			if data then
				local gain = Util.baseIncome(data.slimes) * Util.multiplier(data, s.double)
				data.coins += gain
				data.totalCoins += gain
				pushState(player)
			end
		end
	end
end)

------------------------------------------------------------------------
-- Globale Bestenliste
------------------------------------------------------------------------
task.spawn(function()
	while true do
		local top = DataService.topPlayers(10)
		local lines = { "🏆 TOP SAMMLER 🏆", "" }
		for rank, entry in top do
			local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, tonumber(entry.key))
			table.insert(lines, rank .. ". " .. (ok and name or "?") .. "  " .. Util.format(entry.value))
		end
		if #top == 0 then
			table.insert(lines, "Noch keine Einträge")
		end
		world.boardText.Text = table.concat(lines, "\n")
		task.wait(90)
	end
end)
