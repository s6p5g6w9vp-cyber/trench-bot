-- Slime Fusion – Hauptlogik: Fangen, Fusionieren, Einkommen, Upgrades, Rebirth, Daily, Codes, Game Passes.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")
local CollectionService = game:GetService("CollectionService")
local AnalyticsService = game:GetService("AnalyticsService")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Util = require(ReplicatedStorage.Shared.Util)
local DataService = require(script.Parent.DataService)
local World = require(script.Parent.World)
local PvP = require(script.Parent.PvP)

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
local PetCatchRemote = remote("PetCatch") -- Server -> alle Clients: Haustier hat gefangen
local KnockRemote = remote("Knock") -- Server -> Client: du wurdest geschubst
local PushFxRemote = remote("PushFx") -- Server -> alle Clients: Schubs-Effekt
local HeistFxRemote = remote("HeistFx") -- Server -> alle Clients: Diebes-Fusion-Effekt
local FxRemote = remote("Fx") -- Server -> Client(s): Sound/Effekt (art, position?, farbe?)
local RevealRemote = remote("Reveal") -- Server -> Client: großer Fusions-Moment (stufe, neu?, anzahl)

-- Laufzeitdaten pro Spieler (nicht gespeichert)
type Session = {
	plot: any?,
	double: boolean,
	vip: boolean,
	lastAction: number,
	lastFullWarning: number,
	nextPetCatch: number,
	joinedAt: number,
	giftsClaimed: number,
	friendBoost: number,
}
local live: { [Player]: Session } = {}

local function notify(player: Player, text: string, color: Color3?)
	NotifyRemote:FireClient(player, text, color or Color3.fromRGB(255, 255, 255))
end

-- Gesamtmultiplikator inkl. Freunde-Bonus
local function totalMult(data: any, s: Session): number
	return Util.multiplier(data, s.double) * (1 + s.friendBoost)
end

-- Statistik im Creator Hub (Analytics → Funnels): wo hören neue Spieler auf?
local function logFunnel(player: Player, step: number, name: string)
	pcall(function()
		AnalyticsService:LogOnboardingFunnelStepEvent(player, step, name)
	end)
end

local function fx(player: Player?, kind: string, pos: Vector3?, color: Color3?)
	if player then
		FxRemote:FireClient(player, kind, pos, color)
	else
		FxRemote:FireAllClients(kind, pos, color)
	end
end

-- Tutorial: catch -> fuse -> upgrade -> Belohnung
local TUTORIAL_DONE = 4
local function tutorialEvent(player: Player, event: string)
	local data = DataService.get(player)
	if not data or data.tutorial.step >= TUTORIAL_DONE then
		return
	end
	local t = data.tutorial
	if t.step == 1 and event == "catch" then
		t.count += 1
		if t.count == 1 then
			logFunnel(player, 2, "First catch")
		end
		if t.count >= Config.Tutorial.catchGoal then
			t.step = 2
			logFunnel(player, 3, "Caught 3")
		end
	elseif t.step == 2 and event == "fuse" then
		t.step = 3
		logFunnel(player, 4, "First fuse")
	elseif t.step == 3 and event == "upgrade" then
		t.step = TUTORIAL_DONE
		logFunnel(player, 5, "First upgrade (done)")
		data.coins += Config.Tutorial.reward
		notify(player, "🎉 Tutorial done! +" .. Config.Tutorial.reward .. " coins. Now go steal some slimes! 🦹", Color3.fromRGB(255, 220, 80))
		fx(player, "Reward")
	end
end

