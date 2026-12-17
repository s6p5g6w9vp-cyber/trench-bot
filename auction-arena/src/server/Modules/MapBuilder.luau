local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")

local MapBuilder = {}

local COLORS = {
	Floor = Color3.fromRGB(24, 26, 38),
	FloorAlt = Color3.fromRGB(34, 37, 54),
	Cyan = Color3.fromRGB(0, 220, 255),
	Magenta = Color3.fromRGB(255, 0, 170),
	Gold = Color3.fromRGB(255, 200, 40),
	Rock = Color3.fromRGB(58, 52, 70),
	Lava = Color3.fromRGB(255, 60, 20),
	Glass = Color3.fromRGB(150, 210, 255),
	White = Color3.fromRGB(255, 255, 255),
}

local LOBBY_CENTER = Vector3.new(-600, 50, 0)
local LOBBY_SIZE = 120
local ARENA_CENTER = Vector3.new(0, 120, 0)
local ARENA_RADIUS = 70
local ARENA_THICKNESS = 4
local DEATHZONE_Y = 40
local SPAWN_COUNT = 16
local SPAWN_RADIUS = 50

local VERTICAL_CYLINDER = CFrame.Angles(0, 0, math.rad(90))

local built = false

local function destroyAllNamed(parent, name)
	local existing = parent:FindFirstChild(name)
	while existing do
		existing:Destroy()
		existing = parent:FindFirstChild(name)
	end
end

local function makePart(props)
	local part = Instance.new(props.ClassName or "Part")
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	if props.Shape then
		part.Shape = props.Shape
	end
	if props.Size then
		part.Size = props.Size
	end
	if props.CFrame then
		part.CFrame = props.CFrame
	end
	for key, value in pairs(props) do
		if key ~= "ClassName" and key ~= "Parent" and key ~= "Shape" and key ~= "Size" and key ~= "CFrame" then
			part[key] = value
		end
	end
	part.Parent = props.Parent
	return part
end

local function makeLight(parent, color, brightness, range)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Brightness = brightness
	light.Range = range
	light.Shadows = false
	light.Parent = parent
	return light
end

local function makeSurfaceText(part, face, lines)
	local surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "Display"
	surfaceGui.Face = face
	surfaceGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	surfaceGui.PixelsPerStud = 40
	surfaceGui.LightInfluence = 0
	surfaceGui.Brightness = 2
	surfaceGui.Parent = part

	local yOffset = 0
	for _, line in ipairs(lines) do
		local label = Instance.new("TextLabel")
		label.Name = line.Name
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, line.Height)
		label.Position = UDim2.fromScale(0, yOffset)
		label.Font = line.Font
		label.Text = line.Text
		label.TextColor3 = line.Color
		label.TextScaled = true
		label.Parent = surfaceGui

		local stroke = Instance.new("UIStroke")
		stroke.Thickness = line.Stroke
		stroke.Color = Color3.fromRGB(0, 0, 0)
		stroke.Parent = label

		yOffset += line.Height
	end
	return surfaceGui
end

local function buildLighting()
	for _, child in ipairs(Lighting:GetChildren()) do
		if child:IsA("Atmosphere") or child.Name == "AA_Bloom" or child.Name == "AA_ColorCorrection" then
			child:Destroy()
		end
	end

	Lighting.ClockTime = 19.6
	Lighting.Brightness = 2
	Lighting.Ambient = Color3.fromRGB(45, 40, 70)
	Lighting.OutdoorAmbient = Color3.fromRGB(80, 70, 120)
	Lighting.GlobalShadows = true

	local atmosphere = Instance.new("Atmosphere")
	atmosphere.Name = "AA_Atmosphere"
	atmosphere.Density = 0.32
	atmosphere.Offset = 0.25
	atmosphere.Color = Color3.fromRGB(140, 110, 210)
	atmosphere.Decay = Color3.fromRGB(70, 30, 120)
	atmosphere.Glare = 0.3
	atmosphere.Haze = 1.4
	atmosphere.Parent = Lighting

	local bloom = Instance.new("BloomEffect")
	bloom.Name = "AA_Bloom"
	bloom.Intensity = 0.8
	bloom.Size = 30
	bloom.Threshold = 1.4
	bloom.Parent = Lighting

	local colorCorrection = Instance.new("ColorCorrectionEffect")
	colorCorrection.Name = "AA_ColorCorrection"
	colorCorrection.Saturation = 0.15
	colorCorrection.Contrast = 0.08
	colorCorrection.Parent = Lighting
