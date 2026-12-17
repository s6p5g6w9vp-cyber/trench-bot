local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local Remotes = GameSystem:WaitForChild("Remotes")
local Values = GameSystem:WaitForChild("Values")

local ClientModules = script.Parent:WaitForChild("ClientModules")
local UIFactory = require(ClientModules:WaitForChild("UIFactory"))
local SoundController = require(ClientModules:WaitForChild("SoundController"))

local Theme = UIFactory.Theme
local create = UIFactory.Create

local coinsValue = player:WaitForChild("leaderstats"):WaitForChild("Coins")

local SPECTATE_PREVIOUS_KEY = Enum.KeyCode.Q
local SPECTATE_NEXT_KEY = Enum.KeyCode.E
local AUTO_SPECTATE_DELAY = 2
local CONFETTI_COUNT = 60

SoundController.Init()

local oldEffectsGui = playerGui:FindFirstChild("AuctionArenaEffects")
if oldEffectsGui then
	oldEffectsGui:Destroy()
end

local effectsGui = create("ScreenGui", {
	Name = "AuctionArenaEffects",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 5,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = playerGui,
})

local spectatePanel = UIFactory.Panel({
	Name = "SpectatePanel",
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 16, 0.5, 0),
	Size = UDim2.fromOffset(240, 150),
	Visible = false,
	Parent = effectsGui,
})
local spectateScale = create("UIScale", { Parent = spectatePanel })

UIFactory.Label({
	Name = "Title",
	Position = UDim2.fromOffset(12, 10),
	Size = UDim2.new(1, -24, 0, 22),
	Font = Theme.FontBlack,
	TextColor3 = Theme.Cyan,
	Text = "👁 ZUSCHAUEN",
	Parent = spectatePanel,
})

local targetLabel = UIFactory.Label({
	Name = "Target",
	Position = UDim2.fromOffset(12, 38),
	Size = UDim2.new(1, -24, 0, 26),
	Text = "—",
	Parent = spectatePanel,
})

local previousButton = UIFactory.Button({
	Name = "Previous",
	Position = UDim2.fromOffset(12, 72),
	Size = UDim2.new(0.5, -16, 0, 30),
	Text = "◀  Q",
	Parent = spectatePanel,
})

local nextButton = UIFactory.Button({
	Name = "Next",
	Position = UDim2.new(0.5, 4, 0, 72),
	Size = UDim2.new(0.5, -16, 0, 30),
	Text = "E  ▶",
	Parent = spectatePanel,
})

local toggleButton = UIFactory.Button({
	Name = "Toggle",
	Position = UDim2.fromOffset(12, 110),
	Size = UDim2.new(1, -24, 0, 30),
	BackgroundColor3 = Theme.Magenta,
	Text = "Zuschauen starten",
	Parent = spectatePanel,
})

local victoryLabel = UIFactory.Label({
	Name = "Victory",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.4),
	Size = UDim2.fromOffset(600, 110),
	Font = Theme.FontBlack,
	TextColor3 = Theme.Gold,
	TextTransparency = 1,
	Text = "🏆 SIEG! 🏆",
	Visible = false,
	Parent = effectsGui,
})

local spectating = false
local spectateTarget = nil
local lastCoins = coinsValue.Value
local lastBidder = nil
local lastTimeLeft = nil
local victoryToken = 0

local function isLocalAlive()
	return player:GetAttribute("Alive") == true
end

local function isInRound()
	return Values.GameState.Value == "InRound"
end

local function countInventory()
	local raw = player:GetAttribute("Inventory")
	if typeof(raw) ~= "string" or raw == "" then
		return 0
	end
	local count = 0
	for _ in string.gmatch(raw, "[^,]+") do
		count += 1
	end
	return count
end

local lastInventoryCount = countInventory()

local function updateScale()
	local camera = Workspace.CurrentCamera
	if camera then
		spectateScale.Scale = math.clamp(camera.ViewportSize.Y / 900, 0.6, 1)
	end
