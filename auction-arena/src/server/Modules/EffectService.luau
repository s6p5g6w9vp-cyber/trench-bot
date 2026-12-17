local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Modules = script.Parent
local PlayerDataService = require(Modules:WaitForChild("PlayerDataService"))
local ArenaService = require(Modules:WaitForChild("ArenaService"))

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local Remotes = GameSystem:WaitForChild("Remotes")
local Config = GameSystem:WaitForChild("Config")
local ItemCatalog = require(GameSystem:WaitForChild("ItemCatalog"))

local EffectService = {}

local ORIGINAL_GRAVITY = Workspace.Gravity
local USE_COOLDOWN = 0.5
local KNOCKBACK_NAME = "AA_Knockback"
local SHIELD_NAME = "RescueShield"
local BOOSTED_PROPERTIES = { "WalkSpeed", "JumpPower", "JumpHeight" }
local VERTICAL_CYLINDER = CFrame.Angles(0, 0, math.rad(90))

local random = Random.new()
local roundToken = 0
local gravityToken = 0
local statTokenCounter = 0
local statTokens = {}
local extraTargetProvider = nil

local function getExtraTargets()
	if not extraTargetProvider then
		return {}
	end
	local ok, targets = pcall(extraTargetProvider)
	if ok and typeof(targets) == "table" then
		return targets
	end
	return {}
end

local function getCharacterParts(player)
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or humanoid.Health <= 0 then
		return nil
	end
	return character, humanoid, root
end

local function notify(player, text, kind)
	Remotes.Notify:FireClient(player, text, kind)
end

local function randomHorizontalDirection()
	local angle = random:NextNumber() * math.pi * 2
	return Vector3.new(math.cos(angle), 0, math.sin(angle))
end

local function applyVelocity(root, velocity, duration)
	local attachment = Instance.new("Attachment")
	attachment.Name = KNOCKBACK_NAME
	attachment.Parent = root

	local linearVelocity = Instance.new("LinearVelocity")
	linearVelocity.Name = KNOCKBACK_NAME
	linearVelocity.Attachment0 = attachment
	linearVelocity.RelativeTo = Enum.ActuatorRelativeTo.World
	linearVelocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	linearVelocity.MaxForce = 10000000
	linearVelocity.VectorVelocity = velocity
	linearVelocity.Parent = root

	Debris:AddItem(linearVelocity, duration)
	Debris:AddItem(attachment, duration)
end

local function knockbackArea(center, radius, horizontalSpeed, verticalSpeed, excludedPlayer, respectImmunity, excludedRoot)
	for _, player in ipairs(PlayerDataService.GetAlivePlayers()) do
		local skip = player == excludedPlayer or (respectImmunity and PlayerDataService.IsChaosImmune(player))
		if not skip then
			local _, _, root = getCharacterParts(player)
			if root then
				local offset = root.Position - center
				if offset.Magnitude <= radius then
					local flat = Vector3.new(offset.X, 0, offset.Z)
					local direction = flat.Magnitude > 0.1 and flat.Unit or randomHorizontalDirection()
					applyVelocity(root, direction * horizontalSpeed + Vector3.new(0, verticalSpeed, 0), 0.2)
				end
			end
		end
	end
	for _, target in ipairs(getExtraTargets()) do
		if target.Root ~= excludedRoot and not (respectImmunity and target.Immune) then
			local offset = target.Root.Position - center
			if offset.Magnitude <= radius then
				local flat = Vector3.new(offset.X, 0, offset.Z)
				local direction = flat.Magnitude > 0.1 and flat.Unit or randomHorizontalDirection()
				applyVelocity(target.Root, direction * horizontalSpeed + Vector3.new(0, verticalSpeed, 0), 0.2)
			end
		end
	end
end

