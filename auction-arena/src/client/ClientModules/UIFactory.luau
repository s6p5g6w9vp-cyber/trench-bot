local TweenService = game:GetService("TweenService")

local UIFactory = {}

UIFactory.Theme = {
	Background = Color3.fromRGB(14, 15, 24),
	Panel = Color3.fromRGB(24, 26, 40),
	PanelLight = Color3.fromRGB(44, 48, 72),
	Text = Color3.fromRGB(240, 242, 255),
	SubText = Color3.fromRGB(165, 170, 200),
	Cyan = Color3.fromRGB(0, 220, 255),
	Magenta = Color3.fromRGB(255, 0, 170),
	Gold = Color3.fromRGB(255, 200, 40),
	Green = Color3.fromRGB(60, 225, 120),
	Red = Color3.fromRGB(255, 70, 70),
	Orange = Color3.fromRGB(255, 150, 40),
	Font = Enum.Font.GothamBold,
	FontBlack = Enum.Font.GothamBlack,
	FontRegular = Enum.Font.Gotham,
}

local Theme = UIFactory.Theme
local HOVER_TWEEN = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

function UIFactory.Create(className, props)
	local instance = Instance.new(className)
	local parent = nil
	if props then
		for key, value in pairs(props) do
			if key == "Parent" then
				parent = value
			else
				instance[key] = value
			end
		end
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function merge(defaults, props)
	local result = table.clone(defaults)
	if props then
		for key, value in pairs(props) do
			result[key] = value
		end
	end
	return result
end

function UIFactory.Corner(parent, radius)
	return UIFactory.Create("UICorner", {
		CornerRadius = UDim.new(0, radius or 10),
		Parent = parent,
	})
end

function UIFactory.Stroke(parent, color, thickness, transparency)
	return UIFactory.Create("UIStroke", {
		Color = color,
		Thickness = thickness or 2,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = parent,
	})
end

function UIFactory.Panel(props)
	local frame = UIFactory.Create("Frame", merge({
		BackgroundColor3 = Theme.Panel,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
	}, props))
	UIFactory.Corner(frame, 12)
	local stroke = UIFactory.Stroke(frame, Theme.PanelLight, 2, 0)
	return frame, stroke
end

function UIFactory.Label(props)
	local label = UIFactory.Create("TextLabel", merge({
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Font = Theme.Font,
		TextColor3 = Theme.Text,
		TextScaled = true,
		TextWrapped = true,
		Text = "",
	}, props))
	UIFactory.Create("UIStroke", {
		Color = Color3.new(0, 0, 0),
		Thickness = 1.2,
		Transparency = 0.45,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = label,
	})
	return label
end

function UIFactory.Button(props)
	local button = UIFactory.Create("TextButton", merge({
		BackgroundColor3 = Theme.PanelLight,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Theme.FontBlack,
		TextColor3 = Theme.Text,
		TextScaled = true,
		Text = "",
	}, props))
	button:SetAttribute("BaseColor", button.BackgroundColor3)
	button:SetAttribute("Enabled", true)

	UIFactory.Corner(button, 10)
	local stroke = UIFactory.Stroke(button, Color3.new(0, 0, 0), 1.5, 0.6)
	UIFactory.Create("UIPadding", {
		PaddingLeft = UDim.new(0, 6),
		PaddingRight = UDim.new(0, 6),
		PaddingTop = UDim.new(0, 4),
		PaddingBottom = UDim.new(0, 4),
		Parent = button,
	})

	button.MouseEnter:Connect(function()
		if button:GetAttribute("Enabled") then
			local baseColor = button:GetAttribute("BaseColor")
			TweenService:Create(button, HOVER_TWEEN, {
				BackgroundColor3 = baseColor:Lerp(Color3.new(1, 1, 1), 0.18),
			}):Play()
		end
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(button, HOVER_TWEEN, {
			BackgroundColor3 = button:GetAttribute("BaseColor"),
		}):Play()
	end)

	return button, stroke
end

function UIFactory.TextBox(props)
	local textBox = UIFactory.Create("TextBox", merge({
		BackgroundColor3 = Theme.Background,
		BorderSizePixel = 0,
		Font = Theme.Font,
		TextColor3 = Theme.Text,
		PlaceholderColor3 = Theme.SubText,
		TextScaled = true,
		ClearTextOnFocus = false,
		Text = "",
	}, props))
	UIFactory.Corner(textBox, 10)
	UIFactory.Stroke(textBox, Theme.PanelLight, 2, 0)
	UIFactory.Create("UIPadding", {
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
		PaddingTop = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 6),
		Parent = textBox,
	})
	return textBox
end

function UIFactory.SetButtonColor(button, color)
	button:SetAttribute("BaseColor", color)
	button.BackgroundColor3 = color
end

function UIFactory.SetButtonEnabled(button, enabled)
	button:SetAttribute("Enabled", enabled)
	button.BackgroundTransparency = enabled and 0 or 0.55
	button.TextTransparency = enabled and 0 or 0.5
	if not enabled then
		button.BackgroundColor3 = button:GetAttribute("BaseColor")
	end
end

function UIFactory.IsButtonEnabled(button)
	return button:GetAttribute("Enabled") == true
end

return UIFactory
