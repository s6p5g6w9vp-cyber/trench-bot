-- Paranormal Janitors – Aufgaben & Chaos: verteilt bei jedem Rundenstart zufällig
-- Ektoplasma-Flecken, Orbs/Spinnweben/Staub, verfluchte Gegenstände und umgeworfene Möbel.
-- Prüft alle Werkzeug-Aktionen serverseitig und berechnet die Sauberkeit.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)

local Tasks = {}

local World
local ctx -- { notify, fx, crew }
local folder: Folder

-- Zähler
local total = { Stain = 0, Orb = 0, Cursed = 0, Furniture = 0 }
local done = { Stain = 0, Orb = 0, Cursed = 0, Furniture = 0 }
Tasks.personal = {} :: { [Player]: number }
local stains: { BasePart } = {}
local orbs: { BasePart } = {}
local tipped = {} -- { entry, prompt }
local carried: { [Player]: Model } = {}
local lastMop: { [Player]: number } = {}
local lastVacuum: { [Player]: number } = {}

local function removeValue(t, v)
	local i = table.find(t, v)
	if i then
		table.remove(t, i)
	end
end

function Tasks.init(world, context)
	World = world
	ctx = context
	folder = world.tasksFolder
end

------------------------------------------------------------------------
-- Fortschritt
------------------------------------------------------------------------
function Tasks.totals()
	local t, d = 0, 0
	for k, v in total do
		t += v
		d += done[k]
	end
	return d, t
end

function Tasks.cleanliness(): number
	local d, t = Tasks.totals()
	if t == 0 then
		return 0
	end
	return math.floor(d / t * 100 + 0.0001)
end

function Tasks.byKind()
	local out = {}
	for k, v in total do
		out[k] = { done = done[k], total = v }
	end
	return out
end

local function publish()
	local d, t = Tasks.totals()
	ReplicatedStorage:SetAttribute("TasksDone", d)
	ReplicatedStorage:SetAttribute("TasksTotal", t)
	ReplicatedStorage:SetAttribute("Clean", Tasks.cleanliness())
	for k, v in total do
		ReplicatedStorage:SetAttribute("Left_" .. k, v - done[k])
	end
end

local function complete(kind: string, player: Player?, pos: Vector3?)
	done[kind] += 1
	if player then
		Tasks.personal[player] = (Tasks.personal[player] or 0) + 1
		player:SetAttribute("Did_" .. kind, (player:GetAttribute("Did_" .. kind) or 0) + 1)
		ctx.crew.funnel(player, 4, "First task done")
	end
	if pos then
		ctx.fx(nil, "Clean", pos)
	end
	publish()
end

------------------------------------------------------------------------
-- Platzierung
------------------------------------------------------------------------
-- Zufälliger freier Bodenpunkt in einem Raum (nicht unter Möbeln)
local function floorPoint(room): Vector3?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { folder }
	for _ = 1, 15 do
		local p = World.randomPointIn(room, 3)
		local hit = workspace:Raycast(Vector3.new(p.X, World.FLOOR_Y + 12, p.Z), Vector3.new(0, -14, 0), params)
		if hit and hit.Instance.Parent == World.floors then
			return hit.Position
		end
	end
	return nil
end

-- Punkt auf einer Wand im Raum (für Wandflecken)
local function wallPoint(room): (Vector3?, Vector3?)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { World.walls }
	for _ = 1, 10 do
		local origin = World.randomPointIn(room, 4) + Vector3.new(0, math.random(25, 75) / 10, 0)
		local a = math.random() * math.pi * 2
		local hit = workspace:Raycast(origin, Vector3.new(math.cos(a), 0, math.sin(a)) * 30, params)
		if hit and hit.Instance.Name == "Wall" and math.abs(hit.Normal.Y) < 0.1 then
			return hit.Position, hit.Normal
		end
	end
	return nil, nil
end

