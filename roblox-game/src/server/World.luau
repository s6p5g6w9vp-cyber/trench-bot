-- Baut die komplette Welt per Code: Spielfeld, Grundstücke, Spawn, Bestenliste.
-- So läuft das Spiel in einer leeren Baseplate ohne gebaute Modelle.
local Lighting = game:GetService("Lighting")
local CollectionService = game:GetService("CollectionService")

local Config = require(game.ReplicatedStorage.Shared.Config)

local World = {}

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

local function label(parent: Instance, text: string, size: UDim2, offset: Vector3)
	local gui = Instance.new("BillboardGui")
	gui.Size = size
	gui.StudsOffset = offset
	gui.AlwaysOnTop = false
	gui.MaxDistance = 250
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextColor3 = Color3.new(1, 1, 1)
	t.TextStrokeTransparency = 0
	t.Text = text
	t.Parent = gui
	gui.Parent = parent
	return t
end

local PLOT_COLORS = {
	Color3.fromRGB(255, 120, 180),
	Color3.fromRGB(100, 190, 255),
	Color3.fromRGB(255, 190, 60),
	Color3.fromRGB(140, 220, 100),
	Color3.fromRGB(190, 130, 255),
	Color3.fromRGB(255, 130, 90),
	Color3.fromRGB(80, 220, 200),
	Color3.fromRGB(255, 230, 90),
}

local function prompt(parent: Instance, actionText: string, objectText: string, attr: string, value: string)
	local pp = Instance.new("ProximityPrompt")
	pp.ActionText = actionText
	pp.ObjectText = objectText
	pp.HoldDuration = 0
	pp.MaxActivationDistance = 14
	pp.RequiresLineOfSight = false
	pp:SetAttribute(attr, value)
	pp.Parent = parent
	return pp
end

local function cyl(parent: Instance, h: number, d: number, cf: CFrame, color: Color3, material: Enum.Material?): Part
	return part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(h, d, d),
		CFrame = cf * CFrame.Angles(0, 0, math.rad(90)),
		Color = color,
		Material = material or Enum.Material.SmoothPlastic,
		Parent = parent,
	})
end

-- Die Fusionsmaschine in der Mitte: das Wahrzeichen des Spiels. E drücken = alles fusionieren.
function World.buildMachine(root: Instance)
	local m = Instance.new("Model")
	m.Name = "FusionMachine"
	m.Parent = root
	local steel = Color3.fromRGB(200, 200, 215)
	cyl(m, 3, 30, CFrame.new(0, 1.5, 0), Color3.fromRGB(70, 45, 120))
	cyl(m, 1, 31, CFrame.new(0, 2.6, 0), Color3.fromRGB(120, 255, 160), Enum.Material.Neon)
	cyl(m, 4, 20, CFrame.new(0, 5, 0), steel, Enum.Material.DiamondPlate)
	-- Glastank mit leuchtendem Schleim und schwebenden Schleimen
	local tank = part({ Name = "Tank", Shape = Enum.PartType.Ball, Size = Vector3.one * 20, Position = Vector3.new(0, 16, 0), Color = Color3.fromRGB(200, 240, 255), Material = Enum.Material.Glass, Transparency = 0.6, Parent = m })
	tank.CanCollide = false
	local goo = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 15, Position = Vector3.new(0, 14, 0), Color = Color3.fromRGB(110, 255, 150), Material = Enum.Material.Neon, Transparency = 0.35, Parent = m })
	goo.CanCollide = false
	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(120, 255, 160)
	glow.Range = 30
	glow.Brightness = 2
	glow.Parent = goo
	local bub = Instance.new("ParticleEmitter")
	bub.Shape = Enum.ParticleEmitterShape.Sphere
	bub.Rate = 20
	bub.Speed = NumberRange.new(2, 4)
	bub.Lifetime = NumberRange.new(1, 2)
	bub.Size = NumberSequence.new(0.6, 0)
	bub.Color = ColorSequence.new(Color3.fromRGB(220, 255, 230))
	bub.LightEmission = 1
	bub.EmissionDirection = Enum.NormalId.Top
	bub.Parent = goo
	for i, tier in { 1, 4, 7, 11 } do
		local a = i * math.pi / 2
		local sl = World.makeSlime(tier, 3.2)
		sl.CFrame = CFrame.new(math.cos(a) * 4, 15 + (i % 2) * 3, math.sin(a) * 4)
		sl.Parent = m
		CollectionService:AddTag(sl, "Bouncy")
	end
	-- Deckel und Antenne
	cyl(m, 3, 9, CFrame.new(0, 26.5, 0), steel, Enum.Material.DiamondPlate)
	cyl(m, 6, 1, CFrame.new(0, 31, 0), steel, Enum.Material.Metal)
	local tip = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 3, Position = Vector3.new(0, 34.5, 0), Color = Color3.fromRGB(255, 120, 220), Material = Enum.Material.Neon, Parent = m })
	local tl = Instance.new("PointLight")
	tl.Color = tip.Color
	tl.Range = 20
	tl.Parent = tip
	-- Vier bunte Rohre, die in den Tank führen
	local pipeColors = { Color3.fromRGB(255, 90, 160), Color3.fromRGB(90, 200, 255), Color3.fromRGB(255, 210, 60), Color3.fromRGB(170, 120, 255) }
	for i, col in pipeColors do
		local a = i * math.pi / 2 + math.pi / 4
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		local from = dir * 16 + Vector3.new(0, 3, 0)
		local to = dir * 8 + Vector3.new(0, 15, 0)
		part({ Size = Vector3.new(2.4, 2.4, (to - from).Magnitude + 2), CFrame = CFrame.lookAt((from + to) / 2, to), Color = col, Material = Enum.Material.Neon, Parent = m })
		part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 4, Position = from, Color = steel, Material = Enum.Material.Metal, Parent = m })
	end
	local anchor = part({ Name = "FusePrompt", Size = Vector3.new(1, 1, 1), Position = Vector3.new(0, 4, 15), Transparency = 1, CanCollide = false, Parent = m })
	prompt(anchor, "Fuse all slimes", "Fusion Machine", "Action", "Merge")
	local sign = label(anchor, "🧬 FUSION MACHINE\n2 same = 1 better!", UDim2.fromOffset(260, 70), Vector3.new(0, 6, 0))
	sign.TextColor3 = Color3.fromRGB(150, 255, 170)
