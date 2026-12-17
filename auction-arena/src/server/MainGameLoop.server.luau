local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Modules = ServerScriptService:WaitForChild("Modules")

local MapBuilder = require(Modules:WaitForChild("MapBuilder"))
MapBuilder.Build()

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local Remotes = GameSystem:WaitForChild("Remotes")
local Values = GameSystem:WaitForChild("Values")
local Config = GameSystem:WaitForChild("Config")
local ItemCatalog = require(GameSystem:WaitForChild("ItemCatalog"))

local PlayerDataService = require(Modules:WaitForChild("PlayerDataService"))
local ArenaService = require(Modules:WaitForChild("ArenaService"))
local EffectService = require(Modules:WaitForChild("EffectService"))
local AuctionService = require(Modules:WaitForChild("AuctionService"))
local PersistenceService = require(Modules:WaitForChild("PersistenceService"))
local LeaderboardService = require(Modules:WaitForChild("LeaderboardService"))
local MonetizationService = require(Modules:WaitForChild("MonetizationService"))
local BotService = require(Modules:WaitForChild("BotService"))

local deathZone = Workspace:WaitForChild("DeathZone")

local ROUND_END_DISPLAY_TIME = 6
local FIRST_AUCTION_DELAY = 6
local DEATH_CHECK_INTERVAL = 0.25
local RESCUE_GRACE_TIME = 2
local SERVER_TO_CLIENT_REMOTES = {
	"AuctionStarted",
	"AuctionUpdate",
	"AuctionEnded",
	"ChaosEvent",
	"Notify",
	"PlayerEliminated",
}

local random = Random.new()
local roundRunning = false
local roundId = 0

local function getConfig(name)
	return Config:WaitForChild(name).Value
end

local function getTotalAliveCount()
	return #PlayerDataService.GetAlivePlayers() + BotService.GetAliveCount()
end

local function botsEnabled()
	local setting = Config:FindFirstChild("BotsEnabled")
	return setting ~= nil and setting.Value == true
end

local function getRequiredHumans()
	if botsEnabled() then
		return 1
	end
	return getConfig("MinPlayers")
end

local function getEligiblePlayers()
	local eligible = {}
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if humanoid and root and humanoid.Health > 0 and PlayerDataService.Get(player) then
			table.insert(eligible, player)
		end
	end
	return eligible
end

local function eliminatePlayer(player, reason)
	if not roundRunning or not PlayerDataService.IsAlive(player) then
		return
	end

	if reason == "Fell" then
		if PlayerDataService.IsInRescueGrace(player) then
			return
		end
		if PlayerDataService.HasShield(player) then
			PlayerDataService.SetShield(player, false)
			EffectService.RemoveShieldVisual(player)
			PlayerDataService.SetRescueGrace(player, RESCUE_GRACE_TIME)
			ArenaService.TeleportToArenaRandom(player)
			Remotes.Notify:FireClient(player, "🛡️ Dein Rettungsschild hat dich gerettet!", "Success")
			return
		end
	end

	PlayerDataService.SetAlive(player, false)
	EffectService.ResetPlayer(player)
	AuctionService.OnPlayerEliminated(player)

	local aliveCount = getTotalAliveCount()
	Values.AlivePlayers.Value = aliveCount
	Remotes.PlayerEliminated:FireAllClients(player.DisplayName, aliveCount)

	if reason == "Fell" then
		ArenaService.TeleportToLobby(player)
	end
	if player.Parent == Players then
		Remotes.Notify:FireClient(player, "💀 Du bist ausgeschieden!", "Error")
	end
end

local function onCharacterAdded(player, character)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid then
		return
	end
	humanoid.Died:Connect(function()
		eliminatePlayer(player, "Died")
	end)
end

local function onPlayerAdded(player)
	PlayerDataService.AddPlayer(player)
	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end
end

local function onPlayerRemoving(player)
	eliminatePlayer(player, "Left")
	task.spawn(PersistenceService.SavePlayer, player)
	EffectService.RemovePlayer(player)
	PlayerDataService.RemovePlayer(player)
end

for _, remoteName in ipairs(SERVER_TO_CLIENT_REMOTES) do
	Remotes:WaitForChild(remoteName).OnServerEvent:Connect(function() end)
end

Remotes:WaitForChild("PlaceBid").OnServerEvent:Connect(function(player, amount)
	if not roundRunning then
		return
	end
	local success, message = AuctionService.HandleBid(player, amount)
	if not success and message then
		Remotes.Notify:FireClient(player, message, "Error")
	end
end)

Remotes:WaitForChild("UseItem").OnServerEvent:Connect(function(player, itemId)
	if not roundRunning then
		return
	end
	local success, message = EffectService.TryUseItem(player, itemId)
	if not success and message then
		Remotes.Notify:FireClient(player, message, "Error")
	end
end)

