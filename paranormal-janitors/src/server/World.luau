-- Paranormal Janitors – baut die komplette Welt per Code:
-- Straße, Garten, Einsatzwagen (Van) mit Spind, Terminal, Start-Knopf und Abgabezone,
-- Spukhaus mit Flur, Wohnzimmer, Küche, Schlafzimmer, Türen, Lichtschaltern und Sicherungskasten.
local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")

local World = {}

local FLOOR_Y = 1 -- Oberkante Hausboden
local WALL_H = 14
World.FLOOR_Y = FLOOR_Y

local function part(props): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(p :: any)[k] = v
	end
	return p
end
World.part = part

local function prompt(parent: Instance, action: string, object: string, hold: number?, range: number?): ProximityPrompt
	local pp = Instance.new("ProximityPrompt")
	pp.ActionText = action
	pp.ObjectText = object
	pp.HoldDuration = hold or 0
	pp.MaxActivationDistance = range or 9
	pp.RequiresLineOfSight = false
	pp.Parent = parent
	return pp
end
World.prompt = prompt

local function billboard(parent: Instance, text: string, size: UDim2, offset: Vector3, color: Color3?, font: Enum.Font?)
	local gui = Instance.new("BillboardGui")
	gui.Size = size
	gui.StudsOffset = offset
	gui.MaxDistance = 120
	gui.LightInfluence = 0
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = font or Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextColor3 = color or Color3.new(1, 1, 1)
	t.TextStrokeTransparency = 0
	t.Text = text
	t.Parent = gui
	gui.Parent = parent
	return t
end
World.billboard = billboard

------------------------------------------------------------------------
-- Wände mit Öffnungen (Türen, Fenster)
------------------------------------------------------------------------
type Gap = { at: number, width: number, bottom: number, top: number, kind: string }

local function wall(parent: Instance, a: Vector3, b: Vector3, color: Color3, gaps: { Gap }): CFrame
	local cf0 = CFrame.lookAt(Vector3.new(a.X, FLOOR_Y, a.Z), Vector3.new(b.X, FLOOR_Y, b.Z))
	local len = (Vector3.new(b.X, 0, b.Z) - Vector3.new(a.X, 0, a.Z)).Magnitude
	local function piece(from: number, to: number, y0: number, y1: number)
		if to - from < 0.05 or y1 - y0 < 0.05 then
			return
		end
		part({
			Name = "Wall",
			Size = Vector3.new(1, y1 - y0, to - from),
			CFrame = cf0 * CFrame.new(0, (y0 + y1) / 2, -(from + to) / 2),
			Color = color,
			Material = Enum.Material.Plaster,
			Parent = parent,
		})
	end
	table.sort(gaps, function(x, y)
		return x.at < y.at
	end)
	local cursor = 0
	for _, g in gaps do
		local g0, g1 = g.at - g.width / 2, g.at + g.width / 2
		piece(cursor, g0, 0, WALL_H)
		piece(g0, g1, g.top, WALL_H)
		if g.bottom > 0 then
			piece(g0, g1, 0, g.bottom)
		end
		if g.kind == "window" then
			-- Glas + dunkler Rahmen
			part({
				Name = "Window",
				Size = Vector3.new(0.3, g.top - g.bottom, g.width),
				CFrame = cf0 * CFrame.new(0, (g.bottom + g.top) / 2, -g.at),
				Color = Color3.fromRGB(40, 60, 90),
				Material = Enum.Material.Glass,
				Transparency = 0.55,
				Parent = parent,
			})
			part({
				Size = Vector3.new(1.3, 0.4, g.width + 0.8),
				CFrame = cf0 * CFrame.new(0, g.bottom, -g.at),
				Color = Color3.fromRGB(70, 50, 40),
				Material = Enum.Material.Wood,
				Parent = parent,
			})
		end
		cursor = g1
	end
	piece(cursor, len, 0, WALL_H)
	return cf0
end

------------------------------------------------------------------------
-- Türen, Lichtschalter, Lampen
------------------------------------------------------------------------
World.doors = {}
-- Wird von Main gesetzt: spielt einen Effekt/Sound für alle (art, position)
World.sfx = function(_kind: string, _pos: Vector3?) end
World.rooms = {}
World.power = true

local function makeDoor(parent: Instance, cf0: CFrame, at: number, color: Color3)
	local closed = cf0 * CFrame.new(0, 4.5, -at)
	local door = part({
		Name = "Door",
		Size = Vector3.new(0.4, 9, 5),
		CFrame = closed,
		Color = color,
		Material = Enum.Material.WoodPlanks,
		Parent = parent,
	})
	local knob = part({
		Name = "Knob",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * 0.5,
		CFrame = closed * CFrame.new(0, -0.5, 1.8),
		Color = Color3.fromRGB(200, 170, 80),
		Material = Enum.Material.Metal,
		CanCollide = false,
		Anchored = false,
		Parent = door,
	})
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = door
	weld.Part1 = knob
	weld.Parent = door
	local hinge = closed * CFrame.new(0, 0, -2.5)
	local open = hinge * CFrame.Angles(0, math.rad(95), 0) * CFrame.new(0, 0, 2.5)
	local pp = prompt(door, "Open", "Door", 0, 8)
	local d = { part = door, closedCF = closed, openCF = open, isOpen = false, prompt = pp }
	local function set(isOpen: boolean)
		local changed = d.isOpen ~= isOpen
		d.isOpen = isOpen
		pp.ActionText = isOpen and "Close" or "Open"
		TweenService:Create(door, TweenInfo.new(0.35, Enum.EasingStyle.Quad), { CFrame = isOpen and open or closed }):Play()
		if changed then
			World.sfx("Door", door.Position)
		end
	end
	d.set = set
	pp.Triggered:Connect(function()
		set(not d.isOpen)
	end)
	table.insert(World.doors, d)
	return d