local function randomRoom(includeHall: boolean)
	local list = {}
	for i, r in World.rooms do
		if includeHall or i ~= 1 then
			table.insert(list, r)
		end
	end
	return list[math.random(1, #list)]
end

------------------------------------------------------------------------
-- Ektoplasma-Flecken (Mopp)
------------------------------------------------------------------------
local SLIME = Color3.fromRGB(110, 255, 90)

function Tasks.spawnStain(room): boolean
	room = room or randomRoom(true)
	local pos, normal
	if math.random() < 0.3 then
		pos, normal = wallPoint(room)
	end
	if not pos then
		pos = floorPoint(room)
		normal = Vector3.new(0, 1, 0)
	end
	if not pos then
		return false
	end
	local size = math.random(30, 55) / 10
	local cf
	if normal.Y > 0.9 then
		cf = CFrame.new(pos + Vector3.new(0, 0.06, 0)) * CFrame.Angles(0, 0, math.rad(90))
	else
		cf = CFrame.lookAt(pos + normal * 0.06, pos + normal * 2) * CFrame.Angles(0, math.rad(90), 0)
	end
	local stain = World.part({
		Name = "Ectoplasm",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.12, size, size),
		CFrame = cf,
		Color = SLIME,
		Material = Enum.Material.Glass,
		Transparency = 0.1,
		CanCollide = false,
		Parent = folder,
	})
	-- Kleine Spritzer drumherum
	for _ = 1, 3 do
		local off = Vector3.new(0, (math.random() - 0.5) * size * 1.2, (math.random() - 0.5) * size * 1.2)
		local s = World.part({
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.1, size * 0.3, size * 0.3),
			CFrame = cf * CFrame.new(off),
			Color = SLIME,
			Material = Enum.Material.Glass,
			Transparency = 0.15,
			CanCollide = false,
			CanQuery = false,
			Parent = stain,
		})
		local w = Instance.new("WeldConstraint")
		w.Part0, w.Part1 = stain, s
		w.Parent = s
	end
	local glow = Instance.new("PointLight")
	glow.Color = SLIME
	glow.Range = 6
	glow.Brightness = 0.6
	glow.Parent = stain
	stain:SetAttribute("Kind", "Stain")
	stain:SetAttribute("HP", 3)
	stain:SetAttribute("BaseSize", size)
	table.insert(stains, stain)
	total.Stain += 1
	publish()
	return true
end

function Tasks.mop(player: Player, target: Instance?)
	if typeof(target) ~= "Instance" or not target:IsA("BasePart") or target:GetAttribute("Kind") ~= "Stain" or not target.Parent then
		return
	end
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart
	if not hrp or not char:FindFirstChild("Mop") or player:GetAttribute("Frozen") then
		return
	end
	if (hrp.Position - target.Position).Magnitude > Config.Mop.range then
		return
	end
	local now = os.clock()
	if now - (lastMop[player] or 0) < Config.Mop.cooldown then
		return
	end
	lastMop[player] = now
	local strokes = Config.Upgrades.Mop.values[(player:GetAttribute("Up_Mop") or 0) + 1]
	local hp = (target:GetAttribute("HP") :: number) - 3 / strokes
	ctx.fx(nil, "Mop", target.Position)
	if hp <= 0.01 then
		target:SetAttribute("Kind", "Done")
		removeValue(stains, target)
		complete("Stain", player, target.Position)
		TweenService:Create(target, TweenInfo.new(0.25), { Transparency = 1, Size = Vector3.new(0.12, 0.1, 0.1) }):Play()
		task.delay(0.3, function()
			target:Destroy()
		end)
	else
		target:SetAttribute("HP", hp)
		local s = (target:GetAttribute("BaseSize") :: number) * (0.4 + 0.6 * hp / 3)
		TweenService:Create(target, TweenInfo.new(0.15), { Size = Vector3.new(0.12, s, s) }):Play()
	end
end