local function createPulse(position, color, targetDiameter, duration)
	local pulse = Instance.new("Part")
	pulse.Name = "Pulse"
	pulse.Shape = Enum.PartType.Ball
	pulse.Size = Vector3.new(2, 2, 2)
	pulse.Material = Enum.Material.Neon
	pulse.Color = color
	pulse.Transparency = 0.3
	pulse.Anchored = true
	pulse.CanCollide = false
	pulse.CanQuery = false
	pulse.CanTouch = false
	pulse.CastShadow = false
	pulse.CFrame = CFrame.new(position)
	pulse.Parent = ArenaService.GetEffectsFolder()

	local tween = TweenService:Create(
		pulse,
		TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = Vector3.new(targetDiameter, targetDiameter, targetDiameter), Transparency = 1 }
	)
	tween:Play()
	Debris:AddItem(pulse, duration + 0.1)
end

local function setTimedStat(player, humanoid, propertyName, multiplier, duration)
	local baseAttribute = "AA_Base" .. propertyName
	local baseValue = humanoid:GetAttribute(baseAttribute)
	if baseValue == nil then
		baseValue = humanoid[propertyName]
		humanoid:SetAttribute(baseAttribute, baseValue)
	end
	humanoid[propertyName] = baseValue * multiplier

	local tokens = statTokens[player]
	if not tokens then
		tokens = {}
		statTokens[player] = tokens
	end
	statTokenCounter += 1
	local token = statTokenCounter
	tokens[propertyName] = token

	task.delay(duration, function()
		local currentTokens = statTokens[player]
		if currentTokens and currentTokens[propertyName] == token and humanoid.Parent then
			humanoid[propertyName] = baseValue
			humanoid:SetAttribute(baseAttribute, nil)
		end
	end)
end

local function restoreStats(player)
	statTokens[player] = nil
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	for _, propertyName in ipairs(BOOSTED_PROPERTIES) do
		local baseAttribute = "AA_Base" .. propertyName
		local baseValue = humanoid:GetAttribute(baseAttribute)
		if baseValue ~= nil then
			humanoid[propertyName] = baseValue
			humanoid:SetAttribute(baseAttribute, nil)
		end
	end
end

function EffectService.AddShieldVisual(player)
	local character = player.Character
	if not character or character:FindFirstChild(SHIELD_NAME) then
		return
	end
	local forceField = Instance.new("ForceField")
	forceField.Name = SHIELD_NAME
	forceField.Visible = true
	forceField.Parent = character
end

function EffectService.RemoveShieldVisual(player)
	local character = player.Character
	if not character then
		return
	end
	local forceField = character:FindFirstChild(SHIELD_NAME)
	if forceField then
		forceField:Destroy()
	end
end

local instantHandlers = {
	SpeedBoost = function(player, entry)
		local _, humanoid = getCharacterParts(player)
		if not humanoid then
			return false
		end
		setTimedStat(player, humanoid, "WalkSpeed", 1.6, entry.Duration)
		return true
	end,

	SuperJump = function(player, entry)
		local _, humanoid = getCharacterParts(player)
		if not humanoid then
			return false
		end
		setTimedStat(player, humanoid, "JumpPower", 1.6, entry.Duration)
		setTimedStat(player, humanoid, "JumpHeight", 2.56, entry.Duration)
		return true
	end,

	RescueShield = function(player)
		if not getCharacterParts(player) then
			return false
		end
		PlayerDataService.SetShield(player, true)
		EffectService.AddShieldVisual(player)
		return true
	end,

	GoldRush = function(player, entry)
		PlayerDataService.SetGoldRush(player, entry.Duration)
		return true
	end,
}

local usableHandlers = {
	Shockwave = function(player)
		local _, _, root = getCharacterParts(player)
		if not root then
			return false
		end
		createPulse(root.Position, ItemCatalog.Entries.Shockwave.Color, 60, 0.45)
		knockbackArea(root.Position, 30, 120, 55, player, false)
		return true
	end,

	RocketDash = function(player)
		local _, _, root = getCharacterParts(player)
		if not root then
			return false
		end
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		local direction = flat.Magnitude > 0.01 and flat.Unit or Vector3.new(0, 0, -1)
		applyVelocity(root, direction * 110 + Vector3.new(0, 18, 0), 0.22)

		local fire = Instance.new("Fire")
		fire.Size = 6
		fire.Heat = 15
		fire.Color = Color3.fromRGB(255, 140, 0)
		fire.SecondaryColor = Color3.fromRGB(255, 220, 80)
		fire.Parent = root
		Debris:AddItem(fire, 0.8)
		return true
	end,
}