end

-- Verkaufsstände rund um die Maschine: öffnen die passenden Menüs
function World.buildStalls(root: Instance)
	local stalls = {
		{ title = "⚡ UPGRADES", panel = "Upgrades", color = Color3.fromRGB(80, 170, 255), angle = math.rad(210), mascot = 2 },
		{ title = "🎁 SHOP", panel = "Shop", color = Color3.fromRGB(255, 110, 170), angle = math.rad(270), mascot = 5 },
		{ title = "🌀 REBIRTH", panel = "Rebirth", color = Color3.fromRGB(255, 170, 40), angle = math.rad(330), mascot = 10 },
	}
	for _, st in stalls do
		local pos = Vector3.new(math.cos(st.angle), 0, math.sin(st.angle)) * 40
		local cf = CFrame.lookAt(pos, pos * 2) -- Vorderseite zeigt nach außen
		local m = Instance.new("Model")
		m.Name = st.panel .. "Stall"
		m.Parent = root
		part({ Size = Vector3.new(14, 4, 4), CFrame = cf * CFrame.new(0, 3, -1), Color = Color3.fromRGB(200, 140, 80), Material = Enum.Material.WoodPlanks, Parent = m })
		part({ Size = Vector3.new(14.4, 0.6, 4.4), CFrame = cf * CFrame.new(0, 5.2, -1), Color = st.color, Parent = m })
		for _, x in { -6.5, 6.5 } do
			part({ Size = Vector3.new(1, 11, 1), CFrame = cf * CFrame.new(x, 6.5, 1), Color = Color3.fromRGB(150, 100, 60), Material = Enum.Material.Wood, Parent = m })
		end
		-- gestreiftes Dach
		for k = 0, 6 do
			part({ Size = Vector3.new(2, 0.5, 8), CFrame = cf * CFrame.new(-6 + k * 2, 12.5, -1) * CFrame.Angles(math.rad(15), 0, 0), Color = if k % 2 == 0 then st.color else Color3.new(1, 1, 1), Parent = m })
		end
		local anchor = part({ Size = Vector3.new(1, 1, 1), CFrame = cf * CFrame.new(0, 4, -4), Transparency = 1, CanCollide = false, Parent = m })
		prompt(anchor, "Open", st.title, "Panel", st.panel)
		local t = label(anchor, st.title, UDim2.fromOffset(220, 55), Vector3.new(0, 11, 0))
		t.TextColor3 = st.color
		-- Ein Schleim als Maskottchen auf der Theke
		local mascot = World.makeSlime(st.mascot, 3)
		mascot.CFrame = cf * CFrame.new(4, 6.8, -1)
		mascot.Parent = m
		CollectionService:AddTag(mascot, "Bouncy")
	end
