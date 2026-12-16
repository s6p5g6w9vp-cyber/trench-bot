-- Paranormal Janitors – Hauptskript (Server): baut die Welt, verbindet alle Module,
-- steuert die Runden (Lobby -> Einsatz 6 Min. -> Auswertung -> Reset) und prüft alle Aktionen.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local MarketplaceService = game:GetService("MarketplaceService")

local Config = require(ReplicatedStorage.Shared.Config)
local DataService = require(script.Parent.DataService)
local World = require(script.Parent.World)
local Tasks = require(script.Parent.Tasks)
local Crew = require(script.Parent.Crew)
local Ghost = require(script.Parent.Ghost)

------------------------------------------------------------------------
-- Remotes
------------------------------------------------------------------------
local remotes = Instance.new("Folder")
remotes.Name = "Remotes"
remotes.Parent = ReplicatedStorage
local function remote(name: string): RemoteEvent
	local r = Instance.new("RemoteEvent")
	r.Name = name
	r.Parent = remotes
	return r
end
local ActionRemote = remote("Action") -- Client -> Server
local NotifyRemote = remote("Notify") -- Server -> Client: Meldung (text, farbe)
local FxRemote = remote("Fx") -- Server -> Client: Effekt (art, position?)
local ResultsRemote = remote("Results") -- Server -> Client: Auswertung am Rundenende

local function notify(player: Player, msg: string, color: Color3?)
	NotifyRemote:FireClient(player, msg, color or Color3.new(1, 1, 1))
end
local function notifyAll(msg: string, color: Color3?)
	NotifyRemote:FireAllClients(msg, color or Color3.new(1, 1, 1))
end
local function fx(player: Player?, kind: string, pos: Vector3?)
	if player then
		FxRemote:FireClient(player, kind, pos)
	else
		FxRemote:FireAllClients(kind, pos)
	end
end

------------------------------------------------------------------------
-- Welt + Module
------------------------------------------------------------------------
World.sfx = function(kind: string, pos: Vector3?)
	fx(nil, kind, pos)
end
World.build()
local context = { notify = notify, notifyAll = notifyAll, fx = fx }
context.crew = Crew
context.tasks = Tasks
Tasks.init(World, context)
Crew.init(World, context)
Ghost.init(World, context)

------------------------------------------------------------------------
-- Runden-Zustand (für alle Clients als Attribute an ReplicatedStorage)
------------------------------------------------------------------------
local state = "Lobby"
local roundEnds = 0
local startRequested = false
local departRequested = false

local function setState(s: string, endsAt: number?)
	state = s
	ReplicatedStorage:SetAttribute("RoundState", s)
	ReplicatedStorage:SetAttribute("RoundEnds", endsAt or 0)
	if s == "Lobby" then
		World.startPrompt.ActionText = "Start shift"
		World.startLabel.Text = "▶ START"
		World.startPrompt.Enabled = true
	elseif s == "Playing" then
		World.startPrompt.ActionText = "Leave (all in van)"
		World.startLabel.Text = "🚐 LEAVE"
		World.startPrompt.Enabled = true
	else
		World.startPrompt.Enabled = false
	end
end

World.startPrompt.Triggered:Connect(function(player)
	if state == "Lobby" then
		startRequested = true
	elseif state == "Playing" then
		if Crew.allInVan() then
			departRequested = true
		else
			notify(player, "🚐 Everyone has to be at the van before you can leave!", Color3.fromRGB(255, 200, 120))
		end
	end
end)

------------------------------------------------------------------------
-- Aktionen vom Client (alles serverseitig geprüft)
------------------------------------------------------------------------
local actions = {}
local lastAction: { [Player]: number } = {}

function actions.TakeTool(player: Player, name: any)
	Crew.takeTool(player, name)
end
function actions.Buy(player: Player, key: any)
	Crew.buy(player, key)
end
function actions.Mop(player: Player, target: any)
	if state == "Playing" then
		Tasks.mop(player, target)
	end
end
function actions.Vacuum(player: Player, aim: any)
	if state == "Playing" then
		Tasks.vacuum(player, aim)
	end
end
function actions.Flash(player: Player, on: any)
	Crew.setFlashlight(player, on)
end
function actions.FlashAim(player: Player, dir: any)
	Crew.setAim(player, dir)
end
function actions.Drop(player: Player)
	Tasks.drop(player)
end

function actions.BuyPass(player: Player)
	local id = Config.GamePasses.DoubleCash
	if id > 0 then
		MarketplaceService:PromptGamePassPurchase(player, id)
	else
		notify(player, "Coming soon!", Color3.fromRGB(255, 200, 120))
	end