end

local function buildLobby()
	local lobby = Instance.new("Model")
	lobby.Name = "Lobby"

	local half = LOBBY_SIZE / 2

	makePart({
		Name = "Floor",
		Size = Vector3.new(LOBBY_SIZE, 2, LOBBY_SIZE),
		CFrame = CFrame.new(LOBBY_CENTER),
		Color = COLORS.Floor,
		Material = Enum.Material.SmoothPlastic,
		Parent = lobby,
	})

	for i = 0, 3 do
		makePart({
			Name = "FloorStripe",
			Size = Vector3.new(LOBBY_SIZE, 0.1, 3),
			CFrame = CFrame.new(LOBBY_CENTER + Vector3.new(0, 1.05, -45 + i * 30)),
			Color = COLORS.FloorAlt,
			Material = Enum.Material.SmoothPlastic,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Parent = lobby,
		})
	end

	local wallDefs = {
		{ Size = Vector3.new(LOBBY_SIZE, 12, 1), Offset = Vector3.new(0, 7, -(half + 0.5)) },
		{ Size = Vector3.new(LOBBY_SIZE, 12, 1), Offset = Vector3.new(0, 7, half + 0.5) },
		{ Size = Vector3.new(1, 12, LOBBY_SIZE + 2), Offset = Vector3.new(-(half + 0.5), 7, 0) },
		{ Size = Vector3.new(1, 12, LOBBY_SIZE + 2), Offset = Vector3.new(half + 0.5, 7, 0) },
	}
	for index, def in ipairs(wallDefs) do
		makePart({
			Name = "GlassWall" .. index,
			Size = def.Size,
			CFrame = CFrame.new(LOBBY_CENTER + def.Offset),
			Color = COLORS.Glass,
			Material = Enum.Material.Glass,
			Transparency = 0.65,
			Parent = lobby,
		})
		makePart({
			Name = "WallTrim" .. index,
			Size = def.Size + Vector3.new(0.4, -11.4, 0.4),
			CFrame = CFrame.new(LOBBY_CENTER + def.Offset + Vector3.new(0, 6.3, 0)),
			Color = (index % 2 == 0) and COLORS.Magenta or COLORS.Cyan,
			Material = Enum.Material.Neon,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Parent = lobby,
		})
	end

	local corners = {
		Vector3.new(-half, 0, -half),
		Vector3.new(half, 0, -half),
		Vector3.new(-half, 0, half),
		Vector3.new(half, 0, half),
	}
	for index, corner in ipairs(corners) do
		makePart({
			Name = "Pillar" .. index,
			Size = Vector3.new(4, 20, 4),
			CFrame = CFrame.new(LOBBY_CENTER + corner + Vector3.new(0, 11, 0)),
			Color = COLORS.FloorAlt,
			Material = Enum.Material.Metal,
			Parent = lobby,
		})
		local cap = makePart({
			Name = "PillarCap" .. index,
			Size = Vector3.new(4.6, 1, 4.6),
			CFrame = CFrame.new(LOBBY_CENTER + corner + Vector3.new(0, 21.5, 0)),
			Color = COLORS.Gold,
			Material = Enum.Material.Neon,
			Parent = lobby,
		})
		makeLight(cap, COLORS.Gold, 2, 30)
	end

	local spawn = makePart({
		ClassName = "SpawnLocation",
		Name = "LobbySpawn",
		Size = Vector3.new(14, 1, 14),
		CFrame = CFrame.new(LOBBY_CENTER + Vector3.new(0, 1.5, 0)),
		Color = COLORS.Cyan,
		Material = Enum.Material.Neon,
		Parent = lobby,
	})
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.AllowTeamChangeOnTouch = false
	spawn.Enabled = true
	makeLight(spawn, COLORS.Cyan, 2, 24)

	makePart({
		Name = "SpawnRing",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.2, 24, 24),
		CFrame = CFrame.new(LOBBY_CENTER + Vector3.new(0, 1.05, 0)) * VERTICAL_CYLINDER,
		Color = COLORS.Magenta,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Parent = lobby,
	})

	local sign = makePart({
		Name = "LobbySign",
		Size = Vector3.new(44, 12, 1),
		CFrame = CFrame.new(LOBBY_CENTER + Vector3.new(0, 22, -(half - 2))) * CFrame.Angles(0, math.pi, 0),
		Color = Color3.fromRGB(10, 10, 18),
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Parent = lobby,
	})
	makeSurfaceText(sign, Enum.NormalId.Front, {
		{ Name = "Title", Text = "AUCTION ARENA", Height = 0.65, Font = Enum.Font.GothamBlack, Color = COLORS.Gold, Stroke = 4 },
		{ Name = "Subtitle", Text = "Sammle Münzen • Biete klug • Überlebe", Height = 0.35, Font = Enum.Font.GothamBold, Color = COLORS.Cyan, Stroke = 2 },
	})
	makeLight(sign, COLORS.Gold, 1.5, 25)

	local statusBoard = makePart({
		Name = "StatusBoard",
		Size = Vector3.new(30, 8, 1),
		CFrame = CFrame.new(LOBBY_CENTER + Vector3.new(0, 10, half - 2)),
		Color = Color3.fromRGB(10, 10, 18),
		Material = Enum.Material.SmoothPlastic,
		Parent = lobby,
	})
	makeSurfaceText(statusBoard, Enum.NormalId.Front, {
		{ Name = "StatusTitle", Text = "STATUS", Height = 0.35, Font = Enum.Font.GothamBlack, Color = COLORS.Magenta, Stroke = 2 },
		{ Name = "StatusLabel", Text = "Warte auf Spieler...", Height = 0.65, Font = Enum.Font.GothamBold, Color = COLORS.White, Stroke = 2 },
	})

	lobby:SetAttribute("SpawnPosition", LOBBY_CENTER + Vector3.new(0, 5, 0))
	lobby.PrimaryPart = lobby:FindFirstChild("Floor")
	lobby.Parent = Workspace
	return lobby