end

local function addLamp(room, pos: Vector3)
	local lamp = part({
		Name = "Lamp",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(2, 2, 2),
		Position = pos,
		Color = Color3.fromRGB(255, 225, 170),
		Material = Enum.Material.Neon,
		CanCollide = false,
		Parent = room.folder,
	})
	part({ Size = Vector3.new(0.2, 1.4, 0.2), Position = pos + Vector3.new(0, 1.4, 0), Color = Color3.fromRGB(40, 40, 40), CanCollide = false, Parent = lamp })
	local light = Instance.new("PointLight")
	light.Range = 32
	light.Brightness = 1.4
	light.Color = Color3.fromRGB(255, 215, 160)
	light.Shadows = true
	light.Parent = lamp
	table.insert(room.lamps, { part = lamp, light = light })
end

-- sichtbarer Lichtzustand: Strom an UND Schalter an
local function applyRoomLight(room)
	local on = World.power and room.lightOn and not room.flickering
	for _, l in room.lamps do
		l.light.Enabled = on
		l.part.Material = on and Enum.Material.Neon or Enum.Material.SmoothPlastic
		l.part.Color = on and Color3.fromRGB(255, 225, 170) or Color3.fromRGB(80, 75, 70)
	end
	if room.switchLed then
		room.switchLed.Color = room.lightOn and Color3.fromRGB(120, 255, 120) or Color3.fromRGB(255, 80, 80)
	end
end

function World.setRoomLight(room, on: boolean)
	room.lightOn = on
	applyRoomLight(room)
end

function World.isLit(room): boolean
	return World.power and room.lightOn and not room.flickering
end

function World.setPower(on: boolean)
	World.power = on
	game.ReplicatedStorage:SetAttribute("Power", on)
	for _, room in World.rooms do
		applyRoomLight(room)
	end
	if World.fuse then
		World.fuse.led.Color = on and Color3.fromRGB(120, 255, 120) or Color3.fromRGB(255, 60, 60)
		World.fuse.prompt.Enabled = not on
	end
end

-- Licht flackern lassen (Geist in der Nähe)
function World.flicker(room, duration: number)
	if room.flickering then
		return
	end
	task.spawn(function()
		local t0 = os.clock()
		while os.clock() - t0 < duration do
			room.flickering = math.random() < 0.55
			applyRoomLight(room)
			task.wait(math.random(4, 12) / 100)
		end
		room.flickering = false
		applyRoomLight(room)
	end)
end

local function makeSwitch(room, cf0: CFrame, at: number)
	-- Schalter auf die Seite der Wand setzen, auf der der Raum liegt
	local a = cf0 * CFrame.new(0.6, 5, -at)
	local b = cf0 * CFrame.new(-0.6, 5, -at)
	local center = (room.min + room.max) / 2
	local cf = ((a.Position - center).Magnitude < (b.Position - center).Magnitude) and a or b
	local plate = part({
		Name = "LightSwitch",
		Size = Vector3.new(0.2, 1.2, 0.8),
		CFrame = cf,
		Color = Color3.fromRGB(235, 230, 220),
		CanCollide = false,
		Parent = room.folder,
	})
	local led = part({ Size = Vector3.new(0.25, 0.3, 0.3), CFrame = cf, Color = Color3.fromRGB(120, 255, 120), Material = Enum.Material.Neon, CanCollide = false, Parent = plate })
	room.switchLed = led
	local pp = prompt(plate, "Light", room.name, 0, 8)
	pp.Triggered:Connect(function()
		World.setRoomLight(room, not room.lightOn)
		World.sfx("Click", plate.Position)
	end)
end

------------------------------------------------------------------------
-- Möbel
------------------------------------------------------------------------
World.tippables = {}

local function furniture(parent: Instance, name: string, x: number, z: number, yaw: number, pieces, tippable: boolean)
	local m = Instance.new("Model")
	m.Name = name
	local base = CFrame.new(x, FLOOR_Y, z) * CFrame.Angles(0, math.rad(yaw), 0)
	local first
	for _, p in pieces do
		-- p = { size, offset (über Boden-Mitte), color, material, shape? }
		local pp = part({
			Size = p[1],
			CFrame = base * CFrame.new(p[2]),
			Color = p[3],
			Material = p[4] or Enum.Material.Wood,
			Parent = m,
		})
		if p[5] then
			pp.Shape = p[5]
		end
		first = first or pp
	end
	m.PrimaryPart = first
	m.WorldPivot = base
	m.Parent = parent
	if tippable then
		table.insert(World.tippables, { model = m, upright = base })
	end
	return m
end

local WOOD = Color3.fromRGB(120, 80, 50)
local DARKWOOD = Color3.fromRGB(70, 45, 30)
local FABRIC = Enum.Material.Fabric

local function chair(parent, x, z, yaw)
	return furniture(parent, "Chair", x, z, yaw, {
		{ Vector3.new(2.2, 0.4, 2.2), Vector3.new(0, 2, 0), WOOD },
		{ Vector3.new(2.2, 3, 0.3), Vector3.new(0, 3.6, 1), WOOD },
		{ Vector3.new(0.3, 2, 0.3), Vector3.new(-0.9, 1, -0.9), DARKWOOD },
		{ Vector3.new(0.3, 2, 0.3), Vector3.new(0.9, 1, -0.9), DARKWOOD },
		{ Vector3.new(0.3, 2, 0.3), Vector3.new(-0.9, 1, 0.9), DARKWOOD },
		{ Vector3.new(0.3, 2, 0.3), Vector3.new(0.9, 1, 0.9), DARKWOOD },
	}, true)