end
function actions.BuyProduct(player: Player, key: any)
	for _, p in Config.Products do
		if p.key == key then
			if p.id > 0 then
				MarketplaceService:PromptProductPurchase(player, p.id)
			else
				notify(player, "Coming soon!", Color3.fromRGB(255, 200, 120))
			end
		end
	end
end

function actions.TutorialDone(player: Player)
	local data = DataService.get(player)
	if data and not data.tutorial then
		data.tutorial = true
		player:SetAttribute("TutorialDone", true)
	end
end

-- Test-Menü (nur in Studio, für den Ersteller oder Gruppen-Admins)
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
local adminCommands = {
	start = function()
		if state == "Lobby" then
			startRequested = true
		end
	end,
	finish = function()
		if state == "Playing" then
			Tasks.debugCompleteAll()
		end
	end,
	time = function()
		if state == "Playing" then
			roundEnds = workspace:GetServerTimeNow() + 20
			ReplicatedStorage:SetAttribute("RoundEnds", roundEnds)
		end
	end,
	cash = function(player)
		Crew.addCash(player, 1000)
	end,
	fear = function(player)
		Crew.freeze(player)
	end,
	power = function()
		World.setPower(false)
		fx(nil, "PowerOut")
	end,
	ghost = function(player)
		Ghost.debugNear(player)
	end,
	tutorial = function(player)
		local data = DataService.get(player)
		if data then
			data.tutorial = false
			player:SetAttribute("TutorialDone", false)
		end
	end,
	reset = function(player)
		local data = DataService.get(player)
		if data then
			data.cash = 0
			for k in data.upgrades do
				data.upgrades[k] = 0
			end
			Crew.syncData(player)
			Crew.applySpeed(player)
		end
	end,
}
function actions.Admin(player: Player, cmd: any)
	if type(cmd) == "string" and adminCommands[cmd] and isAdmin(player) then
		adminCommands[cmd](player)
		notify(player, "🛠 " .. cmd, Color3.fromRGB(200, 200, 255))
	end
end

-- Aktionen, die oft kommen dürfen (gedrückt halten / zielen)
local frequent = { Vacuum = true, FlashAim = true, Mop = true, TakeTool = true }

ActionRemote.OnServerEvent:Connect(function(player, action, arg)
	if type(action) ~= "string" or not actions[action] then
		return
	end
	if not frequent[action] then
		local now = os.clock()
		if now - (lastAction[player] or 0) < 0.2 then
			return
		end
		lastAction[player] = now
	end
	actions[action](player, arg)
end)

------------------------------------------------------------------------
-- Spieler
------------------------------------------------------------------------
-- Robux-Käufe (Geld-Pakete). Doppelte Gutschrift wird über data.receipts verhindert.
MarketplaceService.ProcessReceipt = function(info)
	local player = Players:GetPlayerByUserId(info.PlayerId)
	local data = player and DataService.get(player)
	if not player or not data then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local key = tostring(info.PurchaseId)
	if data.receipts[key] then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	for _, p in Config.Products do
		if p.id > 0 and p.id == info.ProductId then
			Crew.addCash(player, p.cash)
			data.receipts[key] = os.time()
			-- alte Belege begrenzen
			local n = 0
			for _ in data.receipts do
				n += 1
			end
			if n > 50 then
				for k, t in data.receipts do
					if os.time() - t > 86400 * 30 then
						data.receipts[k] = nil
					end
				end
			end
			local ok = pcall(DataService.save, player)
			if not ok then
				return Enum.ProductPurchaseDecision.NotProcessedYet
			end
			notify(player, "💵 +$" .. p.cash .. " – thank you!", Color3.fromRGB(130, 255, 150))
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end
	end
	return Enum.ProductPurchaseDecision.NotProcessedYet
end

local function onJoin(p: Player)
	if isAdmin(p) then
		p:SetAttribute("IsAdmin", true)
	end
	Crew.onJoin(p)
end
Players.PlayerAdded:Connect(onJoin)
for _, p in Players:GetPlayers() do
	task.spawn(onJoin, p)
end
Players.PlayerRemoving:Connect(function(p)
	lastAction[p] = nil
	Crew.onLeave(p)
end)

------------------------------------------------------------------------
-- Regelmäßige Checks: Angst, Rettung per Taschenlampe, Abgaben
------------------------------------------------------------------------
task.spawn(function()
	local last = os.clock()
	while true do
		task.wait(0.2)
		local now = os.clock()
		local dt = now - last
		last = now
		Crew.fearTick(dt, state == "Playing")
		Crew.flashRescueTick(dt)
		if state == "Playing" then
			Tasks.checkDeliveries()
		end
	end
end)