local function pushState(player: Player)
	local data = DataService.get(player)
	local s = live[player]
	if not data or not s then
		return
	end
	local pvp = PvP.status(player)
	StateRemote:FireClient(player, {
		shieldLeft = pvp.shieldLeft,
		shieldCooldown = pvp.shieldCooldown,
		carrying = pvp.carrying,
		carryLeft = pvp.carryLeft,
		tutorialStep = data.tutorial.step,
		favoriteRewarded = data.favoriteRewarded,
		tutorialCount = data.tutorial.count,
		plotPosition = s.plot and s.plot.base.Position or nil,
		coins = data.coins,
		rebirths = data.rebirths,
		slimes = data.slimes,
		golden = data.golden,
		shadow = data.shadow,
		bestTier = data.bestTier,
		upgrades = data.upgrades,
		daily = data.daily,
		capacity = Util.capacity(data, s.vip),
		income = Util.totalIncome(data) * totalMult(data, s),
		multiplier = math.floor(totalMult(data, s) * 100 + 0.5) / 100,
		friendBoost = s.friendBoost,
		giftLeft = s.giftsClaimed >= Config.PlaytimeGifts.max and -1
			or math.max(0, math.ceil((s.giftsClaimed + 1) * Config.PlaytimeGifts.interval - (os.clock() - s.joinedAt))),
		serverTime = os.time(),
	})
	player:SetAttribute("PetTier", data.bestTier)
	local ls = player:FindFirstChild("leaderstats")
	if ls then
		local coinsValue = ls:FindFirstChild("Coins") :: StringValue?
		local rebValue = ls:FindFirstChild("Rebirths") :: IntValue?
		if coinsValue then
			coinsValue.Value = Util.format(data.coins)
		end
		if rebValue then
			rebValue.Value = data.rebirths
		end
	end
end

-- Grundstück: sichtbare Schleime abgleichen (die besten zuerst).
-- Nur Änderungen werden gebaut/entfernt, statt jedes Mal alles neu zu erzeugen -> weniger Netzwerk & Ruckler.
local function renderPlot(player: Player)
	local data = DataService.get(player)
	local s = live[player]
	if not data or not s or not s.plot then
		return
	end
	local plot = s.plot
	plot.visual = plot.visual or {}

	-- Gewünschte Anzahl pro Art (Stufe + Mutation), höchstens MaxVisibleSlimesPerPlot
	local wanted: { [string]: number } = {}
	local order: { { key: string, tier: number, mutation: string? } } = {}
	local shown = 0
	local groups = { { list = data.shadow, mutation = "shadow" }, { list = data.golden, mutation = "golden" }, { list = data.slimes } }
	for _, group in groups do
		for tier = Config.MaxTier, 1, -1 do
			local n = math.min(group.list[tier], Config.MaxVisibleSlimesPerPlot - shown)
			if n > 0 then
				local key = tier .. ":" .. (group.mutation or "")
				wanted[key] = n
				table.insert(order, { key = key, tier = tier, mutation = group.mutation })
				shown += n
			end
		end
	end

	-- Überzählige entfernen
	for key, parts in plot.visual do
		local keep = wanted[key] or 0
		while #parts > keep do
			table.remove(parts):Destroy()
		end
		if #parts == 0 then
			plot.visual[key] = nil
		end
	end
	-- Fehlende ergänzen
	local half = Config.PlotSize / 2 - 4
	for _, entry in order do
		local parts = plot.visual[entry.key] or {}
		plot.visual[entry.key] = parts
		while #parts < wanted[entry.key] do
			local slime = World.makeSlime(entry.tier, nil, entry.mutation)
			local x = math.random() * half * 2 - half
			local z = math.random() * half * 2 - half
			-- Mitte frei lassen (dort steht das Nest)
			if math.abs(x) < 6 and math.abs(z) < 6 then
				x += 8 * (x < 0 and -1 or 1)
			end
			slime.CFrame = plot.base.CFrame * CFrame.new(x, slime.Size.Y / 2 + 0.5, z)
			CollectionService:AddTag(slime, "Bouncy")
			slime.Parent = plot.slimes
			table.insert(parts, slime)
		end
	end
	plot.signText.Text = player.DisplayName .. "'s Slime Farm\n" .. Util.format(Util.totalIncome(data) * totalMult(data, s)) .. "/s"
end