end

function World.build()
	local root = Instance.new("Folder")
	root.Name = "SchleimWelt"
	root.Parent = workspace

	local old = workspace:FindFirstChild("Baseplate")
	if old then
		old:Destroy()
	end

	-- Atmosphäre: warmes Nachmittagslicht, kräftige Farben, weiche Wolken
	Lighting.ClockTime = 14.5
	Lighting.Brightness = 3
	Lighting.Ambient = Color3.fromRGB(70, 60, 90)
	Lighting.OutdoorAmbient = Color3.fromRGB(160, 150, 180)
	Lighting.ColorShift_Top = Color3.fromRGB(255, 240, 220)
	local atmo = Instance.new("Atmosphere")
	atmo.Density = 0.28
	atmo.Offset = 0.1
	atmo.Color = Color3.fromRGB(210, 225, 255)
	atmo.Decay = Color3.fromRGB(200, 150, 255)
	atmo.Glare = 0.3
	atmo.Haze = 1.2
	atmo.Parent = Lighting
	local bloom = Instance.new("BloomEffect")
	bloom.Intensity = 0.5
	bloom.Size = 30
	bloom.Threshold = 1.6
	bloom.Parent = Lighting
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Saturation = 0.18
	cc.Contrast = 0.08
	cc.Brightness = 0.02
	cc.Parent = Lighting
	local rays = Instance.new("SunRaysEffect")
	rays.Intensity = 0.06
	rays.Spread = 0.6
	rays.Parent = Lighting
	pcall(function()
		local clouds = Instance.new("Clouds")
		clouds.Cover = 0.55
		clouds.Density = 0.6
		clouds.Color = Color3.fromRGB(255, 240, 255)
		clouds.Parent = workspace.Terrain
	end)

	-- Boden aus Terrain: echtes Gras (mit 3D-Halmen), lila Schleimwiese, Hügel, Berge und ein See
	local okTerrain = pcall(function()
		local T = workspace.Terrain
		T.Decoration = true
		T:FillBlock(CFrame.new(0, -4, 0), Vector3.new(1600, 8, 1600), Enum.Material.Grass)
		T:SetMaterialColor(Enum.Material.Grass, Color3.fromRGB(95, 185, 75))
		-- Schleimwiese: eigenes Material, damit sie lila sein kann
		T:SetMaterialColor(Enum.Material.LeafyGrass, Color3.fromRGB(185, 120, 235))
		T:FillCylinder(CFrame.new(0, 0, 0), 2, Config.FieldRadius, Enum.Material.LeafyGrass)
		-- Wege und Erde
		T:SetMaterialColor(Enum.Material.Ground, Color3.fromRGB(150, 115, 80))
		T:SetMaterialColor(Enum.Material.Sand, Color3.fromRGB(245, 225, 170))
		T:SetMaterialColor(Enum.Material.Rock, Color3.fromRGB(150, 140, 170))
		local trng = Random.new(7)
		-- sanfte Hügel ringsum
		for i = 1, 28 do
			local a = (i / 28) * math.pi * 2 + trng:NextNumber(-0.1, 0.1)
			local r = trng:NextNumber(400, 520)
			local size = trng:NextNumber(50, 95)
			T:FillBall(Vector3.new(math.cos(a) * r, -size * 0.45, math.sin(a) * r), size, Enum.Material.Grass)
		end
		-- Berge mit Schneekappen am Horizont
		for i = 1, 14 do
			local a = (i / 14) * math.pi * 2 + 0.2
			local r = trng:NextNumber(640, 720)
			local size = trng:NextNumber(110, 170)
			local c = Vector3.new(math.cos(a) * r, -size * 0.25, math.sin(a) * r)
			T:FillBall(c, size, Enum.Material.Rock)
			T:FillBall(c + Vector3.new(0, size * 0.55, 0), size * 0.42, Enum.Material.Snow)
		end
		-- See mit Sandstrand zwischen zwei Grundstücken
		local la = (2.5 / Config.PlotCount) * math.pi * 2
		local lake = Vector3.new(math.cos(la), 0, math.sin(la)) * 265
		T:FillCylinder(CFrame.new(lake + Vector3.new(0, -1, 0)), 4, 44, Enum.Material.Sand)
		T:FillCylinder(CFrame.new(lake + Vector3.new(0, -2.5, 0)), 5, 36, Enum.Material.Water)
		T.WaterColor = Color3.fromRGB(60, 170, 220)
		T.WaterTransparency = 0.6
		T.WaterWaveSize = 0.12
	end)
	if not okTerrain then
		part({
			Name = "Ground",
			Size = Vector3.new(1000, 4, 1000),
			Position = Vector3.new(0, -2, 0),
			Color = Color3.fromRGB(110, 190, 90),
			Material = Enum.Material.Grass,
			Parent = root,
		})
	end

	-- Schleimfeld in der Mitte (unsichtbarer Boden zur Sicherheit, die Wiese ist Terrain)
	local field = part({
		Name = "Field",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(1, Config.FieldRadius * 2, Config.FieldRadius * 2),
		CFrame = CFrame.new(0, 0.6, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(170, 120, 230),
		Material = Enum.Material.LeafyGrass,
		Transparency = if okTerrain then 1 else 0,
		Parent = root,
	})
	field.CanCollide = true
	-- Leuchtender Rand ums Feld
	part({
		Name = "FieldRim",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.6, Config.FieldRadius * 2 + 3, Config.FieldRadius * 2 + 3),
		CFrame = CFrame.new(0, 0.55, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(255, 120, 220),
		Material = Enum.Material.Neon,
		Parent = root,
	})

	-- Spawn (vor der Fusionsmaschine)
	local spawn = Instance.new("SpawnLocation")
	spawn.Anchored = true
	spawn.Size = Vector3.new(12, 1, 12)
	spawn.Position = Vector3.new(0, 1.6, 26)
	spawn.Color = Color3.fromRGB(255, 255, 255)
	spawn.Material = Enum.Material.Neon
	spawn.Transparency = 0.4
	spawn.Duration = 0
	spawn.Parent = root

	local deco = Instance.new("Folder")
	deco.Name = "Deco"
	deco.Parent = root
	local rng = Random.new(42)

	World.buildMachine(root)
	World.buildStalls(root)

	-- Bäume, Riesenpilze, Büsche: nah genug, dass die Welt voll wirkt
	local leafColors = { Color3.fromRGB(90, 200, 90), Color3.fromRGB(120, 220, 110), Color3.fromRGB(255, 150, 200), Color3.fromRGB(255, 200, 90), Color3.fromRGB(170, 130, 255) }
	local function tree(pos: Vector3, scale: number)
		local h = rng:NextNumber(10, 18) * scale
		part({ Size = Vector3.new(2.5 * scale, h, 2.5 * scale), Position = pos + Vector3.new(0, h / 2, 0), Color = Color3.fromRGB(120, 80, 50), Material = Enum.Material.Wood, Parent = deco })
		local leaf = rng:NextNumber(10, 16) * scale
		local col = leafColors[rng:NextInteger(1, #leafColors)]
		part({ Shape = Enum.PartType.Ball, Size = Vector3.one * leaf, Position = pos + Vector3.new(0, h + leaf * 0.3, 0), Color = col, Material = Enum.Material.LeafyGrass, Parent = deco })
		part({ Shape = Enum.PartType.Ball, Size = Vector3.one * leaf * 0.7, Position = pos + Vector3.new(leaf * 0.35, h + leaf * 0.05, leaf * 0.1), Color = col, Material = Enum.Material.LeafyGrass, Parent = deco })
	end
	local function mushroom(pos: Vector3)
		local h = rng:NextNumber(5, 9)
		part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(h, 2.5, 2.5), CFrame = CFrame.new(pos + Vector3.new(0, h / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(250, 240, 220), Parent = deco })
		part({ Shape = Enum.PartType.Ball, Size = Vector3.new(9, 9, 9), Position = pos + Vector3.new(0, h + 1, 0), Color = Color3.fromRGB(240, 70, 90), Material = Enum.Material.SmoothPlastic, Parent = deco })
		for _ = 1, 3 do
			local d = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 1.6, Position = pos + Vector3.new(rng:NextNumber(-3, 3), h + 4.6, rng:NextNumber(-3, 3)), Color = Color3.new(1, 1, 1), Parent = deco })
			d.CanCollide = false
		end
	end
	local function bush(pos: Vector3)
		local col = Color3.fromRGB(70, rng:NextInteger(160, 200), 70)
		for i = 1, 3 do
			local sz = rng:NextNumber(3, 5)
			part({ Shape = Enum.PartType.Ball, Size = Vector3.one * sz, Position = pos + Vector3.new((i - 2) * 2.2, sz * 0.35, rng:NextNumber(-1, 1)), Color = col, Material = Enum.Material.LeafyGrass, Parent = deco })
		end
		if rng:NextNumber() < 0.5 then
			local b = part({ Shape = Enum.PartType.Ball, Size = Vector3.one, Position = pos + Vector3.new(0, 3.5, 0), Color = Color3.fromRGB(255, 80, 120), Material = Enum.Material.Neon, Parent = deco })
			b.CanCollide = false
		end
	end
	for _ = 1, 90 do
		local a = rng:NextNumber(0, math.pi * 2)
		local r = rng:NextNumber(185, 360)
		local pos = Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
		local roll = rng:NextNumber()
		if roll < 0.55 then
			tree(pos, rng:NextNumber(0.9, 1.4))
		elseif roll < 0.75 then
			mushroom(pos)
		else
			bush(pos)
		end
	end
	-- Zwischen den Grundstücken je ein Baum und Büsche, damit keine Lücken entstehen
	for i = 1, Config.PlotCount do
		local a = ((i + 0.5) / Config.PlotCount) * math.pi * 2
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		tree(dir * (Config.PlotRadius + 8), 1.1)
		bush(dir * (Config.PlotRadius + 30))
	end
	-- Blumenring um das Schleimfeld
	local flowerColors = { Color3.fromRGB(255, 90, 140), Color3.fromRGB(255, 230, 80), Color3.fromRGB(120, 180, 255), Color3.fromRGB(255, 255, 255) }
	for i = 1, 90 do
		local a = (i / 90) * math.pi * 2
		local r = Config.FieldRadius + 3 + rng:NextNumber(0, 8)
		local pos = Vector3.new(math.cos(a) * r, 0.8, math.sin(a) * r)
		local f = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * rng:NextNumber(1.2, 2), Position = pos, Color = flowerColors[rng:NextInteger(1, #flowerColors)], Material = Enum.Material.Neon, Parent = deco })
		f.CanCollide = false
	end

	-- Schwebende Seifenblasen über dem Feld
	local bubbles = part({ Name = "Bubbles", Size = Vector3.new(Config.FieldRadius * 1.6, 1, Config.FieldRadius * 1.6), Position = Vector3.new(0, 3, 0), Transparency = 1, CanCollide = false, Parent = root })
	bubbles.CanQuery = false
	local be = Instance.new("ParticleEmitter")
	be.Shape = Enum.ParticleEmitterShape.Box
	be.Rate = 14
	be.Lifetime = NumberRange.new(5, 8)
	be.Speed = NumberRange.new(1.5, 3)
	be.EmissionDirection = Enum.NormalId.Top
	be.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 1.2) })
	be.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.15, 0.4), NumberSequenceKeypoint.new(1, 1) })
	be.Color = ColorSequence.new(Color3.fromRGB(220, 190, 255), Color3.fromRGB(170, 255, 220))
	be.LightEmission = 0.6
	be.Parent = bubbles

	-- Riesige Schleim-Heißluftballons am Himmel: das Erkennungszeichen der Welt
	local balloonTiers = { 1, 2, 5, 9, 12 }
	for i, tier in balloonTiers do
		local a = (i / #balloonTiers) * math.pi * 2 + 0.4
		local r = rng:NextNumber(110, 230)
		local pos = Vector3.new(math.cos(a) * r, rng:NextNumber(70, 100), math.sin(a) * r)
		local size = rng:NextNumber(18, 26)
		local b = part({ Name = "SlimeBalloon", Shape = Enum.PartType.Ball, Size = Vector3.one * size, Position = pos, Color = Config.Tiers[tier].color, Material = if tier >= 10 then Enum.Material.Neon else Enum.Material.SmoothPlastic, Parent = deco })
		b.CanCollide = false
		World.addFace(b, size, false, 700)
		local basket = part({ Size = Vector3.new(4, 3, 4), Position = pos - Vector3.new(0, size * 0.5 + 6, 0), Color = Color3.fromRGB(170, 110, 60), Material = Enum.Material.Wood, Parent = deco })
		basket.CanCollide = false
		for _, o in { Vector3.new(1.8, 0, 1.8), Vector3.new(-1.8, 0, 1.8), Vector3.new(1.8, 0, -1.8), Vector3.new(-1.8, 0, -1.8) } do
			local top = pos + o * 1.5 - Vector3.new(0, size * 0.3, 0)
			local bottom = basket.Position + o + Vector3.new(0, 1.5, 0)
			local rope = part({ Size = Vector3.new(0.2, 0.2, (top - bottom).Magnitude), CFrame = CFrame.lookAt((top + bottom) / 2, top), Color = Color3.fromRGB(90, 60, 40), Parent = deco })
			rope.CanCollide = false
		end
	end

	-- Großer Titel über dem Spawn
	local titleAnchor = part({
		Name = "Title",
		Size = Vector3.new(1, 1, 1),
		Transparency = 1,
		CanCollide = false,
		Position = Vector3.new(0, 48, 0),
		Parent = root,
	})
	local title = label(titleAnchor, "🧬 SLIME FUSION 🟢", UDim2.fromOffset(600, 110), Vector3.zero)
	local titleGui = title.Parent :: BillboardGui
	titleGui.MaxDistance = 600
	title.TextColor3 = Color3.fromRGB(140, 255, 120)
	local sub = label(titleAnchor, "Catch • Fuse • Steal", UDim2.fromOffset(500, 50), Vector3.new(0, -5, 0))
	sub.TextColor3 = Color3.fromRGB(255, 220, 80)

	local wild = Instance.new("Folder")
	wild.Name = "WildSlimes"
	wild.Parent = root

	-- Grundstücke in Ringen um das Feld. Es gibt immer genug:
	-- ist keins frei, wird ein neues gebaut (keine Max-Spieler-Einstellung nötig).
	local plots = {}
	local function plotPosition(i: number): Vector3
		local ring, index = 0, i
		while true do
			local radius = Config.PlotRadius + ring * (Config.PlotSize + 25)
			local count = if ring == 0 then Config.PlotCount else math.floor(2 * math.pi * radius / (Config.PlotSize + 20))
			if index <= count then
				local angle = (index / count) * math.pi * 2 + ring * 0.3
				return Vector3.new(math.cos(angle) * radius, 0.5, math.sin(angle) * radius)
			end
			index -= count
			ring += 1
		end
	end

	local function addPlot()
		local i = #plots + 1
		local pos = plotPosition(i)
		local theme = PLOT_COLORS[(i - 1) % #PLOT_COLORS + 1]
		local prng = Random.new(i)
		local base = part({
			Name = "Plot" .. i,
			Size = Vector3.new(Config.PlotSize, 1, Config.PlotSize),
			CFrame = CFrame.lookAt(pos, Vector3.new(0, 0.5, 0)),
			Color = Color3.fromRGB(215, 170, 120),
			Material = Enum.Material.WoodPlanks,
			Parent = root,
		})
		local half = Config.PlotSize / 2
		-- farbiger Rand um den Boden
		for _, e in { { 0, -half, Config.PlotSize + 2, 2 }, { 0, half, Config.PlotSize + 2, 2 }, { -half, 0, 2, Config.PlotSize }, { half, 0, 2, Config.PlotSize } } do
			part({ Size = Vector3.new(e[3], 1.2, e[4]), CFrame = base.CFrame * CFrame.new(e[1], 0.1, e[2]), Color = theme, Material = Enum.Material.SmoothPlastic, Parent = base })
		end
		-- Zaun links, rechts und hinten; vorne (zum Feld) offen mit Torbogen
		local function fence(x: number, z: number, len: number, alongX: boolean)
			local railSize = if alongX then Vector3.new(len, 0.6, 0.6) else Vector3.new(0.6, 0.6, len)
			part({ Size = railSize, CFrame = base.CFrame * CFrame.new(x, 2.6, z), Color = Color3.new(1, 1, 1), Parent = base })
			part({ Size = railSize, CFrame = base.CFrame * CFrame.new(x, 1.6, z), Color = Color3.new(1, 1, 1), Parent = base })
			local n = math.floor(len / 8)
			for k = 0, n do
				local t = -len / 2 + k * len / n
				local px = if alongX then x + t else x
				local pz = if alongX then z else z + t
				part({ Size = Vector3.new(1, 3.6, 1), CFrame = base.CFrame * CFrame.new(px, 2.2, pz), Color = theme, Parent = base })
			end
		end
		fence(-half, 0, Config.PlotSize, false)
		fence(half, 0, Config.PlotSize, false)
		fence(0, half, Config.PlotSize, true)
		-- Torbogen vorne mit Laternen
		for _, side in { -1, 1 } do
			part({ Size = Vector3.new(2, 14, 2), CFrame = base.CFrame * CFrame.new(side * 9, 7.5, -half), Color = theme, Parent = base })
			local lamp = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 2.4, CFrame = base.CFrame * CFrame.new(side * 9, 15.6, -half), Color = Color3.fromRGB(255, 240, 180), Material = Enum.Material.Neon, Parent = base })
			local light = Instance.new("PointLight")
			light.Range = 18
			light.Brightness = 1.5
			light.Color = Color3.fromRGB(255, 220, 160)
			light.Parent = lamp
		end
		local beam = part({ Size = Vector3.new(20, 3, 1.2), CFrame = base.CFrame * CFrame.new(0, 13, -half), Color = theme, Material = Enum.Material.Neon, Parent = base })
		beam.CanCollide = false
		local sign = part({
			Name = "Sign",
			Size = Vector3.new(1, 1, 1),
			Transparency = 1,
			CanCollide = false,
			CFrame = base.CFrame * CFrame.new(0, 19, -half),
			Parent = base,
		})
		local signText = label(sign, "Free Plot", UDim2.fromOffset(320, 80), Vector3.zero)
		local signGui = signText.Parent :: BillboardGui
		signGui.MaxDistance = 400
		-- Steinweg vom Torbogen zum Feld
		local front = (base.CFrame * CFrame.new(0, 0, -half)).Position
		local flat = Vector3.new(front.X, 0, front.Z)
		local toCenter = -flat.Unit
		local len = flat.Magnitude - (Config.FieldRadius + 2)
		for k = 0, math.floor(len / 5) - 1 do
			local p = flat + toCenter * (k * 5 + 2.5) + Vector3.new(0, 0.15, 0)
			part({ Size = Vector3.new(prng:NextNumber(5, 7), 0.4, 4), CFrame = CFrame.lookAt(p, p + toCenter) * CFrame.Angles(0, prng:NextNumber(-0.15, 0.15), 0), Color = Color3.fromRGB(225, 220, 235), Material = Enum.Material.Slate, Parent = base })
		end

		local slimes = Instance.new("Folder")
		slimes.Name = "Slimes"
		slimes.Parent = base

		-- Schleimnest: hier klauen andere Spieler
		-- Podest unter dem Nest
		part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.8, 11, 11), CFrame = base.CFrame * CFrame.new(0, 0.7, 0) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.new(1, 1, 1), Parent = base })
		local nest = part({
			Name = "Nest",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(1.5, 8, 8),
			CFrame = base.CFrame * CFrame.new(0, 1.2, 0) * CFrame.Angles(0, 0, math.rad(90)),
			Color = Color3.fromRGB(255, 120, 200),
			Material = Enum.Material.Neon,
			Parent = base,
		})

		local plot = { base = base, signText = signText, slimes = slimes, nest = nest, owner = nil, prompt = nil, bubble = nil }
		plots[i] = plot
		return plot
	end

	for _ = 1, Config.PlotCount do
		addPlot()
	end

	-- Bestenliste
	local board = part({
		Name = "Leaderboard",
		Size = Vector3.new(24, 30, 1),
		CFrame = (function()
			local a = (0.5 / Config.PlotCount) * math.pi * 2
			local p = Vector3.new(math.cos(a), 0, math.sin(a)) * (Config.FieldRadius + 25) + Vector3.new(0, 15, 0)
			return CFrame.lookAt(p, Vector3.new(0, 15, 0))
		end)(),
		Color = Color3.fromRGB(40, 30, 70),
		Parent = root,
	})
	local sg = Instance.new("SurfaceGui")
	sg.Face = Enum.NormalId.Front
	sg.CanvasSize = Vector2.new(480, 600)
	sg.Parent = board
	local boardText = Instance.new("TextLabel")
	boardText.Size = UDim2.fromScale(1, 1)
	boardText.BackgroundTransparency = 1
	boardText.Font = Enum.Font.FredokaOne
	boardText.TextColor3 = Color3.new(1, 1, 1)
	boardText.TextSize = 30
	boardText.TextYAlignment = Enum.TextYAlignment.Top
	boardText.Text = "🏆 TOP COLLECTORS 🏆\n\nLoading..."
	boardText.Parent = sg

	return {
		root = root,
		field = field,
		wild = wild,
		plots = plots,
		addPlot = addPlot,
		boardText = boardText,
	}