end

local function buildFurniture(f: Instance)
	-- Wohnzimmer (x -30..-6, z 0..40)
	furniture(f, "Sofa", -18, 33, 180, {
		{ Vector3.new(10, 2, 4), Vector3.new(0, 1, 0), Color3.fromRGB(110, 40, 50), FABRIC },
		{ Vector3.new(10, 3, 1), Vector3.new(0, 3, 1.6), Color3.fromRGB(100, 35, 45), FABRIC },
		{ Vector3.new(1, 3, 4), Vector3.new(-4.6, 2, 0), Color3.fromRGB(100, 35, 45), FABRIC },
		{ Vector3.new(1, 3, 4), Vector3.new(4.6, 2, 0), Color3.fromRGB(100, 35, 45), FABRIC },
	}, false)
	furniture(f, "Rug", -18, 22, 0, { { Vector3.new(12, 0.1, 9), Vector3.new(0, 0.05, 0), Color3.fromRGB(90, 60, 110), FABRIC } }, false)
	furniture(f, "Coffee Table", -18, 23, 0, {
		{ Vector3.new(5, 0.4, 3), Vector3.new(0, 2, 0), WOOD },
		{ Vector3.new(4.4, 1.8, 2.4), Vector3.new(0, 0.9, 0), DARKWOOD },
	}, true)
	furniture(f, "Armchair", -26, 22, 90, {
		{ Vector3.new(4, 2, 4), Vector3.new(0, 1, 0), Color3.fromRGB(60, 80, 110), FABRIC },
		{ Vector3.new(4, 3, 1), Vector3.new(0, 3, 1.6), Color3.fromRGB(50, 70, 100), FABRIC },
	}, true)
	furniture(f, "TV Stand", -18, 2, 0, {
		{ Vector3.new(8, 2.5, 2), Vector3.new(0, 1.25, 0), DARKWOOD },
		{ Vector3.new(6, 3.5, 0.4), Vector3.new(0, 4.3, 0), Color3.fromRGB(20, 20, 25), Enum.Material.SmoothPlastic },
	}, false)
	furniture(f, "Bookshelf", -28.6, 10, 90, {
		{ Vector3.new(6, 9, 1.8), Vector3.new(0, 4.5, 0), DARKWOOD },
		{ Vector3.new(5.4, 1.4, 1.2), Vector3.new(0, 6.5, -0.4), Color3.fromRGB(140, 40, 40), Enum.Material.Fabric },
		{ Vector3.new(5.4, 1.4, 1.2), Vector3.new(0, 3.5, -0.4), Color3.fromRGB(40, 70, 120), Enum.Material.Fabric },
	}, false)
	furniture(f, "Floor Lamp", -9, 37, 0, {
		{ Vector3.new(1.5, 0.3, 1.5), Vector3.new(0, 0.15, 0), Color3.fromRGB(40, 40, 40), Enum.Material.Metal },
		{ Vector3.new(0.3, 6, 0.3), Vector3.new(0, 3, 0), Color3.fromRGB(40, 40, 40), Enum.Material.Metal },
		{ Vector3.new(2, 1.5, 2), Vector3.new(0, 6.5, 0), Color3.fromRGB(230, 210, 170), FABRIC },
	}, true)
	furniture(f, "Side Table", -27, 36, 0, {
		{ Vector3.new(2.5, 0.3, 2.5), Vector3.new(0, 2.5, 0), WOOD },
		{ Vector3.new(0.6, 2.4, 0.6), Vector3.new(0, 1.2, 0), DARKWOOD },
	}, true)
	-- Küche (x 6..30, z 0..22)
	furniture(f, "Counter", 28.4, 12, 90, {
		{ Vector3.new(14, 3.6, 3), Vector3.new(0, 1.8, 0), Color3.fromRGB(230, 230, 225), Enum.Material.SmoothPlastic },
		{ Vector3.new(14.2, 0.3, 3.2), Vector3.new(0, 3.75, 0), Color3.fromRGB(60, 60, 65), Enum.Material.Marble },
	}, false)
	furniture(f, "Fridge", 27.6, 2.4, 0, {
		{ Vector3.new(4, 8, 3), Vector3.new(0, 4, 0), Color3.fromRGB(210, 215, 220), Enum.Material.Metal },
	}, false)
	furniture(f, "Kitchen Table", 16, 11, 0, {
		{ Vector3.new(6, 0.4, 4), Vector3.new(0, 3, 0), WOOD },
		{ Vector3.new(0.4, 2.8, 0.4), Vector3.new(-2.6, 1.4, -1.6), DARKWOOD },
		{ Vector3.new(0.4, 2.8, 0.4), Vector3.new(2.6, 1.4, -1.6), DARKWOOD },
		{ Vector3.new(0.4, 2.8, 0.4), Vector3.new(-2.6, 1.4, 1.6), DARKWOOD },
		{ Vector3.new(0.4, 2.8, 0.4), Vector3.new(2.6, 1.4, 1.6), DARKWOOD },
	}, true)
	chair(f, 16, 7.5, 180)
	chair(f, 16, 14.5, 0)
	chair(f, 11.5, 11, 270)
	furniture(f, "Trash Can", 9, 19.5, 0, {
		{ Vector3.new(1.8, 2.6, 1.8), Vector3.new(0, 1.3, 0), Color3.fromRGB(70, 90, 70), Enum.Material.Metal, Enum.PartType.Cylinder },
	}, true)
	-- Schlafzimmer (x 6..30, z 22..40)
	furniture(f, "Bed", 25.5, 31, 0, {
		{ Vector3.new(7, 2, 10), Vector3.new(0, 1, 0), DARKWOOD },
		{ Vector3.new(6.6, 0.8, 9.6), Vector3.new(0, 2.4, 0), Color3.fromRGB(220, 220, 230), FABRIC },
		{ Vector3.new(6.6, 0.6, 5), Vector3.new(0, 2.9, -2), Color3.fromRGB(90, 70, 130), FABRIC },
		{ Vector3.new(7, 4, 0.6), Vector3.new(0, 2, 4.8), DARKWOOD },
	}, false)
	furniture(f, "Wardrobe", 17, 38.6, 0, {
		{ Vector3.new(6, 9, 2.4), Vector3.new(0, 4.5, 0), Color3.fromRGB(90, 60, 40) },
	}, false)
	furniture(f, "Nightstand", 27, 24.5, 0, {
		{ Vector3.new(2.4, 2.4, 2), Vector3.new(0, 1.2, 0), WOOD },
	}, true)
	furniture(f, "Desk", 11, 24.6, 0, {
		{ Vector3.new(5, 0.4, 2.4), Vector3.new(0, 3, 0), WOOD },
		{ Vector3.new(0.4, 2.8, 2.2), Vector3.new(-2.2, 1.4, 0), DARKWOOD },
		{ Vector3.new(0.4, 2.8, 2.2), Vector3.new(2.2, 1.4, 0), DARKWOOD },
	}, true)
	chair(f, 11, 27.5, 0)
	-- Flur (x -6..6, z 0..40)
	furniture(f, "Coat Rack", -4.5, 3, 0, {
		{ Vector3.new(1.6, 0.3, 1.6), Vector3.new(0, 0.15, 0), DARKWOOD },
		{ Vector3.new(0.4, 7, 0.4), Vector3.new(0, 3.5, 0), DARKWOOD },
		{ Vector3.new(2.4, 0.3, 0.3), Vector3.new(0, 6.6, 0), DARKWOOD },
	}, true)
	furniture(f, "Plant", 4.4, 3, 0, {
		{ Vector3.new(1.8, 1.8, 1.8), Vector3.new(0, 0.9, 0), Color3.fromRGB(170, 90, 60), Enum.Material.Slate },
		{ Vector3.new(3, 3, 3), Vector3.new(0, 3.2, 0), Color3.fromRGB(60, 120, 60), Enum.Material.LeafyGrass, Enum.PartType.Ball },
	}, true)
	furniture(f, "Hall Table", 3.8, 37, 0, {
		{ Vector3.new(3, 0.3, 1.6), Vector3.new(0, 3, 0), WOOD },
		{ Vector3.new(2.6, 2.8, 1.2), Vector3.new(0, 1.4, 0), DARKWOOD },
	}, true)
