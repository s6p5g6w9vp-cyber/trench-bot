local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Modules = script.Parent
local ArenaService = require(Modules:WaitForChild("ArenaService"))
local EffectService = require(Modules:WaitForChild("EffectService"))
local AuctionService = require(Modules:WaitForChild("AuctionService"))

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local Config = GameSystem:WaitForChild("Config")
local Values = GameSystem:WaitForChild("Values")
local ItemCatalog = require(GameSystem:WaitForChild("ItemCatalog"))

local arena = Workspace:WaitForChild("Arena")
local coinFolder = Workspace:WaitForChild("ArenaCoins")

local BotService = {}

local BOT_NAMES = { "Max", "Lena", "Tom", "Mia", "Ben", "Emma", "Leo", "Lea", "Paul", "Nina", "Finn", "Lara" }
local BOT_COLORS = {
	Color3.fromRGB(0, 184, 255),
	Color3.fromRGB(255, 31, 180),
	Color3.fromRGB(91, 227, 122),
	Color3.fromRGB(255, 176, 46),
	Color3.fromRGB(160, 90, 255),
	Color3.fromRGB(255, 80, 80),
}
local SKIN_COLORS = {
	Color3.fromRGB(255, 216, 168),
	Color3.fromRGB(234, 184, 146),
	Color3.fromRGB(175, 120, 85),
	Color3.fromRGB(120, 80, 55),
}
local WALK_ANIMATION_ID = "rbxassetid://507777826"
local IDLE_ANIMATION_ID = "rbxassetid://507766666"
local BASE_WALK_SPEED = 15
local BASE_JUMP_POWER = 50
local THINK_INTERVAL = 0.4
local BID_INTERVAL = 1
local COIN_PICKUP_RADIUS = 5
local EDGE_MARGIN = 7
local RESCUE_GRACE_TIME = 2
local REMOVE_DELAY = 1.5
local SHIELD_NAME = "RescueShield"
local SHOCKWAVE_TRIGGER_DISTANCE = 13
local MAX_BOT_SHOCKWAVES = 1

local random = Random.new()
local bots = {}
local loopConnection = nil
local eliminatedCallback = nil
local nameCounter = 0

local function findNearbyHuman(bot, maxDistance)
	local rootPosition = bot.Root.Position
	for _, player in ipairs(Players:GetPlayers()) do
		if player:GetAttribute("Alive") == true then
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if root and (root.Position - rootPosition).Magnitude <= maxDistance then
				return root
			end
		end
	end
	return nil
end

local function getCenter()
	return arena:GetAttribute("Center")
end

local function horizontalDistance(a, b)
	return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