------------------------------------------------------------------------
-- Orbs, Spinnweben, Staubwolken (Staubsauger)
------------------------------------------------------------------------
local function spawnOrb()
	local room = randomRoom(true)
	local kindRoll = math.random()
	local p: BasePart
	if kindRoll < 0.4 then
		-- Geister-Orb: schwebende Leuchtkugel
		local pos = World.randomPointIn(room, 3) + Vector3.new(0, math.random(30, 70) / 10, 0)
		p = World.part({ Name = "Ghost Orb", Shape = Enum.PartType.Ball, Size = Vector3.one * 1.4, Position = pos, Color = Color3.fromRGB(140, 230, 255), Material = Enum.Material.Neon, Transparency = 0.2, CanCollide = false, Parent = folder })
		local l = Instance.new("PointLight")
		l.Color = p.Color
		l.Range = 10
		l.Brightness = 1.2
		l.Parent = p
		local pe = Instance.new("ParticleEmitter")
		pe.Color = ColorSequence.new(p.Color)
		pe.LightEmission = 1
		pe.Rate = 8
		pe.Lifetime = NumberRange.new(0.8, 1.4)
		pe.Speed = NumberRange.new(0.5, 1.5)
		pe.Size = NumberSequence.new(0.4, 0)
		pe.Parent = p
	elseif kindRoll < 0.7 then
		-- Spinnweben in einer Raumecke unter der Decke
		local corners = {
			Vector3.new(room.min.X + 1.2, 0, room.min.Z + 1.2),
			Vector3.new(room.max.X - 1.2, 0, room.min.Z + 1.2),
			Vector3.new(room.min.X + 1.2, 0, room.max.Z - 1.2),
			Vector3.new(room.max.X - 1.2, 0, room.max.Z - 1.2),
		}
		local c = corners[math.random(1, 4)]
		local pos = Vector3.new(c.X, World.FLOOR_Y + math.random(95, 120) / 10, c.Z)
		local toCenter = (room.center - Vector3.new(pos.X, room.center.Y, pos.Z)).Unit
		p = World.part({ Name = "Cobweb", Size = Vector3.new(4, 3, 0.1), CFrame = CFrame.lookAt(pos, pos + toCenter), Color = Color3.fromRGB(230, 230, 235), Material = Enum.Material.ForceField, Transparency = 0.1, CanCollide = false, Parent = folder })
		for i = -1, 1 do
			World.part({ Size = Vector3.new(0.08, 3.2, 0.08), CFrame = p.CFrame * CFrame.Angles(0, 0, math.rad(i * 45)), Color = Color3.fromRGB(240, 240, 245), Material = Enum.Material.Neon, Transparency = 0.5, CanCollide = false, CanQuery = false, Parent = p })
		end
	else
		-- Staubwolke
		local pos = World.randomPointIn(room, 3) + Vector3.new(0, 2.5, 0)
		p = World.part({ Name = "Dust Cloud", Shape = Enum.PartType.Ball, Size = Vector3.one * 3, Position = pos, Color = Color3.fromRGB(150, 140, 130), Material = Enum.Material.SmoothPlastic, Transparency = 0.85, CanCollide = false, Parent = folder })
		local pe = Instance.new("ParticleEmitter")
		pe.Color = ColorSequence.new(Color3.fromRGB(150, 140, 130))
		pe.Rate = 14
		pe.Lifetime = NumberRange.new(1.5, 2.5)
		pe.Speed = NumberRange.new(0.3, 0.8)
		pe.SpreadAngle = Vector2.new(180, 180)
		pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 2.5) })
		pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 1) })
		pe.Parent = p
	end
	p:SetAttribute("Kind", "Orb")
	p:SetAttribute("HP", 1.5)
	table.insert(orbs, p)
	total.Orb += 1
end

local function removeOrb(orb: BasePart, player: Player?)
	orb:SetAttribute("Kind", "Done")
	removeValue(orbs, orb)
	complete("Orb", player, orb.Position)
	orb:Destroy()
end

function Tasks.vacuum(player: Player, aim: any)
	if typeof(aim) ~= "Vector3" then
		return
	end
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart
	if not hrp or not char:FindFirstChild("Vacuum") or player:GetAttribute("Frozen") then
		return
	end
	local now = os.clock()
	local dt = math.min(now - (lastVacuum[player] or 0), 0.2)
	if dt < 0.05 then
		return
	end
	lastVacuum[player] = now
	local level = (player:GetAttribute("Up_Vacuum") or 0) + 1
	local range = Config.Upgrades.Vacuum.values[level]
	local power = Config.Upgrades.Vacuum.power[level]
	local aimDir = aim - hrp.Position
	if aimDir.Magnitude < 0.1 then
		return
	end
	aimDir = aimDir.Unit
	for i = #orbs, 1, -1 do
		local orb = orbs[i]
		local v = orb.Position - hrp.Position
		local dist = v.Magnitude
		if dist <= range and (dist < 3 or v.Unit:Dot(aimDir) >= Config.Vacuum.cone) then
			local hp = (orb:GetAttribute("HP") :: number) - power * dt
			-- zum Sauger ziehen
			local pull = math.min(Config.Vacuum.pullSpeed * dt, dist)
			orb.CFrame = orb.CFrame + (-v.Unit) * pull
			if hp <= 0 or dist < 2.5 then
				removeOrb(orb, player)
			else
				orb:SetAttribute("HP", hp)
			end
		end
	end
end