end

-- Süßes Gesicht, das immer zur Kamera schaut (BillboardGui, keine Bild-Assets nötig)
local function circle(parent: Instance, color: Color3, x: number, y: number, w: number, h: number)
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(x, y)
	f.Size = UDim2.fromScale(w, h)
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = f
	f.Parent = parent
	return f
end

local DARK = Color3.fromRGB(30, 20, 40)
function World.addFace(p: BasePart, s: number, shadow: boolean, maxDistance: number?)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Face"
	gui.Size = UDim2.fromScale(s * 0.8, s * 0.55)
	-- StudsOffset liegt im Kamera-Raum: +Z = zur Kamera hin, also auf die Vorderseite
	gui.StudsOffset = Vector3.new(0, s * 0.02, s * 0.5)
	gui.MaxDistance = maxDistance or 90
	gui.LightInfluence = 0.6
	gui.Parent = p
	local eyeColor = shadow and Color3.fromRGB(200, 120, 255) or Color3.new(1, 1, 1)
	for _, x in { 0.3, 0.7 } do
		local eye = circle(gui, eyeColor, x, 0.38, 0.2, 0.36)
		local pupil = circle(eye, DARK, 0.5, 0.58, 0.62, 0.62)
		circle(pupil, Color3.new(1, 1, 1), 0.32, 0.3, 0.38, 0.38)
		circle(gui, Color3.fromRGB(255, 110, 160), x + (x < 0.5 and -0.13 or 0.13), 0.68, 0.14, 0.12).BackgroundTransparency = 0.45
	end
	local mouth = circle(gui, Color3.fromRGB(110, 25, 55), 0.5, 0.72, 0.16, 0.16)
	local tongue = circle(mouth, Color3.fromRGB(255, 120, 160), 0.5, 0.75, 0.6, 0.45)
	tongue.ZIndex = 2
