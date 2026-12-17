local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local PersistenceService = require(script.Parent:WaitForChild("PersistenceService"))

local LeaderboardService = {}

local ENTRY_COUNT = 10
local REFRESH_INTERVAL = 60
local BOARD_NAME = "GlobalLeaderboard"
local TRIM_NAME = "GlobalLeaderboardTrim"
local GOLD = Color3.fromRGB(255, 200, 40)
local RANK_COLORS = {
	Color3.fromRGB(255, 200, 40),
	Color3.fromRGB(200, 210, 225),
	Color3.fromRGB(205, 127, 50),
}
local DEFAULT_TEXT_COLOR = Color3.fromRGB(240, 242, 255)
local SUB_TEXT_COLOR = Color3.fromRGB(165, 170, 200)

local nameCache = {}
local rows = {}
local footerLabel = nil
local initialized = false

local function makeLabel(parent, props)
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = DEFAULT_TEXT_COLOR
	label.TextScaled = true
	for key, value in pairs(props) do
		label[key] = value
	end
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.Transparency = 0.3
	stroke.Parent = label
	label.Parent = parent
	return label
end

local function buildBoard()
	local lobby = Workspace:WaitForChild("Lobby")
	local floor = lobby:WaitForChild("Floor")

	for _, name in ipairs({ BOARD_NAME, TRIM_NAME }) do
		local existing = lobby:FindFirstChild(name)
		if existing then
			existing:Destroy()
		end
	end

	local position = floor.Position + Vector3.new(-floor.Size.X / 2 + 2, floor.Size.Y / 2 + 13, 0)
	local boardCFrame = CFrame.lookAt(position, position + Vector3.new(1, 0, 0))

	local board = Instance.new("Part")
	board.Name = BOARD_NAME
	board.Size = Vector3.new(30, 24, 1)
	board.CFrame = boardCFrame
	board.Anchored = true
	board.Material = Enum.Material.SmoothPlastic
	board.Color = Color3.fromRGB(10, 10, 18)
	board.TopSurface = Enum.SurfaceType.Smooth
	board.BottomSurface = Enum.SurfaceType.Smooth
	board.Parent = lobby

	local trim = Instance.new("Part")
	trim.Name = TRIM_NAME
	trim.Size = Vector3.new(31, 25, 0.6)
	trim.CFrame = boardCFrame * CFrame.new(0, 0, 0.6)
	trim.Anchored = true
	trim.CanCollide = false
	trim.CanQuery = false
	trim.CanTouch = false
	trim.Material = Enum.Material.Neon
	trim.Color = GOLD
	trim.Parent = lobby

	local light = Instance.new("PointLight")
	light.Color = GOLD
	light.Brightness = 1.5
	light.Range = 22
	light.Parent = board

	local surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "Display"
	surfaceGui.Face = Enum.NormalId.Front
	surfaceGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	surfaceGui.PixelsPerStud = 30
	surfaceGui.LightInfluence = 0
	surfaceGui.Parent = board

	makeLabel(surfaceGui, {
		Name = "Title",
		Position = UDim2.fromScale(0.03, 0.02),
		Size = UDim2.fromScale(0.94, 0.12),
		Font = Enum.Font.GothamBlack,
		TextColor3 = GOLD,
		Text = "🏆 GLOBALE BESTENLISTE",
	})

	local list = Instance.new("Frame")
	list.Name = "Entries"
	list.BackgroundTransparency = 1
	list.Position = UDim2.fromScale(0.04, 0.16)
	list.Size = UDim2.fromScale(0.92, 0.75)
	list.Parent = surfaceGui

	table.clear(rows)
	for index = 1, ENTRY_COUNT do
		local row = Instance.new("Frame")
		row.Name = "Row" .. index
		row.BackgroundColor3 = Color3.fromRGB(28, 31, 48)
		row.BackgroundTransparency = index % 2 == 0 and 0.45 or 0.2
		row.BorderSizePixel = 0
		row.Position = UDim2.fromScale(0, (index - 1) / ENTRY_COUNT)
		row.Size = UDim2.fromScale(1, 1 / ENTRY_COUNT - 0.01)
		row.Parent = list

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 8)
		corner.Parent = row

		local rankColor = RANK_COLORS[index] or SUB_TEXT_COLOR
		makeLabel(row, {
			Name = "Rank",
			Position = UDim2.fromScale(0.02, 0.1),
			Size = UDim2.fromScale(0.1, 0.8),
			Font = Enum.Font.GothamBlack,
			TextColor3 = rankColor,
			Text = "#" .. index,
		})
		local nameLabel = makeLabel(row, {
			Name = "PlayerName",
			Position = UDim2.fromScale(0.15, 0.1),
			Size = UDim2.fromScale(0.5, 0.8),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = index <= 3 and rankColor or DEFAULT_TEXT_COLOR,
			Text = "—",
		})
		local winsLabel = makeLabel(row, {
			Name = "Wins",
			Position = UDim2.fromScale(0.66, 0.1),
			Size = UDim2.fromScale(0.31, 0.8),
			TextXAlignment = Enum.TextXAlignment.Right,
			Text = "",
		})
		rows[index] = { Name = nameLabel, Wins = winsLabel }
	end

	footerLabel = makeLabel(surfaceGui, {
		Name = "Footer",
		Position = UDim2.fromScale(0.03, 0.925),
		Size = UDim2.fromScale(0.94, 0.06),
		Font = Enum.Font.Gotham,
		TextColor3 = SUB_TEXT_COLOR,
		Text = "Lade Bestenliste...",
	})
end

local function getNameForUserId(userId)
	if nameCache[userId] then
		return nameCache[userId]
	end
	local onlinePlayer = Players:GetPlayerByUserId(userId)
	if onlinePlayer then
		nameCache[userId] = onlinePlayer.Name
		return onlinePlayer.Name
	end
	local ok, name = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	if ok and typeof(name) == "string" then
		nameCache[userId] = name
		return name
	end
	return "Spieler " .. tostring(userId)
end

local function refresh()
	local orderedStore = PersistenceService.GetOrderedStore()
	if not orderedStore then
		footerLabel.Text = "Bestenliste nicht verfügbar (DataStores deaktiviert)"
		return
	end

	local ok, pages = pcall(function()
		return orderedStore:GetSortedAsync(false, ENTRY_COUNT, 1)
	end)
	if not ok then
		warn("[AuctionArena] Bestenliste konnte nicht geladen werden: " .. tostring(pages))
		footerLabel.Text = "Bestenliste konnte nicht geladen werden"
		return
	end

	local entries = pages:GetCurrentPage()
	for index, row in ipairs(rows) do
		local entry = entries[index]
		if entry then
			local userId = PersistenceService.GetUserIdFromKey(entry.key)
			row.Name.Text = userId and getNameForUserId(userId) or tostring(entry.key)
			row.Wins.Text = string.format("%d Siege", tonumber(entry.value) or 0)
		else
			row.Name.Text = "—"
			row.Wins.Text = ""
		end
	end
	footerLabel.Text = "Aktualisiert um " .. os.date("!%H:%M") .. " UTC • alle 60 s"
end

function LeaderboardService.Init()
	if initialized then
		return
	end
	initialized = true
	buildBoard()
	task.spawn(function()
		while true do
			refresh()
			task.wait(REFRESH_INTERVAL)
		end
	end)
end

return LeaderboardService
