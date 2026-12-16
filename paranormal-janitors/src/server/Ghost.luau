-- Paranormal Janitors – der Schatten-Geist: streift durchs Haus, lässt das Licht flackern,
-- macht Angst, erschreckt Spieler aus der Nähe, sabotiert den Strom und hinterlässt neue Flecken.
-- Mit der Taschenlampe angeleuchtet verschwindet er für eine Weile.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)

local Ghost = {}

local World
local ctx -- { notify, notifyAll, fx, crew, tasks }
local model: Model
local parts: { BasePart } = {}
local baseTransparency: { [BasePart]: number } = {}
local pos = Vector3.new(0, 5, 20)
local path: { Vector3 } = {}
local active = false
local mode = "wander" -- wander | chase | banished
local chaseTarget: Player? = nil
local chaseUntil = 0
local banishProgress = 0
local lastFlicker = 0
local lastScare: { [Player]: number } = {}
local HOVER = 4.2
local generation = 0 -- verhindert doppelte Schleifen, wenn Runden schnell wechseln

local function build()
	model = Instance.new("Model")
	model.Name = "ShadowGhost"
	local function p(props)
		local part = World.part(props)
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Parent = model
		table.insert(parts, part)
		baseTransparency[part] = part.Transparency
		return part
	end
	local body = p({ Name = "Body", Size = Vector3.new(3.6, 6.5, 3.6), Color = Color3.fromRGB(10, 8, 16), Material = Enum.Material.SmoothPlastic, Transparency = 0.2 })
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = body
	local head = p({ Name = "Head", Shape = Enum.PartType.Ball, Size = Vector3.one * 3, CFrame = body.CFrame * CFrame.new(0, 3.6, 0), Color = Color3.fromRGB(10, 8, 16), Material = Enum.Material.SmoothPlastic, Transparency = 0.15 })
	for _, x in { -0.55, 0.55 } do
		p({ Name = "Eye", Shape = Enum.PartType.Ball, Size = Vector3.one * 0.5, CFrame = head.CFrame * CFrame.new(x, 0.15, -1.3), Color = Color3.fromRGB(255, 40, 40), Material = Enum.Material.Neon })
	end
	for _, x in { -1, 1 } do
		p({ Name = "Arm", Size = Vector3.new(0.6, 4, 0.6), CFrame = body.CFrame * CFrame.new(x * 2, 0.5, -0.4) * CFrame.Angles(math.rad(-30), 0, math.rad(x * 20)), Color = Color3.fromRGB(10, 8, 16), Transparency = 0.3 })
	end
	for _, part in parts do
		if part ~= body then
			local w = Instance.new("WeldConstraint")
			w.Part0, w.Part1 = body, part
			w.Parent = part
		end
	end
	local smoke = Instance.new("ParticleEmitter")
	smoke.Name = "Smoke"
	smoke.Color = ColorSequence.new(Color3.fromRGB(15, 10, 25))
	smoke.Rate = 30
	smoke.Lifetime = NumberRange.new(0.8, 1.6)
	smoke.Speed = NumberRange.new(0.5, 1.5)
	smoke.SpreadAngle = Vector2.new(40, 40)
	smoke.EmissionDirection = Enum.NormalId.Bottom
	smoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 3.5) })
	smoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) })
	smoke.Parent = body
	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(255, 40, 60)
	glow.Range = 9
	glow.Brightness = 0.8
	glow.Parent = head
	model.PrimaryPart = body
	model:SetAttribute("Ghost", true)
end

local function setVisible(v: boolean, time: number?)
	for _, part in parts do
		local goal = v and baseTransparency[part] or 1
		if time and time > 0 then
			TweenService:Create(part, TweenInfo.new(time), { Transparency = goal }):Play()
		else
			part.Transparency = goal
		end
	end
	local smoke = model.PrimaryPart and model.PrimaryPart:FindFirstChild("Smoke") :: ParticleEmitter
	if smoke then
		smoke.Enabled = v
	end
	local head = model:FindFirstChild("Head")
	local glow = head and head:FindFirstChildOfClass("PointLight")
	if glow then
		glow.Enabled = v
	end
end

------------------------------------------------------------------------
-- Wege: Raum -> Tür -> Flur -> Tür -> Raum
------------------------------------------------------------------------
local function hover(v: Vector3): Vector3
	return Vector3.new(v.X, World.FLOOR_Y + HOVER, v.Z)
end

local function routeTo(targetRoom)
	path = {}
	local here = World.roomAt(pos) or World.rooms[1]
	local dest = World.randomPointIn(targetRoom, 4)
	if here ~= targetRoom then
		if here.door then
			table.insert(path, hover(here.door.inner))
			table.insert(path, hover(here.door.outer))
		end
		if targetRoom.door then
			table.insert(path, hover(targetRoom.door.outer))
			table.insert(path, hover(targetRoom.door.inner))
		end
	end
	table.insert(path, hover(dest))
