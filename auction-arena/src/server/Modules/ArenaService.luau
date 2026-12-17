local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PlayerDataService = require(script.Parent:WaitForChild("PlayerDataService"))

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local Config = GameSystem:WaitForChild("Config")

local arena = Workspace:WaitForChild("Arena")
local arenaFloor = arena:WaitForChild("ArenaFloor")
local neonRim = arena:WaitForChild("NeonRim")
local spawnFolder = arena:WaitForChild("SpawnPoints")
local displayPoint = arena:WaitForChild("ItemDisplayPoint")
local auctionBillboard = displayPoint:WaitForChild("AuctionBillboard")
local billboardItemLabel = auctionBillboard:WaitForChild("ItemName")
local billboardBidLabel = auctionBillboard:WaitForChild("BidInfo")

local lobby = Workspace:WaitForChild("Lobby")
local lobbySpawn = lobby:WaitForChild("LobbySpawn")
local statusLabel = lobby:WaitForChild("StatusBoard"):WaitForChild("Display"):WaitForChild("StatusLabel")

local coinFolder = Workspace:WaitForChild("ArenaCoins")
local effectsFolder = Workspace:WaitForChild("ArenaEffects")

local ArenaService = {}

local ORIGINAL_RADIUS = arena:GetAttribute("Radius")
local FLOOR_Y = arena:GetAttribute("FloorY")
local CENTER = arena:GetAttribute("Center")
local RIM_EXTRA = neonRim.Size.Y - arenaFloor.Size.Y
local MIN_RADIUS = 20
local BEACON_INSET = 3
local COIN_PICKUP_DISTANCE = 14
local COIN_COLOR = Color3.fromRGB(255, 200, 40)
local DEFAULT_BILLBOARD_COLOR = Color3.fromRGB(255, 200, 40)

local random = Random.new()
local currentRadius = ORIGINAL_RADIUS
local activeTweens = {}

local beacons = {}
local floorRings = {}
for _, child in ipairs(arena:GetChildren()) do
	if child:IsA("BasePart") and string.sub(child.Name, 1, 10) == "EdgeBeacon" then
		local offset = child.Position - CENTER
		table.insert(beacons, {
			Part = child,
			Angle = math.atan2(offset.Z, offset.X),
			Height = child.Position.Y,
		})
	elseif child:IsA("BasePart") and string.sub(child.Name, 1, 9) == "FloorRing" then
		table.insert(floorRings, {
			Part = child,
			Diameter = child.Size.Y,
			Transparency = child.Transparency,
		})
	end
end

local spawnPoints = {}
for _, child in ipairs(spawnFolder:GetChildren()) do
	if child:IsA("BasePart") then
		table.insert(spawnPoints, child)
	end
end
table.sort(spawnPoints, function(a, b)
	return (tonumber(string.match(a.Name, "%d+")) or 0) < (tonumber(string.match(b.Name, "%d+")) or 0)
end)

local function cancelActiveTweens()
	for _, tween in ipairs(activeTweens) do
		tween:Cancel()
	end
	table.clear(activeTweens)
end

local function applyGoal(instance, goal, tweenInfo)
	if tweenInfo then
		local tween = TweenService:Create(instance, tweenInfo, goal)
		table.insert(activeTweens, tween)
		tween:Play()
	else
		for property, value in pairs(goal) do
			instance[property] = value
		end
	end
end

function ArenaService.GetRadius()
	return currentRadius
end

function ArenaService.GetOriginalRadius()
	return ORIGINAL_RADIUS
end

function ArenaService.GetCenter()
	return CENTER
end

function ArenaService.GetFloorY()
	return FLOOR_Y
end

function ArenaService.GetEffectsFolder()
	return effectsFolder
end