end

function World.makeSlime(tier: number, size: number?, mutation: string?): Part
	local info = Config.Tiers[tier]
	local s = size or (2 + tier * 0.35)
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Ball
	p.Size = Vector3.new(s, s * 0.85, s)
	p.Color = info.color
	p.Material = tier >= 10 and Enum.Material.Neon or Enum.Material.Glass
	p.Transparency = tier >= 10 and 0 or 0.15
	p.Anchored = true
	p.CanCollide = false
	p.Name = info.name
	p:SetAttribute("Tier", tier)
	if tier >= 6 then
		local light = Instance.new("PointLight")
		light.Color = info.color
		light.Range = 8
		light.Parent = p
	end
	if tier >= 8 then
		local sparkle = Instance.new("ParticleEmitter")
		sparkle.Color = ColorSequence.new(info.color)
		sparkle.Rate = 5
		sparkle.Lifetime = NumberRange.new(0.6, 1.2)
		sparkle.Speed = NumberRange.new(2)
		sparkle.Size = NumberSequence.new(0.4, 0)
		sparkle.Parent = p
	end
	if mutation == "golden" then
		p.Name = "Gold " .. info.name
		p.Color = Color3.fromRGB(255, 205, 40)
		p.Material = Enum.Material.Neon
		p.Transparency = 0
		local shine = Instance.new("Sparkles")
		shine.SparkleColor = Color3.fromRGB(255, 230, 120)
		shine.Parent = p
	elseif mutation == "shadow" then
		p.Name = "Shadow " .. info.name
		p.Color = Color3.fromRGB(35, 15, 55)
		p.Material = Enum.Material.Neon
		p.Transparency = 0
		local aura = Instance.new("ParticleEmitter")
		aura.Color = ColorSequence.new(Color3.fromRGB(150, 60, 255))
		aura.LightEmission = 1
		aura.Rate = 12
		aura.Lifetime = NumberRange.new(0.8, 1.5)
		aura.Speed = NumberRange.new(1, 3)
		aura.Size = NumberSequence.new(0.8, 0)
		aura.Parent = p
		local glow = Instance.new("PointLight")
		glow.Color = Color3.fromRGB(150, 60, 255)
		glow.Range = 12
		glow.Parent = p
	end
	if mutation then
		p.Size *= 1.25
		p:SetAttribute("Mutation", mutation)
	end
	World.addFace(p, p.Size.X, mutation == "shadow")
	return p
end

return World