end

------------------------------------------------------------------------
-- Aufbau
------------------------------------------------------------------------
function World.build()
	local root = Instance.new("Folder")
	root.Name = "JanitorWorld"
	root.Parent = workspace
	local old = workspace:FindFirstChild("Baseplate")
	if old then
		old:Destroy()
	end

	-- Nacht-Stimmung (auch wenn die Skripte von Hand in Studio eingefügt wurden)
	Lighting.ClockTime = 0
	Lighting.Brightness = 1
	Lighting.Ambient = Color3.fromRGB(18, 18, 28)
	Lighting.OutdoorAmbient = Color3.fromRGB(40, 40, 62)
	Lighting.EnvironmentDiffuseScale = 0.4
	Lighting.GlobalShadows = true
	Lighting.FogColor = Color3.fromRGB(20, 22, 40)
	Lighting.FogStart = 60
	Lighting.FogEnd = 320
	local atmo = Instance.new("Atmosphere")
	atmo.Density = 0.38
	atmo.Color = Color3.fromRGB(60, 70, 110)
	atmo.Decay = Color3.fromRGB(30, 30, 60)
	atmo.Haze = 1.5
	atmo.Glare = 0
	atmo.Parent = Lighting
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Contrast = 0.12
	cc.Saturation = -0.05
	cc.TintColor = Color3.fromRGB(220, 225, 255)
	cc.Parent = Lighting
	local bloom = Instance.new("BloomEffect")
	bloom.Intensity = 0.6
	bloom.Size = 24
	bloom.Threshold = 1.4
	bloom.Parent = Lighting

	-- Boden, Straße, Weg
	part({ Name = "Ground", Size = Vector3.new(700, 1, 700), Position = Vector3.new(0, 0, 0), Color = Color3.fromRGB(45, 70, 40), Material = Enum.Material.Grass, Parent = root })
	part({ Name = "Street", Size = Vector3.new(700, 0.2, 22), Position = Vector3.new(0, 0.6, -50), Color = Color3.fromRGB(45, 45, 50), Material = Enum.Material.Asphalt, Parent = root })
	for x = -340, 340, 20 do
		part({ Size = Vector3.new(8, 0.05, 0.6), Position = Vector3.new(x, 0.72, -50), Color = Color3.fromRGB(230, 210, 120), Material = Enum.Material.SmoothPlastic, CanCollide = false, Parent = root })
	end
	part({ Name = "Sidewalk", Size = Vector3.new(700, 0.4, 6), Position = Vector3.new(0, 0.7, -36), Color = Color3.fromRGB(120, 120, 125), Material = Enum.Material.Concrete, Parent = root })
	part({ Name = "Path", Size = Vector3.new(5, 0.3, 32), Position = Vector3.new(0, 0.6, -17), Color = Color3.fromRGB(110, 100, 95), Material = Enum.Material.Cobblestone, Parent = root })

	-- Zaun vor dem Haus
	for x = -44, 44, 4 do
		if math.abs(x) > 3 then
			part({ Size = Vector3.new(0.5, 4, 0.5), Position = Vector3.new(x, 2.5, -27), Color = Color3.fromRGB(30, 30, 35), Material = Enum.Material.Metal, Parent = root })
		end
	end
	for _, sx in { -1, 1 } do
		part({ Size = Vector3.new(41, 0.3, 0.3), Position = Vector3.new(sx * 23.5, 4, -27), Color = Color3.fromRGB(30, 30, 35), Material = Enum.Material.Metal, Parent = root })
	end

	-- Kahle Bäume und Grabsteine im Garten
	local rng = Random.new(13)
	for _, pos in { Vector3.new(-40, 0, -12), Vector3.new(42, 0, -8), Vector3.new(-48, 0, 30), Vector3.new(50, 0, 40), Vector3.new(-20, 0, 60), Vector3.new(25, 0, 62) } do
		local h = rng:NextNumber(14, 22)
		part({ Size = Vector3.new(1.6, h, 1.6), Position = pos + Vector3.new(0, h / 2, 0), Color = Color3.fromRGB(40, 32, 28), Material = Enum.Material.Wood, Parent = root })
		for i = 1, 4 do
			local a = i * math.pi / 2 + rng:NextNumber(-0.4, 0.4)
			local len = rng:NextNumber(5, 8)
			local from = pos + Vector3.new(0, h * rng:NextNumber(0.6, 0.95), 0)
			local to = from + Vector3.new(math.cos(a) * len, len * 0.6, math.sin(a) * len)
			part({ Size = Vector3.new(0.6, 0.6, len), CFrame = CFrame.lookAt((from + to) / 2, to), Color = Color3.fromRGB(40, 32, 28), Material = Enum.Material.Wood, Parent = root })
		end
	end
	for i = 1, 5 do
		local pos = Vector3.new(-40 + i * 6, 0, 52 + rng:NextNumber(-2, 2))
		part({ Size = Vector3.new(2.5, 3.5, 0.8), Position = pos + Vector3.new(0, 2.2, 0), Color = Color3.fromRGB(110, 110, 115), Material = Enum.Material.Slate, Parent = root })
	end

	-- Straßenlaternen beim Van, damit die Basis nie ganz dunkel ist
	for _, x in { -22, 22 } do
		part({ Size = Vector3.new(0.8, 14, 0.8), Position = Vector3.new(x, 7.5, -38), Color = Color3.fromRGB(30, 30, 35), Material = Enum.Material.Metal, Parent = root })
		local bulb = part({ Size = Vector3.new(2, 1, 2), Position = Vector3.new(x, 14.5, -38), Color = Color3.fromRGB(255, 220, 160), Material = Enum.Material.Neon, Parent = root })
		local l = Instance.new("PointLight")
		l.Range = 40
		l.Brightness = 1.6
		l.Color = Color3.fromRGB(255, 210, 150)
		l.Shadows = true
		l.Parent = bulb
	end

	World.buildVan(root)
	World.buildHouse(root)

	local tasks = Instance.new("Folder")
	tasks.Name = "Tasks"
	tasks.Parent = root
	World.root = root
	World.tasksFolder = tasks
	return World