------------------------------------------------------------------------
-- Bezahlung + Auswertung
------------------------------------------------------------------------
local function payout(reason: string, timeUsed: number, timeLeft: number)
	local done, totalTasks = Tasks.totals()
	local clean = Tasks.cleanliness()
	local team = done * Config.Pay.perTask + math.floor(clean * Config.Pay.perCleanPercent)
	local full = clean >= 100
	if full then
		team += Config.Pay.fullBonus + math.floor(timeLeft * Config.Pay.timeBonusPerSecond)
	end
	for _, player in Players:GetPlayers() do
		local personalTasks = Tasks.personal[player] or 0
		local personal = personalTasks * Config.Pay.personalPerTask + (Crew.bonus[player] or 0)
		local friend = Crew.friendBonus(player)
		local mult = (1 + friend) * (player:GetAttribute("DoubleCash") and 2 or 1)
		local earned = math.floor((team + personal) * mult)
		Crew.addCash(player, earned)
		local data = DataService.get(player)
		if data then
			data.rounds += 1
			data.bestClean = math.max(data.bestClean, clean)
		end
		Crew.funnel(player, 5, "Finished a shift")
		ResultsRemote:FireClient(player, {
			reason = reason,
			timeUsed = math.floor(timeUsed),
			clean = clean,
			done = done,
			total = totalTasks,
			byKind = Tasks.byKind(),
			personalTasks = personalTasks,
			team = team,
			personal = personal,
			friendBonus = math.floor(friend * 100),
			double = player:GetAttribute("DoubleCash") == true,
			earned = earned,
			cash = data and math.floor(data.cash) or 0,
		})
		task.spawn(DataService.save, player)
	end
end

------------------------------------------------------------------------
-- Runden-Schleife
------------------------------------------------------------------------
task.spawn(function()
	while true do
		-- LOBBY: am Van ausrüsten, START drücken (oder automatisch nach Ablauf)
		Tasks.clear()
		Ghost.stop()
		World.resetHouse()
		startRequested = false
		local lobbyEnds = workspace:GetServerTimeNow() + Config.LobbyTime
		setState("Lobby", lobbyEnds)
		while true do
			task.wait(0.25)
			if #Players:GetPlayers() == 0 then
				lobbyEnds = workspace:GetServerTimeNow() + Config.LobbyTime
				ReplicatedStorage:SetAttribute("RoundEnds", lobbyEnds)
			elseif startRequested or workspace:GetServerTimeNow() >= lobbyEnds then
				break
			end
		end

		-- EINSATZ
		World.resetHouse()
		local scale = math.min(1 + (#Players:GetPlayers() - 1) * Config.PlayerScaling.perPlayer, Config.PlayerScaling.max)
		Tasks.spawnAll(scale)
		departRequested = false
		local started = workspace:GetServerTimeNow()
		roundEnds = started + Config.RoundTime
		setState("Playing", roundEnds)
		for _, p in Players:GetPlayers() do
			Crew.funnel(p, 3, "Started a shift")
		end
		notifyAll("🧹 Shift started! Clean the haunted house before time runs out. Watch out for the ghost...", Color3.fromRGB(150, 255, 170))
		fx(nil, "RoundStart")
		-- Geist kommt erst nach einer Weile, damit man in Ruhe anfangen kann
		task.delay(Config.Ghost.startDelay, function()
			if state == "Playing" then
				Ghost.start()
			end
		end)
		local reason = "time"
		local warned = false
		while true do
			task.wait(0.5)
			local now = workspace:GetServerTimeNow()
			if #Players:GetPlayers() == 0 then
				reason = "empty"
				break
			end
			if now >= roundEnds then
				reason = "time"
				break
			end
			if Tasks.cleanliness() >= 100 then
				if not warned then
					warned = true
					notifyAll("✨ 100% clean! Everyone back to the van to finish the job!", Color3.fromRGB(120, 255, 160))
				end
				if Crew.allInVan() then
					reason = "clean"
					break
				end
			end
			if departRequested then
				reason = "left"
				break
			end
		end

		-- AUSWERTUNG
		local now = workspace:GetServerTimeNow()
		Ghost.stop()
		setState("Results", now + Config.ResultsTime)
		payout(reason, now - started, math.max(0, roundEnds - now))
		Crew.resetAll()
		task.wait(Config.ResultsTime)
	end
end)