------------------------------------------------------------------------
-- Verfluchte Gegenstände (Handschuhe, in den Van tragen)
------------------------------------------------------------------------
local CURSED = {
	{
		name = "Creepy Doll",
		build = function(m: Model)
			local body = World.part({ Size = Vector3.new(1, 1.6, 0.8), Color = Color3.fromRGB(230, 150, 170), Material = Enum.Material.Fabric, Parent = m })
			local head = World.part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 1.2, CFrame = body.CFrame * CFrame.new(0, 1.3, 0), Color = Color3.fromRGB(245, 225, 210), Parent = m })
			for _, x in { -0.25, 0.25 } do
				World.part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 0.22, CFrame = head.CFrame * CFrame.new(x, 0.1, -0.52), Color = Color3.fromRGB(255, 30, 30), Material = Enum.Material.Neon, Parent = m })
			end
			return body
		end,
	},
	{
		name = "Cursed Book",
		build = function(m: Model)
			local b = World.part({ Size = Vector3.new(1.6, 0.5, 2.2), Color = Color3.fromRGB(90, 20, 30), Material = Enum.Material.Leather, Parent = m })
			World.part({ Size = Vector3.new(0.6, 0.55, 0.6), CFrame = b.CFrame, Color = Color3.fromRGB(255, 200, 60), Material = Enum.Material.Neon, Parent = m })
			return b
		end,
	},
	{
		name = "Haunted Mirror",
		build = function(m: Model)
			local f = World.part({ Size = Vector3.new(2, 3, 0.3), Color = Color3.fromRGB(120, 90, 40), Material = Enum.Material.Wood, Parent = m })
			World.part({ Size = Vector3.new(1.6, 2.6, 0.32), CFrame = f.CFrame, Color = Color3.fromRGB(170, 190, 210), Material = Enum.Material.Glass, Reflectance = 0.5, Parent = m })
			return f
		end,
	},
	{
		name = "Music Box",
		build = function(m: Model)
			local b = World.part({ Size = Vector3.new(1.4, 1, 1), Color = Color3.fromRGB(70, 40, 90), Material = Enum.Material.Wood, Parent = m })
			World.part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 0.5, CFrame = b.CFrame * CFrame.new(0, 0.6, 0), Color = Color3.fromRGB(255, 200, 255), Material = Enum.Material.Neon, Parent = m })
			return b
		end,
	},
	{
		name = "Old Portrait",
		build = function(m: Model)
			local f = World.part({ Size = Vector3.new(2.2, 2.6, 0.25), Color = Color3.fromRGB(60, 40, 20), Material = Enum.Material.Wood, Parent = m })
			World.part({ Size = Vector3.new(1.7, 2.1, 0.27), CFrame = f.CFrame, Color = Color3.fromRGB(40, 35, 50), Parent = m })
			return f
		end,
	},
}

-- Unsichtbare UV-Fußspuren, die zu einem Gegenstand führen (der Client macht sie mit der Taschenlampe sichtbar)
local function footprints(target: Vector3)
	local a = math.random() * math.pi * 2
	local dir = Vector3.new(math.cos(a), 0, math.sin(a))
	local start = target + dir * 14
	for i = 0, 9 do
		local p = start:Lerp(target, i / 10)
		local side = (i % 2 == 0) and 0.5 or -0.5
		local right = dir:Cross(Vector3.new(0, 1, 0))
		local pos = p + right * side
		local fp = World.part({
			Name = "Footprint",
			Size = Vector3.new(0.7, 0.05, 1.3),
			CFrame = CFrame.lookAt(Vector3.new(pos.X, World.FLOOR_Y + 0.04, pos.Z), Vector3.new(pos.X, World.FLOOR_Y + 0.04, pos.Z) - dir),
			Color = Color3.fromRGB(190, 120, 255),
			Material = Enum.Material.Neon,
			Transparency = 1,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Parent = folder,
		})
		fp:SetAttribute("UV", true)
	end
end

