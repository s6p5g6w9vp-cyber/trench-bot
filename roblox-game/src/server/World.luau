-- Baut die komplette Welt per Code: Spielfeld, Grundstücke, Spawn, Bestenliste.
-- So läuft das Spiel in einer leeren Baseplate ohne gebaute Modelle.
local Lighting = game:GetService("Lighting")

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

	-- Boden aus Terrain-Gras (sieht deutlich besser aus als ein Part)
	local okTerrain = pcall(function()
		workspace.Terrain:FillBlock(CFrame.new(0, -4, 0), Vector3.new(1000, 8, 1000), Enum.Material.Grass)
		workspace.Terrain:SetMaterialColor(Enum.Material.Grass, Color3.fromRGB(105, 190, 85))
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

	-- Schleimfeld in der Mitte
	local field = part({
		Name = "Field",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(1, Config.FieldRadius * 2, Config.FieldRadius * 2),
		CFrame = CFrame.new(0, 0.6, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(170, 120, 230),
		Material = Enum.Material.SmoothPlastic,
		Reflectance = 0.08,
		Parent = root,
	})
	field.CanCollide = true
	-- Leuchtender Rand ums Feld
	part({
		Name = "FieldRim",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.9, Config.FieldRadius * 2 + 3, Config.FieldRadius * 2 + 3),
		CFrame = CFrame.new(0, 0.5, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(255, 120, 220),
		Material = Enum.Material.Neon,
		Parent = root,
	})

	-- Spawn
	local spawn = Instance.new("SpawnLocation")
	spawn.Anchored = true
	spawn.Size = Vector3.new(12, 1, 12)
	spawn.Position = Vector3.new(0, 1.6, 0)
	spawn.Color = Color3.fromRGB(255, 255, 255)
	spawn.Material = Enum.Material.Neon
	spawn.Duration = 0
	spawn.Parent = root

	-- Deko: Bäume, Riesenpilze und Blumen (festes Muster, damit jeder Server gleich aussieht)
	local deco = Instance.new("Folder")
	deco.Name = "Deco"
	deco.Parent = root
	local rng = Random.new(42)
	local leafColors = { Color3.fromRGB(90, 200, 90), Color3.fromRGB(120, 220, 110), Color3.fromRGB(255, 150, 200), Color3.fromRGB(255, 200, 90) }
	for _ = 1, 70 do
		local a = rng:NextNumber(0, math.pi * 2)
		local r = rng:NextNumber(330, 480)
		local pos = Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
		if rng:NextNumber() < 0.7 then
			local h = rng:NextNumber(10, 18)
			part({ Size = Vector3.new(2.5, h, 2.5), Position = pos + Vector3.new(0, h / 2, 0), Color = Color3.fromRGB(120, 80, 50), Material = Enum.Material.Wood, Parent = deco })
			local leaf = rng:NextNumber(10, 16)
			part({ Shape = Enum.PartType.Ball, Size = Vector3.one * leaf, Position = pos + Vector3.new(0, h + leaf * 0.3, 0), Color = leafColors[rng:NextInteger(1, #leafColors)], Material = Enum.Material.LeafyGrass, Parent = deco })
		else
			-- Riesenpilz
			local h = rng:NextNumber(5, 9)
			part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(h, 2.5, 2.5), CFrame = CFrame.new(pos + Vector3.new(0, h / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(250, 240, 220), Parent = deco })
			part({ Shape = Enum.PartType.Ball, Size = Vector3.new(9, 9, 9), Position = pos + Vector3.new(0, h + 1, 0), Color = Color3.fromRGB(240, 70, 90), Material = Enum.Material.SmoothPlastic, Parent = deco })
		end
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

	-- Großer Titel über dem Spawn
	local titleAnchor = part({
		Name = "Title",
		Size = Vector3.new(1, 1, 1),
		Transparency = 1,
		CanCollide = false,
		Position = Vector3.new(0, 30, 0),
		Parent = root,
	})
	local title = label(titleAnchor, "🦹 SLIME THIEVES 🟢", UDim2.fromOffset(600, 110), Vector3.zero)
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
			local radius = Config.PlotRadius + ring * (Config.PlotSize + 15)
			local count = math.floor(2 * math.pi * radius / (Config.PlotSize + 20))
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
		local base = part({
			Name = "Plot" .. i,
			Size = Vector3.new(Config.PlotSize, 1, Config.PlotSize),
			CFrame = CFrame.lookAt(pos, Vector3.new(0, 0.5, 0)),
			Color = Color3.fromRGB(205, 160, 110),
			Material = Enum.Material.WoodPlanks,
			Parent = root,
		})
		-- Zaun-Rand
		for _, side in { -1, 1 } do
			part({
				Size = Vector3.new(1, 2, Config.PlotSize),
				CFrame = base.CFrame * CFrame.new(side * Config.PlotSize / 2, 1.5, 0),
				Color = Color3.fromRGB(255, 170, 70),
				Parent = base,
			})
		end
		local sign = part({
			Name = "Sign",
			Size = Vector3.new(1, 1, 1),
			Transparency = 1,
			CanCollide = false,
			CFrame = base.CFrame * CFrame.new(0, 12, Config.PlotSize / 2),
			Parent = base,
		})
		local signText = label(sign, "Free Plot", UDim2.fromOffset(300, 70), Vector3.zero)

		local slimes = Instance.new("Folder")
		slimes.Name = "Slimes"
		slimes.Parent = base

		-- Schleimnest: hier klauen andere Spieler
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
		Position = Vector3.new(0, 15, -Config.FieldRadius - 20),
		Color = Color3.fromRGB(40, 30, 70),
		Parent = root,
	})
	local sg = Instance.new("SurfaceGui")
	sg.Face = Enum.NormalId.Back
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
local function addFace(p: BasePart, s: number, shadow: boolean)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Face"
	gui.Size = UDim2.fromScale(s * 0.8, s * 0.55)
	-- StudsOffset liegt im Kamera-Raum: +Z = zur Kamera hin, also auf die Vorderseite
	gui.StudsOffset = Vector3.new(0, s * 0.02, s * 0.5)
	gui.MaxDistance = 90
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
	addFace(p, p.Size.X, mutation == "shadow")
	return p
end

return World