end

local function getAliveOthers()
	local list = {}
	for _, other in ipairs(Players:GetPlayers()) do
		if other ~= player and other:GetAttribute("Alive") == true then
			table.insert(list, other)
		end
	end
	table.sort(list, function(a, b)
		return a.Name < b.Name
	end)
	return list
end

local function getOwnHumanoid()
	local character = player.Character
	return character and character:FindFirstChildOfClass("Humanoid")
end

local function applySpectateCamera()
	local camera = Workspace.CurrentCamera
	if not camera or not spectateTarget then
		return
	end
	local character = spectateTarget.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid and camera.CameraSubject ~= humanoid then
		camera.CameraSubject = humanoid
	end
	targetLabel.Text = spectateTarget.DisplayName
end

local function stopSpectating()
	spectating = false
	spectateTarget = nil
	targetLabel.Text = "—"
	toggleButton.Text = "Zuschauen starten"
	local camera = Workspace.CurrentCamera
	local ownHumanoid = getOwnHumanoid()
	if camera and ownHumanoid then
		camera.CameraSubject = ownHumanoid
	end
end

local function cycleTarget(direction)
	local list = getAliveOthers()
	if #list == 0 then
		stopSpectating()
		return
	end
	local currentIndex = spectateTarget and table.find(list, spectateTarget) or 0
	local newIndex
	if currentIndex == 0 then
		newIndex = direction >= 0 and 1 or #list
	else
		newIndex = ((currentIndex - 1 + direction) % #list) + 1
	end
	spectateTarget = list[newIndex]
	applySpectateCamera()
end

local function startSpectating()
	if isLocalAlive() or not isInRound() then
		return
	end
	spectating = true
	toggleButton.Text = "Zuschauen beenden"
	cycleTarget(1)
end

local function updateSpectate()
	local shouldShow = isInRound() and not isLocalAlive() and #getAliveOthers() > 0
	spectatePanel.Visible = shouldShow
	if not shouldShow then
		if spectating then
			stopSpectating()
		end
		return
	end
	if spectating then
		if not spectateTarget or spectateTarget.Parent ~= Players or spectateTarget:GetAttribute("Alive") ~= true then
			cycleTarget(1)
		else
			applySpectateCamera()
		end
	end
end

local function isLocalWinner()
	for rawName in string.gmatch(Values.LastWinner.Value, "[^,]+") do
		local name = string.match(rawName, "^%s*(.-)%s*$")
		if name == player.DisplayName then
			return true
		end
	end
	return false
end

local function playConfetti()
	local colors = { Theme.Gold, Theme.Cyan, Theme.Magenta, Theme.Green, Theme.Orange }
	for _ = 1, CONFETTI_COUNT do
		local startX = math.random()
		local piece = create("Frame", {
			Name = "Confetti",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(startX, 0, 0, -30),
			Size = UDim2.fromOffset(math.random(8, 14), math.random(14, 22)),
			BackgroundColor3 = colors[math.random(#colors)],
			BorderSizePixel = 0,
			Rotation = math.random(0, 360),
			Parent = effectsGui,
		})
		local duration = math.random(20, 35) / 10
		local tween = TweenService:Create(
			piece,
			TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{
				Position = UDim2.new(startX + (math.random() - 0.5) * 0.2, 0, 1.1, 0),
				Rotation = piece.Rotation + math.random(-540, 540),
				BackgroundTransparency = 0.3,
			}
		)
		tween.Completed:Connect(function()
			piece:Destroy()
		end)
		task.delay(math.random() * 0.8, function()
			tween:Play()
		end)
	end

	victoryToken += 1
	local token = victoryToken
	victoryLabel.Visible = true
	victoryLabel.TextTransparency = 1
	TweenService:Create(victoryLabel, TweenInfo.new(0.3), { TextTransparency = 0 }):Play()
	task.delay(3.5, function()
		if token ~= victoryToken then
			return
		end
		local fade = TweenService:Create(victoryLabel, TweenInfo.new(0.5), { TextTransparency = 1 })
		fade.Completed:Connect(function()
			if token == victoryToken then
				victoryLabel.Visible = false
			end
		end)
		fade:Play()
	end)
end

coinsValue.Changed:Connect(function(value)
	if value > lastCoins and isLocalAlive() and isInRound() then
		SoundController.Play("Coin", 0.15)
	end
	lastCoins = value
end)

player:GetAttributeChangedSignal("Inventory"):Connect(function()
	local count = countInventory()
	if count < lastInventoryCount and isLocalAlive() and isInRound() then
		SoundController.Play("UseItem", 0.1)
	end
	lastInventoryCount = count
end)

player:GetAttributeChangedSignal("Alive"):Connect(function()
	if not isLocalAlive() and isInRound() then
		SoundController.Play("Eliminated")
		task.delay(AUTO_SPECTATE_DELAY, function()
			if not spectating and not isLocalAlive() and isInRound() and #getAliveOthers() > 0 then
				startSpectating()
			end
		end)
	end
	updateSpectate()
end)

Values.GameState.Changed:Connect(function(state)
	if state == "RoundEnd" and isLocalWinner() then
		SoundController.Play("Victory")
		playConfetti()
	end
	updateSpectate()
end)

Remotes.AuctionStarted.OnClientEvent:Connect(function()
	lastBidder = nil
	lastTimeLeft = nil
	SoundController.Play("AuctionStart")
end)

Remotes.AuctionUpdate.OnClientEvent:Connect(function(payload)
	if typeof(payload) ~= "table" then
		return
	end
	local bidder = typeof(payload.HighestBidder) == "string" and payload.HighestBidder or nil
	if bidder and bidder ~= lastBidder then
		SoundController.Play("Bid", 0.1)
	end
	lastBidder = bidder

	local timeLeft = typeof(payload.TimeLeft) == "number" and payload.TimeLeft or nil
	if timeLeft and timeLeft > 0 and timeLeft <= 3 and timeLeft ~= lastTimeLeft then
		SoundController.Play("Tick")
	end
	lastTimeLeft = timeLeft
end)

Remotes.AuctionEnded.OnClientEvent:Connect(function(payload)
	if typeof(payload) == "table" and payload.Sold then
		SoundController.Play("Sold")
	end
	lastBidder = nil
	lastTimeLeft = nil
end)

Remotes.ChaosEvent.OnClientEvent:Connect(function()
	SoundController.Play("Chaos")
end)

Remotes.PlayerEliminated.OnClientEvent:Connect(function(playerName)
	if playerName ~= player.DisplayName then
		SoundController.Play("Eliminated", 0.2, 0.5)
	end
	updateSpectate()
end)

previousButton.Activated:Connect(function()
	if spectating then
		cycleTarget(-1)
	else
		startSpectating()
	end
end)

nextButton.Activated:Connect(function()
	if spectating then
		cycleTarget(1)
	else
		startSpectating()
	end
end)

toggleButton.Activated:Connect(function()
	if spectating then
		stopSpectating()
	else
		startSpectating()
	end
end)

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed or not spectatePanel.Visible then
		return
	end
	if input.KeyCode == SPECTATE_PREVIOUS_KEY then
		if spectating then
			cycleTarget(-1)
		else
			startSpectating()
		end
	elseif input.KeyCode == SPECTATE_NEXT_KEY then
		if spectating then
			cycleTarget(1)
		else
			startSpectating()
		end
	end
end)

player.CharacterAdded:Connect(function()
	if spectating then
		task.defer(applySpectateCamera)
	end
end)

local function bindCamera()
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
	end
	updateScale()
end
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
bindCamera()

task.spawn(function()
	while effectsGui.Parent do
		updateSpectate()
		task.wait(0.25)
	end
end)