end

local function buildArena()
	local arena = Instance.new("Model")
	arena.Name = "Arena"

	local floorTopY = ARENA_CENTER.Y + ARENA_THICKNESS / 2

	makePart({
		Name = "ArenaFloor",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(ARENA_THICKNESS, ARENA_RADIUS * 2, ARENA_RADIUS * 2),
		CFrame = CFrame.new(ARENA_CENTER) * VERTICAL_CYLINDER,
		Color = COLORS.Floor,
		Material = Enum.Material.SmoothPlastic,
		Parent = arena,
	})

	makePart({
		Name = "NeonRim",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(2, ARENA_RADIUS * 2 + 6, ARENA_RADIUS * 2 + 6),
		CFrame = CFrame.new(ARENA_CENTER - Vector3.new(0, 1.5, 0)) * VERTICAL_CYLINDER,
		Color = COLORS.Magenta,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Parent = arena,
	})

	for index, ringDiameter in ipairs({ 30, 70, 110 }) do
		makePart({
			Name = "FloorRing" .. index,
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.1, ringDiameter, ringDiameter),
			CFrame = CFrame.new(Vector3.new(ARENA_CENTER.X, floorTopY + 0.05 + index * 0.01, ARENA_CENTER.Z)) * VERTICAL_CYLINDER,
			Color = (index % 2 == 0) and COLORS.Cyan or COLORS.FloorAlt,
			Material = (index % 2 == 0) and Enum.Material.Neon or Enum.Material.SmoothPlastic,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Parent = arena,
		})
	end

	local rockLayers = {
		{ Height = 10, Diameter = 120, Y = ARENA_CENTER.Y - 7 },
		{ Height = 14, Diameter = 80, Y = ARENA_CENTER.Y - 19 },
		{ Height = 16, Diameter = 40, Y = ARENA_CENTER.Y - 34 },
	}
	for index, layer in ipairs(rockLayers) do
		makePart({
			Name = "RockLayer" .. index,
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(layer.Height, layer.Diameter, layer.Diameter),
			CFrame = CFrame.new(Vector3.new(ARENA_CENTER.X, layer.Y, ARENA_CENTER.Z)) * VERTICAL_CYLINDER,
			Color = COLORS.Rock,
			Material = Enum.Material.Rock,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Parent = arena,
		})
	end

	local pedestal = makePart({
		Name = "AuctionPedestal",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(3, 12, 12),
		CFrame = CFrame.new(Vector3.new(ARENA_CENTER.X, floorTopY + 1.5, ARENA_CENTER.Z)) * VERTICAL_CYLINDER,
		Color = COLORS.FloorAlt,
		Material = Enum.Material.Metal,
		Parent = arena,
	})
	makeLight(pedestal, COLORS.Gold, 3, 35)

	makePart({
		Name = "PedestalRing",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.3, 13, 13),
		CFrame = CFrame.new(Vector3.new(ARENA_CENTER.X, floorTopY + 2.9, ARENA_CENTER.Z)) * VERTICAL_CYLINDER,
		Color = COLORS.Gold,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Parent = arena,
	})

	local displayPoint = makePart({
		Name = "ItemDisplayPoint",
		Size = Vector3.new(1, 1, 1),
		CFrame = CFrame.new(Vector3.new(ARENA_CENTER.X, floorTopY + 14, ARENA_CENTER.Z)),
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Parent = arena,
	})

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "AuctionBillboard"
	billboard.Size = UDim2.new(9, 0, 3.4, 0)
	billboard.AlwaysOnTop = false
	billboard.LightInfluence = 0
	billboard.MaxDistance = 300
	billboard.Parent = displayPoint

	local itemLabel = Instance.new("TextLabel")
	itemLabel.Name = "ItemName"
	itemLabel.BackgroundTransparency = 1
	itemLabel.Size = UDim2.fromScale(1, 0.6)
	itemLabel.Font = Enum.Font.GothamBlack
	itemLabel.Text = "AUKTION"
	itemLabel.TextColor3 = COLORS.Gold
	itemLabel.TextScaled = true
	itemLabel.Parent = billboard
	local itemStroke = Instance.new("UIStroke")
	itemStroke.Thickness = 3
	itemStroke.Parent = itemLabel

	local bidLabel = Instance.new("TextLabel")
	bidLabel.Name = "BidInfo"
	bidLabel.BackgroundTransparency = 1
	bidLabel.Position = UDim2.fromScale(0, 0.6)
	bidLabel.Size = UDim2.fromScale(1, 0.4)
	bidLabel.Font = Enum.Font.GothamBold
	bidLabel.Text = "Bald verfügbar"
	bidLabel.TextColor3 = COLORS.Cyan
	bidLabel.TextScaled = true
	bidLabel.Parent = billboard
	local bidStroke = Instance.new("UIStroke")
	bidStroke.Thickness = 2
	bidStroke.Parent = bidLabel

	for i = 1, 12 do
		local angle = (i / 12) * math.pi * 2
		local position = Vector3.new(
			ARENA_CENTER.X + math.cos(angle) * (ARENA_RADIUS - 3),
			floorTopY + 3,
			ARENA_CENTER.Z + math.sin(angle) * (ARENA_RADIUS - 3)
		)
		local beacon = makePart({
			Name = "EdgeBeacon" .. i,
			Size = Vector3.new(1, 6, 1),
			CFrame = CFrame.new(position),
			Color = (i % 2 == 0) and COLORS.Cyan or COLORS.Magenta,
			Material = Enum.Material.Neon,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Parent = arena,
		})
		makeLight(beacon, beacon.Color, 1.5, 16)
	end

	local spawnFolder = Instance.new("Folder")
	spawnFolder.Name = "SpawnPoints"
	spawnFolder.Parent = arena
	for i = 1, SPAWN_COUNT do
		local angle = (i / SPAWN_COUNT) * math.pi * 2
		local position = Vector3.new(
			ARENA_CENTER.X + math.cos(angle) * SPAWN_RADIUS,
			floorTopY + 3,
			ARENA_CENTER.Z + math.sin(angle) * SPAWN_RADIUS
		)
		makePart({
			Name = "Spawn" .. i,
			Size = Vector3.new(2, 1, 2),
			CFrame = CFrame.lookAt(position, Vector3.new(ARENA_CENTER.X, position.Y, ARENA_CENTER.Z)),
			Transparency = 1,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Parent = spawnFolder,
		})
	end

	arena:SetAttribute("Radius", ARENA_RADIUS)
	arena:SetAttribute("FloorY", floorTopY)
	arena:SetAttribute("Center", ARENA_CENTER)
	arena.PrimaryPart = arena:FindFirstChild("ArenaFloor")
	arena.Parent = Workspace
	return arena