end

------------------------------------------------------------------------
-- Einsatzwagen + Basis (Safezone)
------------------------------------------------------------------------
-- Safezone: alles in diesem Rechteck zählt als "im Van"
World.safeMin = Vector3.new(-20, -10, -58)
World.safeMax = Vector3.new(20, 40, -24)

function World.inSafeZone(pos: Vector3): boolean
	return pos.X > World.safeMin.X and pos.X < World.safeMax.X and pos.Z > World.safeMin.Z and pos.Z < World.safeMax.Z and pos.Y < World.safeMax.Y
end

function World.inDropZone(pos: Vector3): boolean
	local c = World.dropZone.Position
	return math.abs(pos.X - c.X) < 6 and math.abs(pos.Z - c.Z) < 6 and pos.Y < c.Y + 10
end

function World.buildVan(root: Instance)
	local van = Instance.new("Model")
	van.Name = "Van"
	van.Parent = root
	local white = Color3.fromRGB(225, 228, 232)
	local body = part({ Name = "Body", Size = Vector3.new(20, 8, 9), Position = Vector3.new(-2, 5.4, -47), Color = white, Material = Enum.Material.Metal, Parent = van })
	part({ Name = "Cabin", Size = Vector3.new(6, 5.5, 9), Position = Vector3.new(11, 4.15, -47), Color = white, Material = Enum.Material.Metal, Parent = van })
	part({ Size = Vector3.new(0.3, 2.6, 8), Position = Vector3.new(14.1, 5, -47), Color = Color3.fromRGB(20, 30, 40), Material = Enum.Material.Glass, Transparency = 0.2, Parent = van })
	part({ Size = Vector3.new(20.2, 1, 9.2), Position = Vector3.new(-2, 4, -47), Color = Color3.fromRGB(70, 200, 110), Material = Enum.Material.SmoothPlastic, Parent = van })
	for _, x in { -8, 6 } do
		for _, z in { -51.6, -42.4 } do
			part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(1.4, 3.4, 3.4), CFrame = CFrame.new(x, 1.7, z) * CFrame.Angles(0, math.rad(90), 0), Color = Color3.fromRGB(25, 25, 25), Parent = van })
		end
	end
	-- grünes Blaulicht auf dem Dach
	local siren = part({ Size = Vector3.new(3, 0.8, 1.2), Position = Vector3.new(4, 9.8, -47), Color = Color3.fromRGB(80, 255, 120), Material = Enum.Material.Neon, Parent = van })
	local sl = Instance.new("PointLight")
	sl.Color = siren.Color
	sl.Range = 18
	sl.Brightness = 2
	sl.Parent = siren
	-- Logo auf der Seite (zur Straße und zum Haus)
	for _, face in { Enum.NormalId.Back, Enum.NormalId.Front } do
		local sg = Instance.new("SurfaceGui")
		sg.Face = face
		sg.CanvasSize = Vector2.new(800, 320)
		sg.LightInfluence = 0.3
		sg.Parent = body
		local t = Instance.new("TextLabel")
		t.Size = UDim2.fromScale(1, 0.7)
		t.BackgroundTransparency = 1
		t.Font = Enum.Font.Creepster
		t.TextScaled = true
		t.TextColor3 = Color3.fromRGB(40, 160, 80)
		t.Text = "PARANORMAL\nJANITORS"
		t.Parent = sg
		local s = Instance.new("TextLabel")
		s.Position = UDim2.fromScale(0, 0.7)
		s.Size = UDim2.fromScale(1, 0.25)
		s.BackgroundTransparency = 1
		s.Font = Enum.Font.FredokaOne
		s.TextScaled = true
		s.TextColor3 = Color3.fromRGB(60, 60, 70)
		s.Text = "👻 We clean what others fear 🧹"
		s.Parent = sg
	end

	-- Basis-Fläche zwischen Van und Garten
	part({ Name = "Base", Size = Vector3.new(40, 0.4, 12), Position = Vector3.new(0, 0.8, -36), Color = Color3.fromRGB(70, 75, 85), Material = Enum.Material.DiamondPlate, Parent = root })

	-- Spawn
	local spawn = Instance.new("SpawnLocation")
	spawn.Anchored = true
	spawn.Size = Vector3.new(8, 0.4, 6)
	spawn.Position = Vector3.new(-2, 1.1, -36)
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.Duration = 0
	spawn.Parent = root
	World.spawn = spawn

	-- Ausrüstungsspind
	local locker = part({ Name = "Locker", Size = Vector3.new(4, 8, 2.4), Position = Vector3.new(-14, 5, -41), Color = Color3.fromRGB(60, 110, 160), Material = Enum.Material.Metal, Parent = root })
	for i = -1, 1, 2 do
		part({ Size = Vector3.new(0.2, 6.5, 0.15), Position = Vector3.new(-14 + i * 0.05, 5, -39.75), Color = Color3.fromRGB(30, 50, 80), Parent = locker })
	end
	local lp = prompt(locker, "Gear up", "Equipment Locker", 0, 10)
	lp:SetAttribute("OpenUI", "Locker")
	billboard(locker, "🧰 LOCKER", UDim2.fromOffset(160, 40), Vector3.new(0, 5.5, 0), Color3.fromRGB(140, 200, 255))
	World.locker = locker

	-- Upgrade-Terminal
	local terminal = part({ Name = "Terminal", Size = Vector3.new(3, 5, 2), Position = Vector3.new(-8, 3.5, -40.5), Color = Color3.fromRGB(40, 40, 45), Material = Enum.Material.Metal, Parent = root })
	local screen = part({ Size = Vector3.new(2.6, 2, 0.2), CFrame = CFrame.new(-8, 5, -39.45) * CFrame.Angles(math.rad(-15), 0, 0), Color = Color3.fromRGB(40, 255, 140), Material = Enum.Material.Neon, Parent = terminal })
	local sg = Instance.new("SurfaceGui")
	sg.Face = Enum.NormalId.Back
	sg.CanvasSize = Vector2.new(260, 200)
	sg.Parent = screen
	local st = Instance.new("TextLabel")
	st.Size = UDim2.fromScale(1, 1)
	st.BackgroundColor3 = Color3.fromRGB(10, 30, 20)
	st.Font = Enum.Font.Code
	st.TextScaled = true
	st.TextColor3 = Color3.fromRGB(80, 255, 140)
	st.Text = "UPGRADES\n> _"
	st.Parent = sg
	local tp = prompt(terminal, "Upgrades", "Van Terminal", 0, 10)
	tp:SetAttribute("OpenUI", "Shop")
	billboard(terminal, "💲 UPGRADES", UDim2.fromOffset(170, 40), Vector3.new(0, 4.5, 0), Color3.fromRGB(120, 255, 160))
	World.terminal = terminal

	-- Start-/Abfahrt-Knopf
	local pillar = part({ Size = Vector3.new(2, 4, 2), Position = Vector3.new(2, 2.8, -40.5), Color = Color3.fromRGB(50, 50, 55), Material = Enum.Material.Metal, Parent = root })
	local button = part({ Name = "StartButton", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.8, 2.4, 2.4), CFrame = CFrame.new(2, 5.2, -40.5) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(255, 50, 50), Material = Enum.Material.Neon, Parent = pillar })
	World.startPrompt = prompt(button, "Start shift", "Big Red Button", 0.5, 10)
	World.startLabel = billboard(button, "▶ START", UDim2.fromOffset(170, 40), Vector3.new(0, 3, 0), Color3.fromRGB(255, 120, 120))

	-- Abgabezone für verfluchte Gegenstände
	local drop = part({ Name = "DropZone", Size = Vector3.new(12, 0.3, 12), Position = Vector3.new(12, 1.05, -36), Color = Color3.fromRGB(60, 255, 120), Material = Enum.Material.Neon, Transparency = 0.45, CanCollide = false, Parent = root })
	billboard(drop, "📦 DROP CURSED ITEMS HERE", UDim2.fromOffset(300, 50), Vector3.new(0, 5, 0), Color3.fromRGB(120, 255, 160))
	local glow = Instance.new("PointLight")
	glow.Color = drop.Color
	glow.Range = 14
	glow.Parent = drop
	World.dropZone = drop