local function spawnCursed(def)
	local room = randomRoom(false)
	local pos = floorPoint(room)
	if not pos then
		return false
	end
	local m = Instance.new("Model")
	m.Name = def.name
	local primary = def.build(m)
	m.PrimaryPart = primary
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") and p ~= primary then
			local w = Instance.new("WeldConstraint")
			w.Part0, w.Part1 = primary, p
			w.Parent = p
		end
	end
	local _, size = m:GetBoundingBox()
	m:PivotTo(CFrame.new(pos + Vector3.new(0, size.Y / 2 + 0.05, 0)) * CFrame.Angles(0, math.random() * math.pi * 2, 0))
	local aura = Instance.new("ParticleEmitter")
	aura.Color = ColorSequence.new(Color3.fromRGB(170, 80, 255))
	aura.LightEmission = 1
	aura.Rate = 10
	aura.Lifetime = NumberRange.new(0.8, 1.6)
	aura.Speed = NumberRange.new(0.5, 1.5)
	aura.Size = NumberSequence.new(0.5, 0)
	aura.Parent = primary
	local l = Instance.new("PointLight")
	l.Color = Color3.fromRGB(170, 80, 255)
	l.Range = 9
	l.Brightness = 0.8
	l.Parent = primary
	m:SetAttribute("Kind", "Cursed")
	m.Parent = folder
	local pp = World.prompt(primary, "Pick up", def.name .. " (Gloves)", 0.3, 8)
	pp.Triggered:Connect(function(player)
		Tasks.pickUp(player, m, pp)
	end)
	total.Cursed += 1
	if math.random() < 0.6 then
		footprints(pos)
	end
	return true
end

local function setCarryPhysics(m: Model, carrying: boolean)
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") then
			p.Anchored = not carrying
			p.CanCollide = false
			p.Massless = carrying
		end
	end
end

function Tasks.pickUp(player: Player, m: Model, pp: ProximityPrompt)
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart
	if not hrp or not m.Parent or m:GetAttribute("Carrier") then
		return
	end
	if player:GetAttribute("Frozen") then
		return
	end
	if not char:FindFirstChild("Gloves") then
		ctx.notify(player, "🧤 Equip the Grabber Gloves first! (Locker in the van)", Color3.fromRGB(255, 200, 120))
		return
	end
	if carried[player] then
		ctx.notify(player, "You are already carrying something.", Color3.fromRGB(255, 200, 120))
		return
	end
	carried[player] = m
	m:SetAttribute("Carrier", player.UserId)
	pp.Enabled = false
	setCarryPhysics(m, true)
	m:PivotTo(hrp.CFrame * CFrame.new(0, 0.6, -2.4))
	local weld = Instance.new("WeldConstraint")
	weld.Name = "CarryWeld"
	weld.Part0 = hrp
	weld.Part1 = m.PrimaryPart
	weld.Parent = m.PrimaryPart
	player:SetAttribute("Carrying", m.Name)
	ctx.crew.applySpeed(player)
	ctx.notify(player, "📦 Bring the " .. m.Name .. " to the green drop zone at the van!", Color3.fromRGB(190, 140, 255))
end

-- Gegenstand vor die Füße legen
function Tasks.drop(player: Player)
	local m = carried[player]
	if not m then
		return
	end
	carried[player] = nil
	player:SetAttribute("Carrying", nil)
	ctx.crew.applySpeed(player)
	if not m.Parent then
		return
	end
	local w = m.PrimaryPart and m.PrimaryPart:FindFirstChild("CarryWeld")
	if w then
		w:Destroy()
	end
	m:SetAttribute("Carrier", nil)
	local pos = m:GetPivot().Position
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude = { m }
	if player.Character then
		table.insert(exclude, player.Character)
	end
	params.FilterDescendantsInstances = exclude
	local hit = workspace:Raycast(pos + Vector3.new(0, 2, 0), Vector3.new(0, -20, 0), params)
	local _, size = m:GetBoundingBox()
	local y = hit and hit.Position.Y or World.FLOOR_Y
	setCarryPhysics(m, false)
	m:PivotTo(CFrame.new(pos.X, y + size.Y / 2 + 0.05, pos.Z))
	local pp = m.PrimaryPart and m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
	if pp then
		pp.Enabled = true
	end
end

-- Wird regelmäßig aufgerufen: Gegenstände in der Abgabezone abliefern
function Tasks.checkDeliveries()
	for player, m in carried do
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart
		if not m.Parent then
			carried[player] = nil
			player:SetAttribute("Carrying", nil)
		elseif not hrp then
			Tasks.drop(player) -- Spieler gestorben: Gegenstand bleibt liegen
		elseif World.inDropZone(hrp.Position) then
			carried[player] = nil
			player:SetAttribute("Carrying", nil)
			ctx.crew.applySpeed(player)
			local pos = m:GetPivot().Position
			m:Destroy()
			complete("Cursed", player, pos)
			ctx.notify(player, "✅ Cursed item secured!", Color3.fromRGB(120, 255, 160))
		end
	end
end

function Tasks.isCarrying(player: Player): boolean
	return carried[player] ~= nil
end

