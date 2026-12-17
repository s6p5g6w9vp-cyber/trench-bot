local TweenService = game:GetService("TweenService")

local UIFactory = require(script.Parent:WaitForChild("UIFactory"))
local Theme = UIFactory.Theme

local Notifications = {}

local MAX_VISIBLE = 5
local DEFAULT_DURATION = 3.5
local KIND_COLORS = {
	Info = Theme.Cyan,
	Success = Theme.Green,
	Error = Theme.Red,
	Warning = Theme.Orange,
}

local container = nil
local layoutCounter = 0
local activeToasts = {}

function Notifications.Init(screenGui)
	container = UIFactory.Create("Frame", {
		Name = "Notifications",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 92),
		Size = UDim2.fromOffset(440, 300),
		BackgroundTransparency = 1,
		Parent = screenGui,
	})
	UIFactory.Create("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 6),
		Parent = container,
	})
	return container
end

local function removeToast(toast)
	if toast:GetAttribute("Removing") then
		return
	end
	toast:SetAttribute("Removing", true)

	local index = table.find(activeToasts, toast)
	if index then
		table.remove(activeToasts, index)
	end

	if toast.Parent then
		local tween = TweenService:Create(toast, TweenInfo.new(0.25), { GroupTransparency = 1 })
		tween.Completed:Connect(function()
			toast:Destroy()
		end)
		tween:Play()
	end
end

function Notifications.Show(text, kind, duration)
	if not container or typeof(text) ~= "string" then
		return
	end
	local color = KIND_COLORS[kind] or Theme.Cyan
	layoutCounter += 1

	local toast = UIFactory.Create("CanvasGroup", {
		Name = "Toast",
		Size = UDim2.fromOffset(440, 40),
		BackgroundColor3 = Theme.Panel,
		BackgroundTransparency = 0.05,
		BorderSizePixel = 0,
		GroupTransparency = 1,
		LayoutOrder = layoutCounter,
		Parent = container,
	})
	UIFactory.Corner(toast, 10)
	UIFactory.Stroke(toast, color, 2, 0)

	UIFactory.Create("Frame", {
		Name = "Accent",
		Size = UDim2.new(0, 6, 1, 0),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = toast,
	})

	UIFactory.Label({
		Name = "Message",
		Position = UDim2.fromOffset(16, 6),
		Size = UDim2.new(1, -26, 1, -12),
		Text = text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = toast,
	})

	TweenService:Create(toast, TweenInfo.new(0.2), { GroupTransparency = 0 }):Play()
	table.insert(activeToasts, toast)

	while #activeToasts > MAX_VISIBLE do
		removeToast(activeToasts[1])
	end

	task.delay(duration or DEFAULT_DURATION, function()
		removeToast(toast)
	end)
end

return Notifications