end

------------------------------------------------------------------------
-- Spukhaus
------------------------------------------------------------------------
function World.buildHouse(root: Instance)
	local house = Instance.new("Folder")
	house.Name = "House"
	house.Parent = root
	local walls = Instance.new("Folder")
	walls.Name = "Walls"
	walls.Parent = house
	local floors = Instance.new("Folder")
	floors.Name = "Floors"
	floors.Parent = house
	World.house = house
	World.walls = walls
	World.floors = floors

	local defs = {
		{ name = "Hallway", min = Vector3.new(-6, 0, 0), max = Vector3.new(6, 0, 40), mat = Enum.Material.WoodPlanks, color = Color3.fromRGB(120, 85, 60), wall = Color3.fromRGB(150, 140, 120) },
		{ name = "Living Room", min = Vector3.new(-30, 0, 0), max = Vector3.new(-6, 0, 40), mat = Enum.Material.Carpet, color = Color3.fromRGB(110, 70, 70), wall = Color3.fromRGB(120, 130, 110) },
		{ name = "Kitchen", min = Vector3.new(6, 0, 0), max = Vector3.new(30, 0, 22), mat = Enum.Material.CeramicTiles, color = Color3.fromRGB(200, 200, 190), wall = Color3.fromRGB(170, 160, 120) },
		{ name = "Bedroom", min = Vector3.new(6, 0, 22), max = Vector3.new(30, 0, 40), mat = Enum.Material.Carpet, color = Color3.fromRGB(70, 80, 110), wall = Color3.fromRGB(130, 110, 140) },
	}
	for i, d in defs do
		local folder = Instance.new("Folder")
		folder.Name = d.name
		folder.Parent = house
		local size = d.max - d.min
		local center = (d.min + d.max) / 2
		part({ Name = "Floor", Size = Vector3.new(size.X, 1, size.Z), Position = Vector3.new(center.X, FLOOR_Y - 0.5, center.Z), Color = d.color, Material = d.mat, Parent = floors })
		local room = { index = i, name = d.name, min = d.min, max = d.max, center = Vector3.new(center.X, FLOOR_Y, center.Z), folder = folder, lamps = {}, lightOn = true, flickering = false, door = nil }
		World.rooms[i] = room
	end
	local hall, living, kitchen, bedroom = World.rooms[1], World.rooms[2], World.rooms[3], World.rooms[4]

	local outer = Color3.fromRGB(95, 85, 100)
	local function win(at: number): Gap
		return { at = at, width = 6, bottom = 4, top = 10, kind = "window" }
	end
	local function doorGap(at: number): Gap
		return { at = at, width = 5, bottom = 0, top = 9, kind = "door" }
	end
	-- Außenwände
	local front = wall(walls, Vector3.new(-30.5, 0, 0), Vector3.new(30.5, 0, 0), outer, { doorGap(30.5), win(12.5), win(48.5) })
	wall(walls, Vector3.new(-30.5, 0, 40), Vector3.new(30.5, 0, 40), outer, { win(12.5), win(48.5) })
	wall(walls, Vector3.new(-30, 0, -0.5), Vector3.new(-30, 0, 40.5), outer, { win(20.5) })
	wall(walls, Vector3.new(30, 0, -0.5), Vector3.new(30, 0, 40.5), outer, { win(11.5), win(31.5) })
	-- Innenwände
	local wl = wall(walls, Vector3.new(-6, 0, 0), Vector3.new(-6, 0, 40), Color3.fromRGB(140, 135, 120), { doorGap(20) })
	local wr = wall(walls, Vector3.new(6, 0, 0), Vector3.new(6, 0, 40), Color3.fromRGB(140, 135, 120), { doorGap(11), doorGap(31) })
	wall(walls, Vector3.new(6, 0, 22), Vector3.new(30, 0, 22), Color3.fromRGB(140, 135, 120), {})

	-- Türen
	local doorColor = Color3.fromRGB(90, 60, 45)
	World.frontDoor = makeDoor(house, front, 30.5, Color3.fromRGB(60, 30, 40))
	makeDoor(house, wl, 20, doorColor)
	makeDoor(house, wr, 11, doorColor)
	makeDoor(house, wr, 31, doorColor)
	-- Durchgangspunkte für den Geist (Raumseite / Flurseite)
	living.door = { inner = Vector3.new(-9, FLOOR_Y, 20), outer = Vector3.new(-3, FLOOR_Y, 20) }
	kitchen.door = { inner = Vector3.new(9, FLOOR_Y, 11), outer = Vector3.new(3, FLOOR_Y, 11) }
	bedroom.door = { inner = Vector3.new(9, FLOOR_Y, 31), outer = Vector3.new(3, FLOOR_Y, 31) }

	-- Lichtschalter neben den Türen
	makeSwitch(hall, front, 30.5 + 4)
	makeSwitch(living, wl, 20 + 4)
	makeSwitch(kitchen, wr, 11 - 4)
	makeSwitch(bedroom, wr, 31 + 4)

	-- Lampen
	addLamp(hall, Vector3.new(0, 12.6, 10))
	addLamp(hall, Vector3.new(0, 12.6, 30))
	addLamp(living, Vector3.new(-18, 12.6, 20))
	addLamp(kitchen, Vector3.new(18, 12.6, 11))
	addLamp(bedroom, Vector3.new(18, 12.6, 31))

	-- Decke und Dach
	part({ Name = "Ceiling", Size = Vector3.new(61, 1, 41), Position = Vector3.new(0, FLOOR_Y + WALL_H + 0.5, 20), Color = Color3.fromRGB(90, 85, 80), Material = Enum.Material.Plaster, Parent = walls })
	local rise, run = 10, 21.5
	local angle = math.atan2(rise, run)
	local slope = math.sqrt(rise * rise + run * run) + 0.8
	local roofY = FLOOR_Y + WALL_H + 1
	part({ Name = "Roof", Size = Vector3.new(64, 1, slope), CFrame = CFrame.new(0, roofY + rise / 2, -1.5 + run / 2) * CFrame.Angles(-angle, 0, 0), Color = Color3.fromRGB(60, 40, 45), Material = Enum.Material.RoofShingles, Parent = walls })
	part({ Name = "Roof", Size = Vector3.new(64, 1, slope), CFrame = CFrame.new(0, roofY + rise / 2, 41.5 - run / 2) * CFrame.Angles(angle, 0, 0), Color = Color3.fromRGB(60, 40, 45), Material = Enum.Material.RoofShingles, Parent = walls })
	-- Giebel
	for _, x in { -30, 30 } do
		local w = Instance.new("WedgePart")
		w.Anchored = true
		w.Size = Vector3.new(1, rise, run)
		w.CFrame = CFrame.new(x, roofY + rise / 2, 20 - run / 2)
		w.Color = outer
		w.Material = Enum.Material.Plaster
		w.Parent = walls
		local w2 = w:Clone()
		w2.CFrame = CFrame.new(x, roofY + rise / 2, 20 + run / 2) * CFrame.Angles(0, math.rad(180), 0)
		w2.Parent = walls
	end
	-- Treppe zur Haustür und Vordach
	part({ Size = Vector3.new(8, 0.5, 3), Position = Vector3.new(0, 0.55, -1.8), Color = Color3.fromRGB(100, 95, 90), Material = Enum.Material.Concrete, Parent = house })
	local porchLight = part({ Size = Vector3.new(0.8, 1, 0.8), Position = Vector3.new(3.6, 10, -0.9), Color = Color3.fromRGB(255, 190, 110), Material = Enum.Material.Neon, Parent = house })
	local pl = Instance.new("PointLight")
	pl.Color = Color3.fromRGB(255, 170, 90)
	pl.Range = 16
	pl.Brightness = 0.9
	pl.Parent = porchLight
	World.porchLight = pl

	-- Sicherungskasten im Flur
	local box = part({ Name = "FuseBox", Size = Vector3.new(0.6, 3, 2.4), Position = Vector3.new(5.2, 5.5, 37), Color = Color3.fromRGB(110, 115, 120), Material = Enum.Material.Metal, Parent = house })
	local led = part({ Size = Vector3.new(0.7, 0.4, 0.4), Position = Vector3.new(5.1, 6.6, 37), Color = Color3.fromRGB(120, 255, 120), Material = Enum.Material.Neon, Parent = box })
	local fp = prompt(box, "Restore power", "Fuse Box", 1.5, 8)
	fp.Enabled = false
	billboard(box, "⚡ FUSE BOX", UDim2.fromOffset(140, 36), Vector3.new(0, 3, 0), Color3.fromRGB(255, 230, 120)).Parent.MaxDistance = 40
	World.fuse = { part = box, led = led, prompt = fp }
	fp.Triggered:Connect(function()
		World.setPower(true)
		World.sfx("PowerOn", box.Position)
	end)

	buildFurniture(house)
	World.setPower(true)
end

-- Welcher Raum ist an dieser Stelle? (nil = draußen)
function World.roomAt(pos: Vector3)
	if pos.Y > FLOOR_Y + WALL_H then
		return nil
	end
	for _, room in World.rooms do
		if pos.X >= room.min.X and pos.X <= room.max.X and pos.Z >= room.min.Z and pos.Z <= room.max.Z then
			return room
		end
	end
	return nil
end

function World.randomPointIn(room, margin: number?): Vector3
	local m = margin or 2.5
	return Vector3.new(math.random() * (room.max.X - room.min.X - 2 * m) + room.min.X + m, FLOOR_Y, math.random() * (room.max.Z - room.min.Z - 2 * m) + room.min.Z + m)
end

-- Haus für eine neue Runde: Türen zu, zufällige Lichter, Strom an, Möbel aufrecht
function World.resetHouse()
	for _, d in World.doors do
		d.set(false)
	end
	for i, room in World.rooms do
		room.lightOn = i == 1 or math.random() < 0.4
	end
	World.setPower(true)
end

return World