deathZone.Touched:Connect(function(hit)
	local character = hit:FindFirstAncestorOfClass("Model")
	if not character then
		return
	end
	local player = Players:GetPlayerFromCharacter(character)
	if player then
		eliminatePlayer(player, "Fell")
	end
end)

task.spawn(function()
	while true do
		task.wait(DEATH_CHECK_INTERVAL)
		if roundRunning then
			local deathHeight = getConfig("DeathHeight")
			for _, player in ipairs(PlayerDataService.GetAlivePlayers()) do
				local character = player.Character
				local root = character and character:FindFirstChild("HumanoidRootPart")
				if not root then
					eliminatePlayer(player, "Died")
				elseif root.Position.Y < deathHeight then
					eliminatePlayer(player, "Fell")
				end
			end
		end
	end
end)

local function startCoinSpawner(currentRoundId)
	task.spawn(function()
		while roundRunning and roundId == currentRoundId do
			task.wait(math.max(0.2, getConfig("CoinSpawnInterval")))
			if roundRunning and roundId == currentRoundId then
				ArenaService.SpawnRandomCoin()
			end
		end
	end)
end

local function startRandomAuction()
	local category = random:NextNumber() < ItemCatalog.ChaosChance and "Chaos" or "Item"
	local entry = ItemCatalog.PickRandom(category, random)
	AuctionService.Start(entry, getConfig("AuctionDuration"))
end

local function runWaiting()
	Values.GameState.Value = "Waiting"
	Values.Timer.Value = 0
	while true do
		local count = #getEligiblePlayers()
		local required = getRequiredHumans()
		if count >= required then
			return
		end
		ArenaService.SetStatusText(string.format("Warte auf Spieler... (%d/%d)", count, required))
		task.wait(1)
	end
end

local function runIntermission()
	Values.GameState.Value = "Intermission"
	for timeLeft = getConfig("IntermissionTime"), 1, -1 do
		if #getEligiblePlayers() < getRequiredHumans() then
			return false
		end
		Values.Timer.Value = timeLeft
		ArenaService.SetStatusText(string.format("Nächste Runde in %d s", timeLeft))
		task.wait(1)
	end
	return true
end