function ArenaService.SetRadius(radius, tweenTime)
	cancelActiveTweens()
	currentRadius = math.clamp(radius, MIN_RADIUS, ORIGINAL_RADIUS)
	local diameter = currentRadius * 2

	local tweenInfo = nil
	if tweenTime and tweenTime > 0 then
		tweenInfo = TweenInfo.new(tweenTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	end

	applyGoal(arenaFloor, { Size = Vector3.new(arenaFloor.Size.X, diameter, diameter) }, tweenInfo)
	applyGoal(neonRim, { Size = Vector3.new(neonRim.Size.X, diameter + RIM_EXTRA, diameter + RIM_EXTRA) }, tweenInfo)

	for _, beacon in ipairs(beacons) do
		local distance = currentRadius - BEACON_INSET
		local position = Vector3.new(
			CENTER.X + math.cos(beacon.Angle) * distance,
			beacon.Height,
			CENTER.Z + math.sin(beacon.Angle) * distance
		)
		applyGoal(beacon.Part, { CFrame = CFrame.new(position) }, tweenInfo)
	end

	for _, ring in ipairs(floorRings) do
		if ring.Diameter > diameter - 2 then
			ring.Part.Transparency = 1
		else
			ring.Part.Transparency = ring.Transparency
		end
	end
end

function ArenaService.GetRandomArenaPosition(margin)
	local maxDistance = math.max(currentRadius - margin, 1)
	local distance = math.sqrt(random:NextNumber()) * maxDistance
	local angle = random:NextNumber() * math.pi * 2
	return Vector3.new(CENTER.X + math.cos(angle) * distance, FLOOR_Y, CENTER.Z + math.sin(angle) * distance)
end

function ArenaService.TeleportCharacter(player, targetCFrame)
	local character = player.Character
	if not character then
		return false
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root then
		return false
	end
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	character:PivotTo(targetCFrame)
	return true
end

function ArenaService.TeleportToArenaRandom(player)
	local position = ArenaService.GetRandomArenaPosition(8) + Vector3.new(0, 4, 0)
	local lookTarget = Vector3.new(CENTER.X, position.Y, CENTER.Z)
	if (lookTarget - position).Magnitude < 0.5 then
		return ArenaService.TeleportCharacter(player, CFrame.new(position))
	end
	return ArenaService.TeleportCharacter(player, CFrame.lookAt(position, lookTarget))
end

function ArenaService.GetSpawnCFrame(spawnIndex)
	local count = #spawnPoints
	if count == 0 then
		local position = ArenaService.GetRandomArenaPosition(8) + Vector3.new(0, 4, 0)
		return CFrame.new(position)
	end
	local wrappedIndex = ((spawnIndex - 1) % count) + 1
	local spawnPart = spawnPoints[wrappedIndex]
	local lap = math.floor((spawnIndex - 1) / count)
	local offset = spawnPart.CFrame.LookVector * (lap * 4)
	return spawnPart.CFrame + offset + Vector3.new(0, 1, 0)
end

function ArenaService.TeleportToArena(player, spawnIndex)
	if #spawnPoints == 0 then
		return ArenaService.TeleportToArenaRandom(player)
	end
	return ArenaService.TeleportCharacter(player, ArenaService.GetSpawnCFrame(spawnIndex))
end

function ArenaService.TeleportToLobby(player)
	local position = lobbySpawn.Position + Vector3.new(random:NextNumber(-5, 5), 4, random:NextNumber(-5, 5))
	return ArenaService.TeleportCharacter(player, CFrame.new(position))
end

function ArenaService.SpawnCoin(position, value)
	local coin = Instance.new("Part")
	coin.Name = "Coin"
	coin.Shape = Enum.PartType.Cylinder
	coin.Size = Vector3.new(0.4, 2.4, 2.4)
	coin.Material = Enum.Material.Neon
	coin.Color = COIN_COLOR
	coin.Anchored = true
	coin.CanCollide = false
	coin.CanQuery = false
	coin.CanTouch = true
	coin.CastShadow = false
	coin.CFrame = CFrame.new(position + Vector3.new(0, 2, 0)) * CFrame.Angles(0, random:NextNumber() * math.pi * 2, 0)
	coin:SetAttribute("Value", value)

	local light = Instance.new("PointLight")
	light.Color = COIN_COLOR
	light.Brightness = 1
	light.Range = 8
	light.Parent = coin

	local collected = false
	coin.Touched:Connect(function(hit)
		if collected then
			return
		end
		local character = hit:FindFirstAncestorOfClass("Model")
		if not character then
			return
		end
		local player = Players:GetPlayerFromCharacter(character)
		if not player or not PlayerDataService.IsAlive(player) then
			return
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local root = character:FindFirstChild("HumanoidRootPart")
		if not humanoid or humanoid.Health <= 0 or not root then
			return
		end
		if (root.Position - coin.Position).Magnitude > COIN_PICKUP_DISTANCE then
			return
		end
		collected = true
		PlayerDataService.AddCoins(player, value * PlayerDataService.GetCoinMultiplier(player))
		coin:Destroy()
	end)

	coin.Parent = coinFolder
	return coin
end

function ArenaService.SpawnRandomCoin()
	if #coinFolder:GetChildren() >= Config.MaxCoinsInArena.Value then
		return nil
	end
	return ArenaService.SpawnCoin(ArenaService.GetRandomArenaPosition(5), Config.CoinValue.Value)
end

function ArenaService.ClearCoins()
	coinFolder:ClearAllChildren()
end

function ArenaService.ClearEffects()
	effectsFolder:ClearAllChildren()
end

function ArenaService.ResetArena()
	ArenaService.SetRadius(ORIGINAL_RADIUS, 0)
	ArenaService.ClearCoins()
	ArenaService.ClearEffects()
end

function ArenaService.SetStatusText(text)
	statusLabel.Text = text
end

function ArenaService.SetAuctionBillboard(title, info, color)
	billboardItemLabel.Text = title
	billboardItemLabel.TextColor3 = color or DEFAULT_BILLBOARD_COLOR
	billboardBidLabel.Text = info
end

return ArenaService