end

local function buildDeathZone()
	local deathZone = makePart({
		Name = "DeathZone",
		Size = Vector3.new(900, 2, 900),
		CFrame = CFrame.new(Vector3.new(ARENA_CENTER.X, DEATHZONE_Y, ARENA_CENTER.Z)),
		Color = COLORS.Lava,
		Material = Enum.Material.Neon,
		Transparency = 0.25,
		CanCollide = false,
		CanQuery = false,
		CanTouch = true,
		CastShadow = false,
	})
	deathZone:SetAttribute("IsDeathZone", true)

	local embers = Instance.new("ParticleEmitter")
	embers.Name = "Embers"
	embers.EmissionDirection = Enum.NormalId.Top
	embers.Rate = 60
	embers.Lifetime = NumberRange.new(2, 4)
	embers.Speed = NumberRange.new(4, 10)
	embers.SpreadAngle = Vector2.new(15, 15)
	embers.LightEmission = 1
	embers.Color = ColorSequence.new(Color3.fromRGB(255, 180, 60), Color3.fromRGB(255, 40, 0))
	embers.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.2),
		NumberSequenceKeypoint.new(1, 0),
	})
	embers.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	embers.Parent = deathZone

	deathZone.Parent = Workspace
	return deathZone
end

local function buildRuntimeFolders()
	local coinFolder = Instance.new("Folder")
	coinFolder.Name = "ArenaCoins"
	coinFolder.Parent = Workspace

	local effectsFolder = Instance.new("Folder")
	effectsFolder.Name = "ArenaEffects"
	effectsFolder.Parent = Workspace
end

local function disableForeignSpawns(lobby)
	for _, descendant in ipairs(Workspace:GetDescendants()) do
		if descendant:IsA("SpawnLocation") and not descendant:IsDescendantOf(lobby) then
			descendant.Enabled = false
		end
	end
end

function MapBuilder.Build()
	if built then
		return
	end
	built = true

	for _, name in ipairs({ "Lobby", "Arena", "DeathZone", "ArenaCoins", "ArenaEffects" }) do
		destroyAllNamed(Workspace, name)
	end

	buildLighting()
	local lobby = buildLobby()
	buildArena()
	buildDeathZone()
	buildRuntimeFolders()
	disableForeignSpawns(lobby)
end

return MapBuilder