local function startRound()
	roundId += 1
	EffectService.CleanupRound()
	AuctionService.Cancel()
	BotService.Clear()
	ArenaService.ResetArena()

	local participants = getEligiblePlayers()
	for i = #participants, 2, -1 do
		local j = random:NextInteger(1, i)
		participants[i], participants[j] = participants[j], participants[i]
	end

	local startingCoins = getConfig("StartingCoins")
	for index, player in ipairs(participants) do
		local bonusCoins = MonetizationService.GetStartingBonus(player)
		local bankedCoins = PlayerDataService.TakeBankedCoins(player)
		PlayerDataService.ResetForRound(player, startingCoins + bonusCoins + bankedCoins)
		ArenaService.TeleportToArena(player, index)
		if bonusCoins > 0 or bankedCoins > 0 then
			Remotes.Notify:FireClient(
				player,
				string.format("💰 Bonus: +%d Münzen zum Start!", bonusCoins + bankedCoins),
				"Success"
			)
		end
	end

	local botCount = 0
	if botsEnabled() and #participants > 0 then
		local fillTo = math.max(getConfig("MinPlayers"), getConfig("BotFillTo"))
		botCount = BotService.Spawn(math.max(0, fillTo - #participants), #participants + 1, startingCoins)
	end
	local totalParticipants = #participants + botCount

	roundRunning = true
	Values.RoundNumber.Value += 1
	Values.AlivePlayers.Value = totalParticipants
	Values.GameState.Value = "InRound"
	Remotes.Notify:FireAllClients(
		string.format("⚔️ Runde %d startet! Sammle Münzen und überlebe!", Values.RoundNumber.Value),
		"Info"
	)
	if botCount > 0 then
		Remotes.Notify:FireAllClients(string.format("🤖 %d Bots spielen mit!", botCount), "Info")
	end
	startCoinSpawner(roundId)
	return totalParticipants
end

local ARENA_TRIGGER = { DisplayName = "🌪️ Die Arena" }
local SUDDEN_DEATH_SHRINK = 0.88

local function triggerArenaChaos()
	local entry = ItemCatalog.PickRandom("Chaos", random)
	for _ = 1, 4 do
		if entry and entry.Id ~= "ShrinkArena" then
			break
		end
		entry = ItemCatalog.PickRandom("Chaos", random)
	end
	if entry and entry.Id ~= "ShrinkArena" then
		EffectService.TriggerChaos(entry, ARENA_TRIGGER)
	end
end

local SUDDEN_DEATH_MIN_RADIUS = 22

local function suddenDeathShrink()
	if ArenaService.GetRadius() <= SUDDEN_DEATH_MIN_RADIUS then
		return
	end
	local newRadius = math.max(SUDDEN_DEATH_MIN_RADIUS, ArenaService.GetRadius() * SUDDEN_DEATH_SHRINK)
	ArenaService.SetRadius(newRadius, 3)
	Remotes.Notify:FireAllClients("⚠️ SUDDEN DEATH – die Arena schrumpft!", "Warning")
end

local function runRound(startCount)
	local timeLeft = getConfig("MaxRoundTime")
	local elapsed = 0
	local nextArenaChaosIn = getConfig("AutoChaosInterval") + 5
	local nextShrinkAt = getConfig("SuddenDeathStart")
	local nextAuctionIn = math.min(FIRST_AUCTION_DELAY, getConfig("AuctionInterval"))
	Values.Timer.Value = timeLeft
	Values.NextAuctionIn.Value = nextAuctionIn

	while timeLeft > 0 do
		task.wait(1)
		timeLeft -= 1
		elapsed += 1
		Values.Timer.Value = timeLeft

		nextArenaChaosIn -= 1
		if nextArenaChaosIn <= 0 then
			nextArenaChaosIn = getConfig("AutoChaosInterval")
			triggerArenaChaos()
		end
		if elapsed >= nextShrinkAt then
			nextShrinkAt = elapsed + getConfig("SuddenDeathInterval")
			suddenDeathShrink()
		end

		local humansAlive = #PlayerDataService.GetAlivePlayers()
		local aliveCount = humansAlive + BotService.GetAliveCount()
		Values.AlivePlayers.Value = aliveCount
		if humansAlive == 0 or (startCount >= 2 and aliveCount <= 1) then
			break
		end

		nextAuctionIn -= 1
		if nextAuctionIn <= 0 then
			if not AuctionService.IsActive() then
				startRandomAuction()
				nextAuctionIn = getConfig("AuctionInterval")
			else
				nextAuctionIn = 1
			end
		end
		Values.NextAuctionIn.Value = AuctionService.IsActive() and 0 or nextAuctionIn

		ArenaService.SetStatusText(string.format("Runde %d • %d am Leben • %d s", Values.RoundNumber.Value, aliveCount, timeLeft))
	end
end

local function endRound()
	roundRunning = false
	roundId += 1
	AuctionService.Cancel()

	local survivors = PlayerDataService.GetAlivePlayers()
	for _, bot in ipairs(BotService.GetAliveBots()) do
		table.insert(survivors, bot)
	end

	local function isBot(participant)
		return typeof(participant) == "table" and participant.IsBot == true
	end

	local function getCoins(participant)
		if isBot(participant) then
			return participant.Coins
		end
		return PlayerDataService.GetCoins(participant)
	end

	local winners = {}
	if #survivors == 1 then
		winners = survivors
	elseif #survivors > 1 then
		local bestCoins = -1
		for _, participant in ipairs(survivors) do
			local coins = getCoins(participant)
			if coins > bestCoins then
				bestCoins = coins
				winners = { participant }
			elseif coins == bestCoins then
				table.insert(winners, participant)
			end
		end
	end

	local winnerNames = {}
	for _, winner in ipairs(winners) do
		table.insert(winnerNames, winner.DisplayName)
		if not isBot(winner) then
			PlayerDataService.AddWin(winner)
			Remotes.Notify:FireClient(winner, "🏆 Du hast die Runde gewonnen!", "Success")
		end
	end

	Values.LastWinner.Value = table.concat(winnerNames, ", ")
	Values.GameState.Value = "RoundEnd"
	Values.NextAuctionIn.Value = 0

	local message
	if #winnerNames > 0 then
		message = string.format("🏆 %s gewinnt Runde %d!", Values.LastWinner.Value, Values.RoundNumber.Value)
	else
		message = "💀 Niemand hat überlebt!"
	end
	Remotes.Notify:FireAllClients(message, "Info")
	ArenaService.SetStatusText(message)

	EffectService.CleanupRound()
	BotService.Clear()
	ArenaService.ClearCoins()
	for _, player in ipairs(Players:GetPlayers()) do
		if PlayerDataService.IsAlive(player) then
			ArenaService.TeleportToLobby(player)
		end
		PlayerDataService.ResetAfterRound(player)
	end
	ArenaService.ResetArena()
	Values.AlivePlayers.Value = 0

	for timeLeft = ROUND_END_DISPLAY_TIME, 1, -1 do
		Values.Timer.Value = timeLeft
		task.wait(1)
	end
end

BotService.SetEliminatedCallback(function(bot)
	if not roundRunning then
		return
	end
	local aliveCount = getTotalAliveCount()
	Values.AlivePlayers.Value = aliveCount
	Remotes.PlayerEliminated:FireAllClients(bot.DisplayName, aliveCount)
end)

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

PersistenceService.Init()
LeaderboardService.Init()
MonetizationService.Init()
ArenaService.ResetArena()
AuctionService.Cancel()

while true do
	runWaiting()
	if runIntermission() then
		local participantCount = startRound()
		if participantCount > 0 then
			runRound(participantCount)
		end
		endRound()
	end
end