local function pickName()
	local used = {}
	for _, bot in ipairs(bots) do
		used[bot.BaseName] = true
	end
	local available = {}
	for _, name in ipairs(BOT_NAMES) do
		if not used[name] then
			table.insert(available, name)
		end
	end
	if #available == 0 then
		nameCounter += 1
		return "Bot" .. nameCounter
	end
	return available[random:NextInteger(1, #available)]
end

local function buildModel(displayName)
	local description = Instance.new("HumanoidDescription")
	local skin = SKIN_COLORS[random:NextInteger(1, #SKIN_COLORS)]
	local shirt = BOT_COLORS[random:NextInteger(1, #BOT_COLORS)]
	local pants = shirt:Lerp(Color3.new(0, 0, 0), 0.55)
	description.HeadColor = skin
	description.LeftArmColor = shirt
	description.RightArmColor = shirt
	description.TorsoColor = shirt
	description.LeftLegColor = pants
	description.RightLegColor = pants

	local ok, model = pcall(function()
		return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	end)
	if not ok or not model then
		warn("[AuctionArena] Bot konnte nicht erstellt werden: " .. tostring(model))
		return nil
	end

	model.Name = displayName
	local animate = model:FindFirstChild("Animate")
	if animate then
		animate:Destroy()
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root then
		model:Destroy()
		return nil
	end
	humanoid.DisplayName = displayName
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.Viewer
	humanoid.NameDisplayDistance = 80
	humanoid.WalkSpeed = BASE_WALK_SPEED
	humanoid.UseJumpPower = true
	humanoid.JumpPower = BASE_JUMP_POWER
	humanoid.BreakJointsOnDeath = false
	return model, humanoid, root
end

local function setupAnimations(bot)
	local animator = bot.Humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = bot.Humanoid
	end
	local walk = Instance.new("Animation")
	walk.AnimationId = WALK_ANIMATION_ID
	local idle = Instance.new("Animation")
	idle.AnimationId = IDLE_ANIMATION_ID

	local okWalk, walkTrack = pcall(function()
		return animator:LoadAnimation(walk)
	end)
	local okIdle, idleTrack = pcall(function()
		return animator:LoadAnimation(idle)
	end)
	if okWalk and walkTrack then
		walkTrack.Looped = true
		walkTrack.Priority = Enum.AnimationPriority.Movement
		bot.WalkTrack = walkTrack
	end
	if okIdle and idleTrack then
		idleTrack.Looped = true
		idleTrack.Priority = Enum.AnimationPriority.Idle
		idleTrack:Play()
		bot.IdleTrack = idleTrack
	end
end

local function updateAnimation(bot)
	local track = bot.WalkTrack
	if not track then
		return
	end
	local velocity = bot.Root.AssemblyLinearVelocity
	local moving = Vector2.new(velocity.X, velocity.Z).Magnitude > 1.5
	if moving and not track.IsPlaying then
		track:Play(0.15)
	elseif not moving and track.IsPlaying then
		track:Stop(0.2)
	end
	if track.IsPlaying then
		track:AdjustSpeed(math.clamp(bot.Humanoid.WalkSpeed / 16, 0.6, 2))
	end
end

local function getCoinMultiplier(bot)
	return os.clock() < bot.GoldRushUntil and 2 or 1
end

local function collectNearbyCoins(bot)
	local rootPosition = bot.Root.Position
	for _, coin in ipairs(coinFolder:GetChildren()) do
		if coin:IsA("BasePart") and (coin.Position - rootPosition).Magnitude <= COIN_PICKUP_RADIUS then
			local value = coin:GetAttribute("Value")
			if typeof(value) == "number" and value > 0 then
				bot.Coins += value * getCoinMultiplier(bot)
			end
			coin:Destroy()
		end
	end
end

local function chooseTarget(bot)
	local center = getCenter()
	local safeRadius = math.max(6, ArenaService.GetRadius() - EDGE_MARGIN)
	local rootPosition = bot.Root.Position

	if horizontalDistance(rootPosition, center) > safeRadius then
		return Vector3.new(center.X, rootPosition.Y, center.Z)
	end

	local bestCoin = nil
	local bestDistance = math.huge
	for _, coin in ipairs(coinFolder:GetChildren()) do
		if coin:IsA("BasePart") and horizontalDistance(coin.Position, center) <= safeRadius then
			local distance = (coin.Position - rootPosition).Magnitude
			if distance < bestDistance then
				bestDistance = distance
				bestCoin = coin
			end
		end
	end
	if bestCoin and bestDistance < 60 then
		return bestCoin.Position
	end

	if not bot.WanderTarget or horizontalDistance(rootPosition, bot.WanderTarget) < 4 then
		bot.WanderTarget = ArenaService.GetRandomArenaPosition(EDGE_MARGIN + 4)
	end
	return bot.WanderTarget
end

local function setTimedProperty(bot, propertyName, value, duration)
	bot.Tokens[propertyName] = (bot.Tokens[propertyName] or 0) + 1
	local token = bot.Tokens[propertyName]
	local humanoid = bot.Humanoid
	local original = propertyName == "WalkSpeed" and BASE_WALK_SPEED or BASE_JUMP_POWER
	humanoid[propertyName] = value
	task.delay(duration, function()
		if bot.Tokens[propertyName] == token and humanoid.Parent then
			humanoid[propertyName] = original
		end
	end)
end

local function applyWin(bot, entry, price)
	if not bot.Alive or bot.Coins < price then
		return false
	end

	local applied = false
	if entry.Category == "Chaos" then
		bot.ChaosImmuneUntil = os.clock() + (entry.Duration or 0) + 2
		applied = EffectService.TriggerChaos(entry, bot)
	elseif entry.Id == "SpeedBoost" then
		setTimedProperty(bot, "WalkSpeed", BASE_WALK_SPEED * 1.6, entry.Duration)
		applied = true
	elseif entry.Id == "SuperJump" then
		setTimedProperty(bot, "JumpPower", BASE_JUMP_POWER * 1.6, entry.Duration)
		applied = true
	elseif entry.Id == "RescueShield" then
		bot.Shield = true
		if not bot.Model:FindFirstChild(SHIELD_NAME) then
			local forceField = Instance.new("ForceField")
			forceField.Name = SHIELD_NAME
			forceField.Parent = bot.Model
		end
		applied = true
	elseif entry.Id == "GoldRush" then
		bot.GoldRushUntil = os.clock() + entry.Duration
		applied = true
	elseif entry.Id == "Shockwave" then
		bot.Shockwaves += 1
		applied = true
	end

	if applied then
		bot.Coins -= price
	end
	return applied
end

local function wantsToBid(bot, entry, minimumBid)
	if entry.Kind == "Usable" and (entry.Id ~= "Shockwave" or bot.Shockwaves >= MAX_BOT_SHOCKWAVES) then
		return false
	end
	if entry.Id == "RescueShield" and bot.Shield then
		return false
	end
	if minimumBid > bot.Coins or minimumBid > math.floor(bot.Coins * bot.Greed) then
		return false
	end
	return random:NextNumber() < 0.35
end

local function tryBid(bot)
	if not AuctionService.IsActive() then
		return
	end
	local entry = ItemCatalog.Get(Values.CurrentAuctionItem.Value)
	if not entry or AuctionService.GetHighestBidder() == bot then
		return
	end
	local minimumBid = AuctionService.GetMinimumBid()
	if wantsToBid(bot, entry, minimumBid) then
		AuctionService.HandleBotBid(bot, minimumBid)
	end
end

local function rescue(bot)
	bot.Shield = false
	local forceField = bot.Model:FindFirstChild(SHIELD_NAME)
	if forceField then
		forceField:Destroy()
	end
	bot.RescueGraceUntil = os.clock() + RESCUE_GRACE_TIME
	local position = ArenaService.GetRandomArenaPosition(8) + Vector3.new(0, 4, 0)
	bot.Root.AssemblyLinearVelocity = Vector3.zero
	bot.Model:PivotTo(CFrame.new(position))
end

local function eliminate(bot)
	if not bot.Alive then
		return
	end
	bot.Alive = false
	AuctionService.OnPlayerEliminated(bot)
	if eliminatedCallback then
		task.spawn(eliminatedCallback, bot)
	end
	local model = bot.Model
	task.delay(REMOVE_DELAY, function()
		if model.Parent then
			model:Destroy()
		end
	end)
end

local function checkFall(bot)
	local character = bot.Model
	if not character.Parent or bot.Humanoid.Health <= 0 then
		eliminate(bot)
		return
	end
	if bot.Root.Position.Y < Config.DeathHeight.Value then
		if os.clock() < bot.RescueGraceUntil then
			return
		end
		if bot.Shield then
			rescue(bot)
		else
			eliminate(bot)
		end
	end
end

local function step()
	local now = os.clock()
	for _, bot in ipairs(bots) do
		if bot.Alive then
			checkFall(bot)
		end
		if bot.Alive then
			collectNearbyCoins(bot)
			updateAnimation(bot)

			if now >= bot.NextThink then
				bot.NextThink = now + THINK_INTERVAL * random:NextNumber(0.8, 1.3)
				local victim = findNearbyHuman(bot, 30)
				if bot.Shockwaves > 0 and victim then
					local distance = (victim.Position - bot.Root.Position).Magnitude
					if distance <= SHOCKWAVE_TRIGGER_DISTANCE then
						bot.Shockwaves -= 1
						EffectService.BotShockwave(bot.Root)
					else
						bot.Humanoid:MoveTo(victim.Position)
					end
				else
					bot.Humanoid:MoveTo(chooseTarget(bot))
				end
				if random:NextNumber() < 0.04 then
					bot.Humanoid.Jump = true
				end
			end
			if now >= bot.NextBid then
				bot.NextBid = now + BID_INTERVAL * random:NextNumber(0.7, 1.4)
				tryBid(bot)
			end
		end
	end
end

function BotService.SetEliminatedCallback(callback)
	eliminatedCallback = callback
end

function BotService.Spawn(count, firstSpawnIndex, startingCoins)
	local spawned = 0
	for index = 1, count do
		local baseName = pickName()
		local displayName = "🤖 " .. baseName
		local model, humanoid, root = buildModel(displayName)
		if model then
			local bot = {
				IsBot = true,
				BaseName = baseName,
				Name = displayName,
				DisplayName = displayName,
				Model = model,
				Humanoid = humanoid,
				Root = root,
				Coins = startingCoins,
				Alive = true,
				Shield = false,
				Shockwaves = 0,
				Greed = random:NextNumber(0.35, 0.75),
				GoldRushUntil = 0,
				ChaosImmuneUntil = 0,
				RescueGraceUntil = 0,
				NextThink = 0,
				NextBid = os.clock() + random:NextNumber(1, 3),
				WanderTarget = nil,
				Tokens = {},
			}
			model:PivotTo(ArenaService.GetSpawnCFrame(firstSpawnIndex + index - 1) + Vector3.new(0, 3, 0))
			model.Parent = Workspace
			pcall(function()
				root:SetNetworkOwner(nil)
			end)
			setupAnimations(bot)
			table.insert(bots, bot)
			spawned += 1
		end
	end

	if spawned > 0 and not loopConnection then
		loopConnection = RunService.Heartbeat:Connect(step)
	end
	return spawned
end

function BotService.GetAliveBots()
	local alive = {}
	for _, bot in ipairs(bots) do
		if bot.Alive then
			table.insert(alive, bot)
		end
	end
	return alive
end

function BotService.GetAliveCount()
	return #BotService.GetAliveBots()
end

function BotService.GetKnockbackTargets()
	local targets = {}
	local now = os.clock()
	for _, bot in ipairs(bots) do
		if bot.Alive and bot.Root.Parent then
			table.insert(targets, { Root = bot.Root, Immune = now < bot.ChaosImmuneUntil })
		end
	end
	return targets
end

function BotService.Clear()
	if loopConnection then
		loopConnection:Disconnect()
		loopConnection = nil
	end
	for _, bot in ipairs(bots) do
		bot.Alive = false
		if bot.Model.Parent then
			bot.Model:Destroy()
		end
	end
	table.clear(bots)
end

AuctionService.SetBotWinHandler(applyWin)
EffectService.SetExtraTargetProvider(BotService.GetKnockbackTargets)

return BotService