local function announceChaos(entry, player, extra)
	local payload = {
		Id = entry.Id,
		Name = entry.Name,
		Description = entry.Description,
		Duration = entry.Duration,
		TriggeredBy = player.DisplayName,
	}
	if extra then
		for key, value in pairs(extra) do
			payload[key] = value
		end
	end
	Remotes.ChaosEvent:FireAllClients(payload)
end

local function spawnMeteor(token)
	local effectsFolder = ArenaService.GetEffectsFolder()
	local target = ArenaService.GetRandomArenaPosition(3)

	local marker = Instance.new("Part")
	marker.Name = "MeteorMarker"
	marker.Shape = Enum.PartType.Cylinder
	marker.Size = Vector3.new(0.2, 22, 22)
	marker.CFrame = CFrame.new(target + Vector3.new(0, 0.12, 0)) * VERTICAL_CYLINDER
	marker.Material = Enum.Material.Neon
	marker.Color = Color3.fromRGB(255, 40, 40)
	marker.Transparency = 0.45
	marker.Anchored = true
	marker.CanCollide = false
	marker.CanQuery = false
	marker.CanTouch = false
	marker.CastShadow = false
	marker.Parent = effectsFolder

	local meteor = Instance.new("Part")
	meteor.Name = "Meteor"
	meteor.Shape = Enum.PartType.Ball
	meteor.Size = Vector3.new(5, 5, 5)
	meteor.Material = Enum.Material.Basalt
	meteor.Color = Color3.fromRGB(60, 40, 35)
	meteor.Anchored = true
	meteor.CanCollide = false
	meteor.CanQuery = false
	meteor.CanTouch = false
	meteor.CFrame = CFrame.new(target + Vector3.new(0, 90, 0))
	meteor.Parent = effectsFolder

	local fire = Instance.new("Fire")
	fire.Size = 10
	fire.Heat = 0
	fire.Color = Color3.fromRGB(255, 90, 20)
	fire.SecondaryColor = Color3.fromRGB(255, 200, 60)
	fire.Parent = meteor

	TweenService:Create(
		meteor,
		TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ CFrame = CFrame.new(target + Vector3.new(0, 2.5, 0)) }
	):Play()

	task.wait(1.2)
	marker:Destroy()
	meteor:Destroy()

	if token ~= roundToken then
		return
	end

	local explosion = Instance.new("Explosion")
	explosion.Position = target + Vector3.new(0, 1, 0)
	explosion.BlastRadius = 12
	explosion.BlastPressure = 0
	explosion.DestroyJointRadiusPercent = 0
	explosion.ExplosionType = Enum.ExplosionType.NoCraters
	explosion.Parent = Workspace

	knockbackArea(target, 12, 65, 45, nil, true)
end