local function addSlime(player: Player, tier: number): boolean
	local data = DataService.get(player)
	local s = live[player]
	if not data or not s then
		return false
	end
	if Util.totalSlimes(data) >= Util.capacity(data, s.vip) then
		return false
	end
	if tier > data.bestTier then
		data.bestTier = tier
		notify(player, "NEW DISCOVERY: " .. Config.Tiers[tier].name .. "!", Config.Tiers[tier].color)
		fx(player, "Discover")
	end
	-- Mutation würfeln (seltenste zuerst, Glück erhöht die Chance)
	local luckBoost = 1 + Util.luck(data, s.vip)
	if workspace:GetAttribute("EventKey") == "Golden" then
		luckBoost *= Config.Events.goldenMult
	end
	for i = #Config.Mutations, 1, -1 do
		local m = Config.Mutations[i]
		if math.random() < m.chance * luckBoost then
			data[m.key][tier] += 1
			fx(player, "Mutation")
			notify(player, "✨ MUTATION! " .. m.name .. " " .. Config.Tiers[tier].name .. " (x" .. m.mult .. ")", m.textColor)
			return true
		end
	end
	data.slimes[tier] += 1
	return true
end

-- Fusioniert alle Paare von unten nach oben (kaskadiert)
local function mergeAll(player: Player): (number, number, boolean)
	local data = DataService.get(player)
	if not data then
		return 0, 0, false
	end
	local merges, best, isNew = 0, 0, false
	for tier = 1, Config.MaxTier - 1 do
		local pairsCount = data.slimes[tier] // 2
		if pairsCount > 0 then
			data.slimes[tier] -= pairsCount * 2
			data.slimes[tier + 1] += pairsCount
			merges += pairsCount
			best = tier + 1
			if tier + 1 > data.bestTier then
				data.bestTier = tier + 1
				isNew = true
			end
		end
	end
	return merges, best, isNew
end

PvP.init({
	live = live,
	notify = notify,
	renderPlot = renderPlot,
	pushState = pushState,
	DataService = DataService,
	World = World,
	KnockRemote = KnockRemote,
	PushFxRemote = PushFxRemote,
	fx = fx,
	HeistFxRemote = HeistFxRemote,
})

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

local catchWild: (Player, BasePart) -> boolean

local function spawnWild(eventSlime: boolean?)
	local roll = math.random()
	local tier = roll < 0.03 and 3 or roll < 0.15 and 2 or 1
	local slime = World.makeSlime(tier, 3)
	-- Mitte frei lassen: dort steht die Fusionsmaschine
	local r = 20 + math.sqrt(math.random()) * (Config.FieldRadius - 26)
	local a = math.random() * math.pi * 2
	slime.CFrame = CFrame.new(math.cos(a) * r, 2.6, math.sin(a) * r)
	slime.CanTouch = true
	if eventSlime then
		slime:SetAttribute("EventSlime", true)
	end
	CollectionService:AddTag(slime, "Bouncy")
	slime.Parent = world.wild

	slime.Touched:Connect(function(hit)
		local player = Players:GetPlayerFromCharacter(hit.Parent)
		if player then
			catchWild(player, slime)
		end
	end)
end

-- Fangen per Berührung oder durch das Haustier. Gibt true zurück, wenn gefangen.
catchWild = function(player: Player, slime: BasePart): boolean
	if slime:GetAttribute("Taken") or not slime.Parent then
		return false
	end
	local data = DataService.get(player)
	local s = live[player]
	if not data or not s then
		return false
	end
	-- Wild-Stufe + Bonus vom eigenen Glück/Rebirth
	local tier = slime:GetAttribute("Tier") :: number
	local bonus = rollTier(Util.luck(data, s.vip), data.rebirths) - 1
	local finalTier = math.min(tier + bonus, Config.MaxTier)
	if not addSlime(player, finalTier) then
		if os.clock() - s.lastFullWarning > 2 then
			s.lastFullWarning = os.clock()
			notify(player, "Farm full! Fuse slimes or buy more space.", Color3.fromRGB(255, 120, 120))
		end
		return false
	end
	slime:SetAttribute("Taken", true)
	local wasEvent = slime:GetAttribute("EventSlime")
	fx(nil, "Catch", slime.Position, slime.Color)
	slime:Destroy()
	tutorialEvent(player, "catch")
	if data.upgrades.AutoMerge > 0 then
		local merges, best, isNew = mergeAll(player)
		if merges > 0 and isNew then
			RevealRemote:FireClient(player, best, true, merges)
		end
	end
	renderPlot(player)
	pushState(player)
	if not wasEvent then
		task.delay(Config.WildRespawnSeconds, spawnWild)
	end
	return true