------------------------------------------------------------------------
-- Umgeworfene Möbel (Handschuhe, aufrichten)
------------------------------------------------------------------------
local function tip(entry)
	local m: Model = entry.model
	local w = m:GetExtentsSize()
	-- ausgehend von der aufrechten Position einmal auf die Seite legen
	m:PivotTo(entry.upright)
	w = m:GetExtentsSize()
	local tippedCF = entry.upright * CFrame.new(0, w.X / 2, 0) * CFrame.Angles(0, 0, math.rad(90))
	m:PivotTo(tippedCF)
	local pp = World.prompt(m.PrimaryPart, "Lift up", m.Name .. " (Gloves)", 1, 9)
	local record = { entry = entry, prompt = pp }
	table.insert(tipped, record)
	pp.Triggered:Connect(function(player)
		local char = player.Character
		if not char or player:GetAttribute("Frozen") then
			return
		end
		if not char:FindFirstChild("Gloves") then
			ctx.notify(player, "🧤 Equip the Grabber Gloves to lift furniture!", Color3.fromRGB(255, 200, 120))
			return
		end
		pp:Destroy()
		removeValue(tipped, record)
		-- sanft aufrichten
		task.spawn(function()
			local from = m:GetPivot()
			for i = 1, 10 do
				m:PivotTo(from:Lerp(entry.upright, i / 10))
				task.wait(0.03)
			end
		end)
		complete("Furniture", player, entry.upright.Position + Vector3.new(0, 2, 0))
	end)
	total.Furniture += 1
end

-- Gibt dem Geist die Möglichkeit, Möbel umzuwerfen (für spätere Sabotage-Ideen)
function Tasks.tipRandom(): boolean
	local free = {}
	for _, e in World.tippables do
		local used = false
		for _, r in tipped do
			if r.entry == e then
				used = true
			end
		end
		if not used then
			table.insert(free, e)
		end
	end
	if #free == 0 then
		return false
	end
	tip(free[math.random(1, #free)])
	publish()
	return true
end

------------------------------------------------------------------------
-- Rundenstart / -ende
------------------------------------------------------------------------
-- scale: mehr Spieler = mehr Aufgaben (1 = Standard)
function Tasks.spawnAll(scale: number?)
	Tasks.clear()
	local k = scale or 1
	local c = Config.Counts
	local function n(range): number
		return math.max(1, math.floor(math.random(range[1], range[2]) * k + 0.5))
	end
	for _ = 1, n(c.Stain) do
		Tasks.spawnStain(nil)
	end
	for _ = 1, n(c.Orb) do
		spawnOrb()
	end
	local defs = table.clone(CURSED)
	for i = 1, n(c.Cursed) do
		spawnCursed(defs[(i - 1) % #defs + 1])
	end
	-- Möbel zufällig auswählen
	local pool = table.clone(World.tippables)
	for _ = 1, math.min(n(c.Furniture), #pool) do
		local e = table.remove(pool, math.random(1, #pool))
		tip(e)
	end
	publish()
end

-- Test-Menü: alle Aufgaben sofort erledigen
function Tasks.debugCompleteAll()
	for _, st in table.clone(stains) do
		st:Destroy()
	end
	table.clear(stains)
	for _, o in table.clone(orbs) do
		o:Destroy()
	end
	table.clear(orbs)
	for player in carried do
		player:SetAttribute("Carrying", nil)
		ctx.crew.applySpeed(player)
	end
	table.clear(carried)
	for _, c in folder:GetChildren() do
		if c:GetAttribute("Kind") == "Cursed" then
			c:Destroy()
		end
	end
	for _, r in tipped do
		r.prompt:Destroy()
		r.entry.model:PivotTo(r.entry.upright)
	end
	table.clear(tipped)
	for kind in total do
		done[kind] = total[kind]
	end
	publish()
end

function Tasks.clear()
	for player in carried do
		player:SetAttribute("Carrying", nil)
		ctx.crew.applySpeed(player)
	end
	table.clear(carried)
	for _, r in tipped do
		r.prompt:Destroy()
	end
	table.clear(tipped)
	for _, e in World.tippables do
		e.model:PivotTo(e.upright)
	end
	folder:ClearAllChildren()
	table.clear(stains)
	table.clear(orbs)
	for k in total do
		total[k] = 0
		done[k] = 0
	end
	table.clear(Tasks.personal)
	publish()
end

Players.PlayerRemoving:Connect(function(player)
	Tasks.drop(player)
	lastMop[player] = nil
	lastVacuum[player] = nil
end)

return Tasks