local chaosHandlers = {
	ShrinkArena = function(player, entry)
		announceChaos(entry, player)
		ArenaService.SetRadius(ArenaService.GetRadius() * 0.8, entry.Duration)
	end,

	LowGravity = function(player, entry)
		announceChaos(entry, player)
		gravityToken += 1
		local myToken = gravityToken
		Workspace.Gravity = ORIGINAL_GRAVITY * 0.3
		task.wait(entry.Duration)
		if gravityToken == myToken then
			Workspace.Gravity = ORIGINAL_GRAVITY
		end
	end,

	MeteorShower = function(player, entry, token)
		announceChaos(entry, player)
		local endTime = os.clock() + entry.Duration
		while os.clock() < endTime and token == roundToken do
			task.spawn(spawnMeteor, token)
			task.wait(0.35)
		end
	end,

	Windstorm = function(player, entry, token)
		local direction = randomHorizontalDirection()
		announceChaos(entry, player, { Direction = direction })
		local endTime = os.clock() + entry.Duration
		while os.clock() < endTime and token == roundToken do
			for _, target in ipairs(PlayerDataService.GetAlivePlayers()) do
				if not PlayerDataService.IsChaosImmune(target) then
					local _, _, root = getCharacterParts(target)
					if root then
						applyVelocity(root, direction * 50 + Vector3.new(0, 6, 0), 0.15)
					end
				end
			end
			for _, target in ipairs(getExtraTargets()) do
				if not target.Immune then
					applyVelocity(target.Root, direction * 50 + Vector3.new(0, 6, 0), 0.15)
				end
			end
			task.wait(0.6)
		end
	end,

	CoinRain = function(player, entry, token)
		announceChaos(entry, player)
		local coinCount = 20
		local interval = entry.Duration / coinCount
		for _ = 1, coinCount do
			if token ~= roundToken then
				return
			end
			ArenaService.SpawnCoin(ArenaService.GetRandomArenaPosition(4), Config.CoinValue.Value)
			task.wait(interval)
		end
	end,
}

function EffectService.TriggerChaos(entry, player)
	local handler = chaosHandlers[entry.Id]
	if not handler then
		return false
	end
	PlayerDataService.SetChaosImmune(player, entry.Duration + 2)
	task.spawn(handler, player, entry, roundToken)
	return true
end

function EffectService.ApplyAuctionWin(player, entry)
	if entry.Category == "Chaos" then
		local triggered = EffectService.TriggerChaos(entry, player)
		if triggered then
			notify(player, "Du hast " .. entry.Name .. " ausgelöst!", "Success")
		end
		return triggered
	end

	if entry.Kind == "Usable" then
		if PlayerDataService.AddInventoryItem(player, entry.Id) then
			notify(player, entry.Name .. " liegt jetzt in deinem Inventar.", "Success")
			return true
		end
		return false
	end

	local handler = instantHandlers[entry.Id]
	if handler and handler(player, entry) then
		notify(player, entry.Name .. " ist aktiv!", "Success")
		return true
	end
	return false
end

function EffectService.TryUseItem(player, itemId)
	if typeof(itemId) ~= "string" or #itemId > 40 then
		return false, nil
	end
	local entry = ItemCatalog.Get(itemId)
	if not entry or entry.Kind ~= "Usable" then
		return false, nil
	end
	local data = PlayerDataService.Get(player)
	if not data or not PlayerDataService.IsAlive(player) then
		return false, nil
	end
	local now = os.clock()
	if now - data.LastUseTime < USE_COOLDOWN then
		return false, nil
	end
	data.LastUseTime = now

	if not PlayerDataService.RemoveInventoryItem(player, itemId) then
		return false, "Du besitzt dieses Item nicht."
	end

	local handler = usableHandlers[itemId]
	if not handler or not handler(player) then
		PlayerDataService.AddInventoryItem(player, itemId)
		return false, "Item konnte gerade nicht benutzt werden."
	end
	return true, nil
end

function EffectService.ResetPlayer(player)
	restoreStats(player)
	EffectService.RemoveShieldVisual(player)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		for _, child in ipairs(root:GetChildren()) do
			if child.Name == KNOCKBACK_NAME then
				child:Destroy()
			end
		end
	end
end

function EffectService.RemovePlayer(player)
	statTokens[player] = nil
end

function EffectService.BotShockwave(root)
	if not root or not root.Parent then
		return false
	end
	createPulse(root.Position, ItemCatalog.Entries.Shockwave.Color, 52, 0.45)
	knockbackArea(root.Position, 26, 100, 48, nil, false, root)
	return true
end

function EffectService.SetExtraTargetProvider(provider)
	extraTargetProvider = provider
end

function EffectService.CleanupRound()
	roundToken += 1
	gravityToken += 1
	Workspace.Gravity = ORIGINAL_GRAVITY
	for _, player in ipairs(Players:GetPlayers()) do
		EffectService.ResetPlayer(player)
	end
	ArenaService.ClearEffects()
end

return EffectService