end

for _ = 1, Config.WildSlimeCount do
	spawnWild()
end

------------------------------------------------------------------------
-- Server-Events (Slime Rain, Golden Hour) mit Countdown für alle
------------------------------------------------------------------------
local eventIndex = 0
local function startEvent(ev)
	workspace:SetAttribute("EventKey", ev.key)
	workspace:SetAttribute("EventEnds", workspace:GetServerTimeNow() + Config.Events.duration)
	for _, p in Players:GetPlayers() do
		notify(p, ev.name .. "! " .. ev.desc, Color3.fromRGB(255, 220, 80))
	end
	fx(nil, "Discover")
	if ev.key == "Rain" then
		task.spawn(function()
			for _ = 1, Config.Events.rainExtra do
				if workspace:GetAttribute("EventKey") ~= "Rain" then
					break
				end
				spawnWild(true)
				task.wait(Config.Events.duration / Config.Events.rainExtra * 0.8)
			end
		end)
	end
	task.wait(Config.Events.duration)
	workspace:SetAttribute("EventKey", nil)
	-- übrige Regen-Schleime verschwinden wieder
	for _, sl in world.wild:GetChildren() do
		if sl:GetAttribute("EventSlime") then
			sl:Destroy()
		end
	end
end
local function nextEvent()
	eventIndex = eventIndex % #Config.Events.list + 1
	return Config.Events.list[eventIndex]