end

local function randomRoom(except)
	local list = {}
	for _, r in World.rooms do
		if r ~= except then
			table.insert(list, r)
		end
	end
	return list[math.random(1, #list)]
end

------------------------------------------------------------------------
-- Sehen und Erschrecken
------------------------------------------------------------------------
local sightParams = RaycastParams.new()
sightParams.FilterType = Enum.RaycastFilterType.Include

local function canSee(player: Player): boolean
	local char = player.Character
	local head = char and char:FindFirstChild("Head") :: BasePart
	if not head then
		return false
	end
	local from = pos + Vector3.new(0, 3.6, 0)
	local v = head.Position - from
	if v.Magnitude > Config.Ghost.sightRange then
		return false
	end
	-- nur Wände, Türen und Möbel blockieren die Sicht
	sightParams.FilterDescendantsInstances = { World.house }
	local hit = workspace:Raycast(from, v, sightParams)
	return hit == nil
end

local function sightTick(dt: number)
	local room = World.roomAt(pos)
	local seenAny = false
	local banished = mode == "banished"
	for _, player in Players:GetPlayers() do
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart
		local sees = not banished and hrp ~= nil and not player:GetAttribute("Frozen") and not World.inSafeZone(hrp.Position) and canSee(player)
		-- Anzeige am Bildschirm: "Der Geist sieht dich!"
		if player:GetAttribute("GhostSees") ~= (sees or nil) then
			player:SetAttribute("GhostSees", sees or nil)
		end
		if sees and hrp then
			seenAny = true
			ctx.crew.addFear(player, Config.Fear.sightRate * dt)
			if mode == "wander" or (mode == "chase" and chaseTarget == nil) then
				mode = "chase"
				chaseTarget = player
				chaseUntil = os.clock() + Config.Ghost.chaseTime
			end
			-- ganz nah: Schreck!
			local dist = (hrp.Position - pos).Magnitude
			if dist < Config.Fear.scareDistance and os.clock() - (lastScare[player] or 0) > Config.Fear.scareCooldown then
				lastScare[player] = os.clock()
				ctx.crew.addFear(player, Config.Fear.scareAmount)
				ctx.fx(player, "Scare")
			end
		end
	end
	if seenAny and room and os.clock() - lastFlicker > Config.Ghost.flickerCooldown then
		lastFlicker = os.clock()
		World.flicker(room, 1.6)
		ctx.fx(nil, "Flicker", pos)
	end
end

------------------------------------------------------------------------
-- Vertreiben mit der Taschenlampe
------------------------------------------------------------------------
local function banish(by: Player)
	mode = "banished"
	banishProgress = 0
	ctx.fx(nil, "Banish", pos)
	setVisible(false, 0.4)
	ctx.crew.bonus[by] = (ctx.crew.bonus[by] or 0) + Config.Pay.banish
	ctx.notifyAll("🔦 " .. by.DisplayName .. " banished the ghost! (+$" .. Config.Pay.banish .. ")", Color3.fromRGB(200, 170, 255))
	local gen = generation
	task.delay(Config.Ghost.banishedFor, function()
		if not active or gen ~= generation then
			return
		end
		-- weit weg von den Spielern wieder auftauchen
		local best, bestDist = World.rooms[1], -1
		for _, room in World.rooms do
			local nearest = math.huge
			for _, p in Players:GetPlayers() do
				local hrp = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart
				if hrp then
					nearest = math.min(nearest, (hrp.Position - room.center).Magnitude)
				end
			end
			if nearest > bestDist then
				best, bestDist = room, nearest
			end
		end
		pos = hover(World.randomPointIn(best, 4))
		model:PivotTo(CFrame.new(pos))
		path = {}
		mode = "wander"
		setVisible(true, 1)
	end)
end

local function flashTick(dt: number)
	if mode == "banished" then
		return
	end
	local cosA = math.cos(math.rad(Config.Flashlight.angle))
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { World.house }
	for _, player in Players:GetPlayers() do
		local origin, dir, range = ctx.crew.flashRay(player)
		if origin and dir and range then
			local target = pos + Vector3.new(0, 1.5, 0)
			local v = target - origin
			if v.Magnitude <= range and v.Unit:Dot(dir) >= cosA and workspace:Raycast(origin, v, params) == nil then
				banishProgress += dt
				if banishProgress >= Config.Flashlight.banishTime then
					banish(player)
				end
				return
			end
		end
	end
	banishProgress = math.max(0, banishProgress - dt * 0.5)
end

------------------------------------------------------------------------
-- Bewegung
------------------------------------------------------------------------
local function moveTick(dt: number)
	if mode == "banished" then
		return
	end
	local speed = Config.Ghost.speed
	local goal: Vector3?
	if mode == "chase" then
		local char = chaseTarget and chaseTarget.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart
		if not hrp or os.clock() > chaseUntil or World.inSafeZone(hrp.Position) or not World.roomAt(hrp.Position) or (chaseTarget :: Player):GetAttribute("Frozen") then
			mode = "wander"
			chaseTarget = nil
			path = {}
		else
			speed = Config.Ghost.chaseSpeed
			goal = hover(hrp.Position)
		end
	end
	if not goal then
		if #path == 0 then
			routeTo(randomRoom(World.roomAt(pos)))
		end
		goal = path[1]
	end
	local v = (goal :: Vector3) - pos
	local step = speed * dt
	if v.Magnitude <= step then
		pos = goal :: Vector3
		if mode ~= "chase" then
			table.remove(path, 1)
		end
	else
		pos += v.Unit * step
	end
	local bob = math.sin(os.clock() * 2) * 0.4
	local look = Vector3.new(v.X, 0, v.Z)
	local cf = look.Magnitude > 0.1 and CFrame.lookAt(pos, pos + look) or CFrame.new(pos)
	model:PivotTo(cf + Vector3.new(0, bob, 0))
end

------------------------------------------------------------------------
-- Sabotage
------------------------------------------------------------------------
local cleanHistory: { { t: number, c: number } } = {}

local function sabotageLoop(gen: number)
	while active and gen == generation do
		task.wait(math.random(Config.Ghost.sabotageMin, Config.Ghost.sabotageMax))
		if not active or gen ~= generation then
			break
		end
		-- Fortschritt der letzten 60 s
		local now = os.clock()
		local clean = ctx.tasks.cleanliness() / 100
		local old = clean
		for _, h in cleanHistory do
			if now - h.t >= 60 then
				old = h.c
			end
		end
		local slow = clean - old < Config.Ghost.slowProgress and clean < 1
		if World.power and math.random() < 0.5 then
			World.setPower(false)
			ctx.fx(nil, "PowerOut")
			ctx.notifyAll("⚡ The ghost cut the power! Restore it at the FUSE BOX in the hallway.", Color3.fromRGB(255, 220, 90))
		elseif slow then
			local room = World.roomAt(pos) or World.rooms[math.random(1, #World.rooms)]
			if ctx.tasks.spawnStain(room) then
				ctx.notifyAll("👻 Too slow! The ghost left fresh ectoplasm in the " .. room.name .. ".", Color3.fromRGB(150, 255, 120))
			end
		else
			-- kleiner Streich: ein Möbelstück fällt um
			if math.random() < 0.4 and ctx.tasks.tipRandom() then
				ctx.notifyAll("💥 Something fell over in the house...", Color3.fromRGB(220, 200, 255))
			end
		end
	end
end

------------------------------------------------------------------------
-- Steuerung von außen
------------------------------------------------------------------------
function Ghost.init(world, context)
	World = world
	ctx = context
	build()
	model.Parent = nil
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		if not active then
			return
		end
		moveTick(dt)
		acc += dt
		if acc >= 0.2 then
			sightTick(acc)
			flashTick(acc)
			acc = 0
		end
	end)
	-- Fortschritt merken (für "zu langsam")
	task.spawn(function()
		while true do
			task.wait(10)
			if active then
				table.insert(cleanHistory, { t = os.clock(), c = ctx.tasks.cleanliness() / 100 })
				while #cleanHistory > 0 and os.clock() - cleanHistory[1].t > 70 do
					table.remove(cleanHistory, 1)
				end
			end
		end
	end)
end

function Ghost.start()
	generation += 1
	active = true
	mode = "wander"
	chaseTarget = nil
	banishProgress = 0
	table.clear(cleanHistory)
	table.clear(lastScare)
	-- Startet im hintersten Raum
	pos = hover(World.randomPointIn(World.rooms[4], 4))
	path = {}
	model.Parent = World.house
	model:PivotTo(CFrame.new(pos))
	setVisible(true)
	task.spawn(sabotageLoop, generation)
end

-- Test-Menü: Geist neben einen Spieler holen
function Ghost.debugNear(player: Player)
	local hrp = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart
	if not active or not hrp then
		return
	end
	pos = hover(hrp.Position + hrp.CFrame.LookVector * 14)
	path = {}
	mode = "wander"
	setVisible(true)
	model:PivotTo(CFrame.new(pos))
end

function Ghost.stop()
	active = false
	for _, p in Players:GetPlayers() do
		p:SetAttribute("GhostSees", nil)
	end
	if model then
		model.Parent = nil
	end
end

return Ghost