end
task.spawn(function()
	local delay = Config.Events.firstDelay
	while true do
		local ev = Config.Events.list[eventIndex % #Config.Events.list + 1]
		workspace:SetAttribute("NextEventName", ev.name)
		workspace:SetAttribute("NextEventAt", workspace:GetServerTimeNow() + delay)
		local untilT = os.clock() + delay
		while os.clock() < untilT and not workspace:GetAttribute("ForceEvent") do
			task.wait(1)
		end
		workspace:SetAttribute("ForceEvent", nil)
		workspace:SetAttribute("NextEventAt", nil)
		startEvent(nextEvent())
		delay = Config.Events.interval
	end
end)

------------------------------------------------------------------------
-- Aktionen vom Client (alles serverseitig validiert)
------------------------------------------------------------------------
local actions = {}

function actions.Merge(player: Player)
	local merges, best, isNew = mergeAll(player)
	if merges > 0 then
		RevealRemote:FireClient(player, best, isNew, merges)
		tutorialEvent(player, "fuse")
		renderPlot(player)
	else
		notify(player, "You need 2 matching slimes.", Color3.fromRGB(255, 200, 120))
		fx(player, "Error")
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
		return notify(player, "Maxed out!", Color3.fromRGB(255, 200, 120))
	end
	local cost = Util.upgradeCost(key, level)
	if data.coins < cost then
		fx(player, "Error")
		return notify(player, "Not enough coins.", Color3.fromRGB(255, 120, 120))
	end
	data.coins -= cost
	data.upgrades[key] = level + 1
	fx(player, "Coin")
	tutorialEvent(player, "upgrade")
	if key == "Speed" and not PvP.status(player).carrying then
		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.WalkSpeed = u.start + data.upgrades.Speed * u.step
		end
	end
	if key == "Pet" then
		player:SetAttribute("PetLevel", data.upgrades.Pet)
		if data.upgrades.Pet == 1 then
			return notify(player, "🐾 Your slime pet now catches for you!", Color3.fromRGB(150, 255, 150))
		end
	end
	notify(player, u.label .. " bought!", Color3.fromRGB(150, 255, 150))
end

function actions.Rebirth(player: Player)
	local data = DataService.get(player)
	local cost = Util.rebirthCost(data.rebirths)
	if data.coins < cost then
		return notify(player, "Rebirth costs " .. Util.format(cost) .. " coins.", Color3.fromRGB(255, 120, 120))
	end
	local fresh = DataService.defaultData()
	data.coins = 0
	data.slimes = fresh.slimes
	data.golden = fresh.golden
	data.shadow = fresh.shadow
	data.upgrades.Capacity = 0
	data.upgrades.Luck = 0
	data.upgrades.Speed = 0
	-- Auto-Fusion und Haustier bleiben als Belohnung erhalten
	data.rebirths += 1
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.WalkSpeed = Config.Upgrades.Speed.start
	end
	renderPlot(player)
	fx(player, "Reward")
	notify(player, "REBIRTH! Income now x" .. Util.multiplier(data, false), Color3.fromRGB(255, 220, 80))
end

function actions.Daily(player: Player)
	local data = DataService.get(player)
	local now = os.time()
	local since = now - data.daily.last
	if since < Config.DailyCooldown then
		return notify(player, "Come back later!", Color3.fromRGB(255, 200, 120))
	end
	data.daily.streak = since > Config.DailyStreakReset and 1 or data.daily.streak + 1
	data.daily.last = now
	local rewards = Config.DailyRewards
	local reward = rewards[math.min(data.daily.streak, #rewards)] * (1 + data.rebirths)
	data.coins += reward
	data.totalCoins += reward
	fx(player, "Reward")
	notify(player, "Day " .. data.daily.streak .. ": +" .. Util.format(reward) .. " coins!", Color3.fromRGB(255, 220, 80))
end

function actions.Code(player: Player, code: any)
	local data = DataService.get(player)
	if type(code) ~= "string" or #code > 30 then
		return
	end
	code = string.upper(code)
	local reward = Config.Codes[code]
	if not reward then
		return notify(player, "Invalid code.", Color3.fromRGB(255, 120, 120))
	end
	if data.codes[code] then
		return notify(player, "Already redeemed.", Color3.fromRGB(255, 200, 120))
	end
	data.codes[code] = true
	data.coins += reward
	data.totalCoins += reward
	notify(player, "Code redeemed: +" .. Util.format(reward), Color3.fromRGB(150, 255, 150))
end

function actions.Push(player: Player)
	PvP.push(player)
end

function actions.Shield(player: Player)
	PvP.shield(player)
end

function actions.Gift(player: Player)
	local data = DataService.get(player)
	local s = live[player]
	local cfg = Config.PlaytimeGifts
	if s.giftsClaimed >= cfg.max then
		return notify(player, "No more gifts this visit. Come back later!", Color3.fromRGB(255, 200, 120))
	end
	if os.clock() - s.joinedAt < (s.giftsClaimed + 1) * cfg.interval then
		return notify(player, "Gift not ready yet!", Color3.fromRGB(255, 200, 120))
	end
	s.giftsClaimed += 1
	-- Jedes 3. Geschenk ist ein Schleim, sonst Münzen
	if s.giftsClaimed % 3 == 0 then
		local tier = math.max(1, data.bestTier - 1)
		if addSlime(player, tier) then
			renderPlot(player)
			fx(player, "Reward")
			return notify(player, "🎁 Gift: a " .. Config.Tiers[tier].name .. " slime!", Color3.fromRGB(255, 220, 80))
		end
	end
	local coins = math.max(cfg.minCoins * (1 + data.rebirths), Util.totalIncome(data) * totalMult(data, s) * cfg.incomeSeconds)
	data.coins += coins
	data.totalCoins += coins
	fx(player, "Reward")
	notify(player, "🎁 Gift: +" .. Util.format(coins) .. " coins!", Color3.fromRGB(255, 220, 80))
end

function actions.Favorited(player: Player)
	local data = DataService.get(player)
	if data.favoriteRewarded then
		return
	end
	data.favoriteRewarded = true
	local coins = Config.Social.favoriteCoins * (1 + data.rebirths)
	data.coins += coins
	data.totalCoins += coins
	fx(player, "Reward")
	notify(player, "⭐ Thanks for the favorite! +" .. Util.format(coins) .. " coins", Color3.fromRGB(255, 220, 80))
end

------------------------------------------------------------------------
-- 🛠 Test-Menü: nur in Studio oder für den Besitzer des Spiels
------------------------------------------------------------------------
local function isAdmin(player: Player): boolean
	if RunService:IsStudio() then
		return true
	end
	if game.CreatorType == Enum.CreatorType.User then
		return player.UserId == game.CreatorId
	end
	local ok, rank = pcall(player.GetRankInGroup, player, game.CreatorId)
	return ok and rank >= 254
end

local adminCommands = {}
function adminCommands.event()
	if not workspace:GetAttribute("EventKey") then
		workspace:SetAttribute("ForceEvent", true)
	end
end
function adminCommands.coins(player, data)
	local add = math.max(1e6, data.coins)
	data.coins += add
	notify(player, "🛠 +" .. Util.format(add) .. " coins")
end
function adminCommands.slime(player, data)
	local tier = math.min(data.bestTier + 1, Config.MaxTier)
	data.slimes[tier] += 1
	data.bestTier = math.max(data.bestTier, tier)
	notify(player, "🛠 +1 " .. Config.Tiers[tier].name)
end
function adminCommands.mutation(player, data)
	data.golden[data.bestTier] += 1
	data.shadow[data.bestTier] += 1
	notify(player, "🛠 +1 Gold & +1 Shadow " .. Config.Tiers[data.bestTier].name)
end
function adminCommands.gift(player, _data)
	local s = live[player]
	s.joinedAt = os.clock() - (s.giftsClaimed + 1) * Config.PlaytimeGifts.interval
	notify(player, "🛠 Gift ready")
end
function adminCommands.daily(player, data)
	data.daily.last = 0
	notify(player, "🛠 Daily reward ready")
end
function adminCommands.shield(player, _data)
	PvP.clearShield(player)
	notify(player, "🛠 Shield removed (you can be robbed now)")
end
function adminCommands.tutorial(player, data)
	data.tutorial = { step = 1, count = 0 }
	notify(player, "🛠 Tutorial restarted")
end
function adminCommands.offline(player, data)
	data.lastOnline = os.time() - 3600
	DataService.save(player)
	notify(player, "🛠 Rejoin now to test offline earnings (1h)")
end
function adminCommands.reset(player, data)
	local fresh = DataService.defaultData()
	for k in data do
		data[k] = nil
	end
	for k, v in fresh do
		data[k] = v
	end
	player:SetAttribute("PetLevel", 0)
	notify(player, "🛠 Progress reset")
end

function actions.Admin(player: Player, cmd: any)
	if not isAdmin(player) or type(cmd) ~= "string" or not adminCommands[cmd] then
		return
	end
	adminCommands[cmd](player, DataService.get(player))
	renderPlot(player)
end

function actions.BuyProduct(player: Player, key: any)
	for _, product in Config.Products do
		if product.key == key then
			if product.id > 0 then
				MarketplaceService:PromptProductPurchase(player, product.id)
			else
				notify(player, "Coming soon!", Color3.fromRGB(255, 200, 120))
			end
			return
		end
	end
end

function actions.BuyPass(player: Player, name: any)
	local id = Config.GamePasses[name]
	if type(id) == "number" and id > 0 then
		MarketplaceService:PromptGamePassPurchase(player, id)
	else
		notify(player, "Coming soon!", Color3.fromRGB(255, 200, 120))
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
	notify(player, "Thanks for your purchase! 💜", Color3.fromRGB(255, 150, 255))
	renderPlot(player)
	pushState(player)
end)

-- Developer Products: sicher verbuchen (jeder Kauf genau einmal, erst nach dem Speichern bestätigt)
MarketplaceService.ProcessReceipt = function(receipt)
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	local data = player and DataService.get(player)
	local s = player and live[player]
	if not player or not data or not s then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if data.receipts[receipt.PurchaseId] then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	local product
	for _, p in Config.Products do
		if p.id == receipt.ProductId then
			product = p
		end
	end
	if not product then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local coins = math.max(product.minCoins * (1 + data.rebirths), Util.totalIncome(data) * totalMult(data, s) * product.incomeSeconds)
	data.coins += coins
	data.totalCoins += coins
	data.receipts[receipt.PurchaseId] = true
	-- Alte Quittungen begrenzen
	local count = 0
	for _ in data.receipts do
		count += 1
	end
	if count > 50 then
		data.receipts = { [receipt.PurchaseId] = true }
	end
	DataService.save(player)
	fx(player, "Reward")
	notify(player, "💰 +" .. Util.format(coins) .. " coins! Thank you! 💜", Color3.fromRGB(255, 150, 255))
	pushState(player)
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

------------------------------------------------------------------------
-- Freunde-Bonus
------------------------------------------------------------------------
local function updateFriendBoosts()
	local list = Players:GetPlayers()
	for _, p in list do
		local s = live[p]
		if s then
			local friends = 0
			for _, other in list do
				if other ~= p then
					local ok, isFriend = pcall(p.IsFriendsWith, p, other.UserId)
					if ok and isFriend then
						friends += 1
					end
				end
			end
			local boost = math.min(friends * Config.FriendBoost.perFriend, Config.FriendBoost.max)
			if boost > s.friendBoost then
				notify(p, "👫 Friend bonus: +" .. math.floor(boost * 100) .. "% income!", Color3.fromRGB(150, 220, 255))
			end
			s.friendBoost = boost
		end
	end
end

------------------------------------------------------------------------
-- Spieler beitreten / verlassen
------------------------------------------------------------------------
local function onPlayerAdded(player: Player)
	local data = DataService.load(player)
	if not data then
		return
	end
	if not player.Parent then
		DataService.release(player)
		return
	end

	local s: Session = {
		plot = nil,
		double = ownsPass(player, Config.GamePasses.DoubleCoins),
		vip = ownsPass(player, Config.GamePasses.VIP),
		lastAction = 0,
		lastFullWarning = 0,
		nextPetCatch = 0,
		joinedAt = os.clock(),
		giftsClaimed = 0,
		friendBoost = 0,
	}
	logFunnel(player, 1, "Joined")
	player:SetAttribute("IsAdmin", isAdmin(player))

	-- 📨 Kam der Spieler über eine Einladung? Dann bekommen beide eine Belohnung
	local okJoin, joinData = pcall(player.GetJoinData, player)
	local refId = okJoin and joinData and joinData.ReferredByPlayerId
	if refId and refId ~= 0 and refId ~= player.UserId then
		local referrer = Players:GetPlayerByUserId(refId)
		local refData = referrer and DataService.get(referrer)
		local refSession = referrer and live[referrer]
		local key = tostring(player.UserId)
		if referrer and refData and refSession and not refData.invited[key] then
			refData.invited[key] = true
			local reward = math.max(Config.Social.inviteMinCoins * (1 + refData.rebirths), Util.totalIncome(refData) * totalMult(refData, refSession) * Config.Social.inviteIncomeSeconds)
			refData.coins += reward
			refData.totalCoins += reward
			fx(referrer, "Reward")
			notify(referrer, "📨 " .. player.DisplayName .. " joined from your invite! +" .. Util.format(reward) .. " coins", Color3.fromRGB(150, 220, 255))
			data.coins += Config.Social.inviteMinCoins
			task.delay(4, notify, player, "📨 Invited by " .. referrer.DisplayName .. "! +" .. Config.Social.inviteMinCoins .. " starter coins", Color3.fromRGB(150, 220, 255))
		end
	end
	player:SetAttribute("PetLevel", data.upgrades.Pet)
	live[player] = s

	for _, plot in world.plots do
		if not plot.owner then
			s.plot = plot
			break
		end
	end
	if not s.plot then
		s.plot = world.addPlot()
	end
	s.plot.owner = player
	s.plot.prompt = PvP.attachPrompt(s.plot.nest, player)
	PvP.onJoin(player)

	local ls = Instance.new("Folder")
	ls.Name = "leaderstats"
	local coins = Instance.new("StringValue")
	coins.Name = "Coins"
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
		local hum = player.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.WalkSpeed = Config.Upgrades.Speed.start + data.upgrades.Speed * Config.Upgrades.Speed.step
		end
		player.Character:PivotTo(s.plot.base.CFrame * CFrame.new(0, 5, -Config.PlotSize / 2 + 6))
	end

	-- 💤 Offline-Einnahmen
	if data.lastOnline > 0 then
		local away = math.min(os.time() - data.lastOnline, Config.Offline.maxHours * 3600)
		if away >= Config.Offline.minSeconds then
			local earned = Util.totalIncome(data) * Util.multiplier(data, s.double) * away * Config.Offline.rate
			if earned >= 1 then
				data.coins += earned
				data.totalCoins += earned
				task.delay(2, function()
					fx(player, "Reward")
					notify(player, "💤 While you were away you earned " .. Util.format(earned) .. " coins!", Color3.fromRGB(255, 220, 80))
				end)
			end
		end
	end
	task.spawn(updateFriendBoosts)

	renderPlot(player)
	pushState(player)
	if data.daily.last == 0 or os.time() - data.daily.last >= Config.DailyCooldown then
		task.delay(3, notify, player, "🎁 Your daily reward is ready!", Color3.fromRGB(255, 220, 80))
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, p in Players:GetPlayers() do
	task.spawn(onPlayerAdded, p)
end

Players.PlayerRemoving:Connect(function(player)
	PvP.onLeave(player)
	local s = live[player]
	if s and s.plot then
		if s.plot.prompt then
			s.plot.prompt:Destroy()
			s.plot.prompt = nil
		end
		if s.plot.bubble then
			s.plot.bubble:Destroy()
			s.plot.bubble = nil
		end
		s.plot.owner = nil
		s.plot.slimes:ClearAllChildren()
		s.plot.visual = nil
		s.plot.signText.Text = "Free Plot"
	end
	live[player] = nil
	DataService.release(player)
	task.defer(updateFriendBoosts)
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
				local gain = Util.totalIncome(data) * totalMult(data, s)
				data.coins += gain
				data.totalCoins += gain
				pushState(player)
				-- Schild-Blase über der Farm zeigen
				local plot = s.plot
				if plot then
					local shielded = PvP.isShielded(player)
					if shielded and not plot.bubble then
						local bubble = Instance.new("Part")
						bubble.Name = "Shield"
						bubble.Shape = Enum.PartType.Ball
						bubble.Size = Vector3.one * Config.PlotSize * 1.15
						bubble.CFrame = plot.base.CFrame
						bubble.Material = Enum.Material.ForceField
						bubble.Color = Color3.fromRGB(120, 200, 255)
						bubble.Anchored = true
						bubble.CanCollide = false
						bubble.CanQuery = false
						bubble.CanTouch = false
						bubble.Parent = plot.base
						plot.bubble = bubble
					elseif not shielded and plot.bubble then
						plot.bubble:Destroy()
						plot.bubble = nil
					end
				end
			end
		end
	end
end)

------------------------------------------------------------------------
-- Haustier: fängt den nächsten wilden Schleim im Radius
------------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(0.25)
		local now = os.clock()
		for player, s in live do
			local data = DataService.get(player)
			local level = data and data.upgrades.Pet or 0
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if level > 0 and root and now >= s.nextPetCatch then
				local radius = Util.petRadius(level)
				local best, bestDist = nil, radius
				for _, slime in world.wild:GetChildren() do
					local d = (slime.Position - root.Position).Magnitude
					if d < bestDist and not slime:GetAttribute("Taken") then
						best, bestDist = slime, d
					end
				end
				if best then
					local pos = best.Position
					if catchWild(player, best) then
						-- Client zeigt den Sprung des Haustiers zum gefangenen Schleim
						PetCatchRemote:FireAllClients(player, pos)
						s.nextPetCatch = now + Util.petInterval(level)
					else
						s.nextPetCatch = now + 1
					end
				end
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
		local lines = { "🏆 TOP COLLECTORS 🏆", "" }
		for rank, entry in top do
			local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, tonumber(entry.key))
			table.insert(lines, rank .. ". " .. (ok and name or "?") .. "  " .. Util.format(entry.value))
		end
		if #top == 0 then
			table.insert(lines, "No entries yet")
		end
		world.boardText.Text = table.concat(lines, "\n")
		task.wait(90)
	end
end)
