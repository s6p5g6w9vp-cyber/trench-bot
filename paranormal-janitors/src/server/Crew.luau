-- Paranormal Janitors – alles rund um die Spieler: Laden/Speichern, Werkzeuge aus dem Spind,
-- Upgrades, Laufgeschwindigkeit, Taschenlampe, Angst-Anzeige, Einfrieren und Retten.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local AnalyticsService = game:GetService("AnalyticsService")
local MarketplaceService = game:GetService("MarketplaceService")

local Config = require(ReplicatedStorage.Shared.Config)
local DataService = require(script.Parent.DataService)
local ToolFactory = require(script.Parent.ToolFactory)

local Crew = {}

local World
local ctx -- { notify, fx, tasks }
local fear: { [Player]: number } = {}
local frozenAt: { [Player]: number } = {}
local rescueProgress: { [Player]: number } = {}
local flashDir: { [Player]: Vector3 } = {}
local lastAim: { [Player]: number } = {}
Crew.bonus = {} :: { [Player]: number } -- Extra-Geld in dieser Runde (Geist vertrieben, Freund gerettet)

function Crew.init(world, context)
	World = world
	ctx = context
end

local function hrpOf(player: Player): BasePart?
	local char = player.Character
	return char and char:FindFirstChild("HumanoidRootPart") :: BasePart
end
Crew.hrpOf = hrpOf

local function humanoidOf(player: Player): Humanoid?
	local char = player.Character
	return char and char:FindFirstChildOfClass("Humanoid")
end

------------------------------------------------------------------------
-- Analytics: Einstiegs-Trichter (Creator Hub -> Analytics -> Onboarding Funnel)
-- 1 Beigetreten, 2 Werkzeug geholt, 3 Schicht gestartet, 4 Erste Aufgabe, 5 Schicht beendet, 6 Upgrade gekauft
------------------------------------------------------------------------
function Crew.funnel(player: Player, step: number, name: string)
	local data = DataService.get(player)
	if not data or (data.funnel or 0) >= step then
		return
	end
	-- Schritte nur der Reihe nach melden
	if step ~= (data.funnel or 0) + 1 then
		return
	end
	data.funnel = step
	pcall(function()
		AnalyticsService:LogOnboardingFunnelStepEvent(player, step, name)
	end)
end

------------------------------------------------------------------------
-- Daten & Upgrades
------------------------------------------------------------------------
local function syncData(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	local ls = player:FindFirstChild("leaderstats")
	if ls then
		(ls:FindFirstChild("Cash") :: IntValue).Value = math.floor(data.cash)
	end
	player:SetAttribute("Cash", math.floor(data.cash))
	player:SetAttribute("TutorialDone", data.tutorial == true)
	for key, level in data.upgrades do
		player:SetAttribute("Up_" .. key, level)
	end
end
Crew.syncData = syncData

function Crew.addCash(player: Player, amount: number)
	local data = DataService.get(player)
	if not data then
		return
	end
	data.cash += amount
	data.totalCash += amount
	syncData(player)
end

function Crew.buy(player: Player, key: any)
	local data = DataService.get(player)
	local up = type(key) == "string" and Config.Upgrades[key]
	if not data or not up then
		return
	end
	local hrp = hrpOf(player)
	if not hrp or (hrp.Position - World.terminal.Position).Magnitude > Config.InteractRange then
		return ctx.notify(player, "Use the terminal in the van.", Color3.fromRGB(255, 200, 120))
	end
	local level = data.upgrades[key]
	local price = up.prices[level + 1]
	if not price then
		return ctx.notify(player, up.name .. " is maxed out!", Color3.fromRGB(255, 200, 120))
	end
	if data.cash < price then
		ctx.fx(player, "Error")
		return ctx.notify(player, "Not enough cash. You need $" .. price .. ".", Color3.fromRGB(255, 120, 120))
	end
	data.cash -= price
	data.upgrades[key] = level + 1
	syncData(player)
	Crew.applySpeed(player)
	Crew.updateFlashlight(player)
	ctx.fx(player, "Buy")
	Crew.funnel(player, 6, "Bought upgrade")
	ctx.notify(player, "✅ " .. up.name .. " upgraded!", Color3.fromRGB(120, 255, 160))
	task.spawn(DataService.save, player)
end

------------------------------------------------------------------------
-- Werkzeuge aus dem Spind
------------------------------------------------------------------------
local function hasTool(player: Player, name: string): boolean
	local bp = player:FindFirstChild("Backpack")
	return (bp and bp:FindFirstChild(name) ~= nil) or (player.Character ~= nil and player.Character:FindFirstChild(name) ~= nil)
end

function Crew.takeTool(player: Player, name: any)
	if type(name) ~= "string" or not Config.Tools[name] then
		return
	end
	local hrp = hrpOf(player)
	if not hrp or (hrp.Position - World.locker.Position).Magnitude > Config.InteractRange then
		return ctx.notify(player, "Go to the locker in the van.", Color3.fromRGB(255, 200, 120))
	end
	if hasTool(player, name) then
		return ctx.notify(player, "You already have the " .. Config.Tools[name].label .. ".", Color3.fromRGB(200, 200, 220))
	end
	local tool = ToolFactory.make(name)
	if not tool then
		return
	end
	if name == "Flashlight" then
		tool.Unequipped:Connect(function()
			Crew.setFlashlight(player, false)
		end)
	elseif name == "Gloves" then
		tool.Unequipped:Connect(function()
			ctx.tasks.drop(player)
		end)
	end
	tool.Parent = player:FindFirstChild("Backpack")
	Crew.funnel(player, 2, "Took a tool")
	ctx.fx(player, "Equip")
	ctx.notify(player, Config.Tools[name].icon .. " " .. Config.Tools[name].label .. " added to your backpack!", Color3.fromRGB(150, 220, 255))
end

------------------------------------------------------------------------
-- Geschwindigkeit
------------------------------------------------------------------------
function Crew.applySpeed(player: Player)
	local hum = humanoidOf(player)
	if not hum then
		return
	end
	if player:GetAttribute("Frozen") then
		hum.WalkSpeed = 0
		hum.JumpPower = 0
		return
	end
	local base = Config.Upgrades.Speed.values[(player:GetAttribute("Up_Speed") or 0) + 1]
	if player:GetAttribute("Carrying") then
		base -= Config.CarrySlowdown
	end
	hum.WalkSpeed = base
	hum.JumpPower = 50
end

------------------------------------------------------------------------
-- Taschenlampe: Lichtkegel im Kopf (zeigt immer in Blickrichtung des Charakters)
------------------------------------------------------------------------
local function beamOf(player: Player): SpotLight?
	local char = player.Character
	local head = char and char:FindFirstChild("Head")
	if not head then
		return nil
	end
	local beam = head:FindFirstChild("UVBeam") :: SpotLight
	if not beam then
		beam = Instance.new("SpotLight")
		beam.Name = "UVBeam"
		beam.Face = Enum.NormalId.Front
		beam.Angle = 55
		beam.Brightness = 3
		beam.Color = Color3.fromRGB(235, 225, 255)
		beam.Shadows = true
		beam.Enabled = false
		beam.Parent = head
	end
	return beam
end

function Crew.updateFlashlight(player: Player)
	local beam = beamOf(player)
	if beam then
		beam.Range = Config.Upgrades.Flashlight.values[(player:GetAttribute("Up_Flashlight") or 0) + 1]
		beam.Enabled = player:GetAttribute("FlashOn") == true
	end
end

function Crew.setFlashlight(player: Player, on: any)
	on = on == true
	if on and not (player.Character and player.Character:FindFirstChild("Flashlight")) then
		return
	end
	player:SetAttribute("FlashOn", on)
	Crew.updateFlashlight(player)
	ctx.fx(nil, "Click", hrpOf(player) and (hrpOf(player) :: BasePart).Position or nil)
end

function Crew.setAim(player: Player, dir: any)
	if typeof(dir) ~= "Vector3" or dir.Magnitude < 0.5 or dir.Magnitude > 2 then
		return
	end
	local now = os.clock()
	if now - (lastAim[player] or 0) < 0.1 then
		return
	end
	lastAim[player] = now
	flashDir[player] = dir.Unit
end

-- Ursprung + Richtung der Taschenlampe (nil = aus)
function Crew.flashRay(player: Player): (Vector3?, Vector3?, number?)
	if player:GetAttribute("FlashOn") ~= true then
		return nil
	end
	local char = player.Character
	local head = char and char:FindFirstChild("Head") :: BasePart
	if not head then
		return nil
	end
	local dir = flashDir[player] or head.CFrame.LookVector
	return head.Position, dir, Config.Upgrades.Flashlight.values[(player:GetAttribute("Up_Flashlight") or 0) + 1]
end

------------------------------------------------------------------------
-- Angst, Einfrieren, Retten
------------------------------------------------------------------------
function Crew.addFear(player: Player, amount: number)
	if player:GetAttribute("Frozen") then
		return
	end
	local hrp = hrpOf(player)
	if not hrp or World.inSafeZone(hrp.Position) then
		return
	end
	fear[player] = math.clamp((fear[player] or 0) + amount, 0, 100)
	player:SetAttribute("Fear", math.floor(fear[player]))
	if fear[player] >= 100 then
		Crew.freeze(player)
	end
end

function Crew.freeze(player: Player)
	if player:GetAttribute("Frozen") then
		return
	end
	player:SetAttribute("Frozen", true)
	frozenAt[player] = os.clock()
	rescueProgress[player] = 0
	ctx.tasks.drop(player)
	Crew.setFlashlight(player, false)
	Crew.applySpeed(player)
	ctx.fx(player, "Frozen")
	local hrp = hrpOf(player)
	if hrp then
		local pp = World.prompt(hrp, "Help up", player.DisplayName .. " is paralyzed!", Config.Fear.rescueHold, 9)
		pp.Name = "RescuePrompt"
		pp:SetAttribute("RescueOf", player.UserId)
		pp.Triggered:Connect(function(rescuer)
			if rescuer ~= player then
				Crew.rescue(player, rescuer)
			end
		end)
		-- blauer Schimmer, damit Mitspieler es sehen
		local hl = Instance.new("Highlight")
		hl.Name = "FrozenGlow"
		hl.FillColor = Color3.fromRGB(120, 180, 255)
		hl.FillTransparency = 0.6
		hl.OutlineColor = Color3.fromRGB(200, 230, 255)
		hl.Parent = player.Character
	end
	for _, other in Players:GetPlayers() do
		if other ~= player then
			ctx.notify(other, "😱 " .. player.DisplayName .. " is paralyzed with fear! Shine your flashlight on them or help them up!", Color3.fromRGB(150, 200, 255))
		end
	end
end

function Crew.rescue(player: Player, rescuer: Player?)
	if not player:GetAttribute("Frozen") then
		return
	end
	player:SetAttribute("Frozen", nil)
	frozenAt[player] = nil
	fear[player] = Config.Fear.afterRescue
	player:SetAttribute("Fear", fear[player])
	local char = player.Character
	if char then
		local hrp = char:FindFirstChild("HumanoidRootPart")
		local pp = hrp and hrp:FindFirstChild("RescuePrompt")
		if pp then
			pp:Destroy()
		end
		local hl = char:FindFirstChild("FrozenGlow")
		if hl then
			hl:Destroy()
		end
	end
	Crew.applySpeed(player)
	ctx.fx(player, "Rescued")
	if rescuer then
		Crew.bonus[rescuer] = (Crew.bonus[rescuer] or 0) + Config.Pay.rescue
		ctx.notify(player, "🙌 " .. rescuer.DisplayName .. " saved you!", Color3.fromRGB(150, 255, 170))
		ctx.notify(rescuer, "🙌 You saved " .. player.DisplayName .. "! +$" .. Config.Pay.rescue, Color3.fromRGB(150, 255, 170))
	else
		ctx.notify(player, "You pulled yourself together.", Color3.fromRGB(200, 200, 220))
	end
end

-- Taschenlampe auf einen eingefrorenen Mitspieler: zählt als Rettung
function Crew.flashRescueTick(dt: number)
	for _, rescuer in Players:GetPlayers() do
		local origin, dir, range = Crew.flashRay(rescuer)
		if origin and dir and range then
			for _, target in Players:GetPlayers() do
				local thrp = hrpOf(target)
				if target ~= rescuer and target:GetAttribute("Frozen") and thrp then
					local v = thrp.Position - origin
					if v.Magnitude <= range and v.Unit:Dot(dir) >= math.cos(math.rad(Config.Flashlight.angle)) then
						rescueProgress[target] = (rescueProgress[target] or 0) + dt
						if rescueProgress[target] >= Config.Fear.rescueHold then
							Crew.rescue(target, rescuer)
						end
					end
				end
			end
		end
	end
end

-- Angst pro Tick: dunkel = Angst steigt langsam, Van/Licht = sinkt
function Crew.fearTick(dt: number, playing: boolean)
	local now = os.clock()
	for _, player in Players:GetPlayers() do
		local hrp = hrpOf(player)
		if hrp then
			if player:GetAttribute("Frozen") then
				if now - (frozenAt[player] or now) >= Config.Fear.selfRecover then
					Crew.rescue(player, nil)
				end
			else
				local f = fear[player] or 0
				if World.inSafeZone(hrp.Position) or not playing then
					f -= Config.Fear.vanRecover * dt
				else
					local room = World.roomAt(hrp.Position)
					if room and not World.isLit(room) and player:GetAttribute("FlashOn") ~= true then
						-- Dunkelheit allein macht nur nervös, aber nie starr
						if f < Config.Fear.darkCap then
							f = math.min(Config.Fear.darkCap, f + Config.Fear.darkRate * dt)
						end
					elseif room and World.isLit(room) then
						f -= Config.Fear.litRecover * dt
					end
				end
				f = math.clamp(f, 0, 100)
				fear[player] = f
				local shown = math.floor(f)
				if player:GetAttribute("Fear") ~= shown then
					player:SetAttribute("Fear", shown)
				end
				if f >= 100 then
					Crew.freeze(player)
				end
			end
		end
	end
end

-- Neue Runde: alle zurück in den Van, Angst weg
function Crew.resetAll()
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("Frozen") then
			Crew.rescue(player, nil)
		end
		fear[player] = 0
		player:SetAttribute("Fear", 0)
		Crew.setFlashlight(player, false)
		local char = player.Character
		if char then
			char:PivotTo(World.spawn.CFrame * CFrame.new(math.random(-3, 3), 4, math.random(-2, 2)))
		end
	end
	table.clear(Crew.bonus)
end

function Crew.allInVan(): boolean
	local any = false
	for _, player in Players:GetPlayers() do
		local hrp = hrpOf(player)
		if hrp then
			any = true
			if not World.inSafeZone(hrp.Position) then
				return false
			end
		end
	end
	return any
end

------------------------------------------------------------------------
-- Beitreten / Verlassen
------------------------------------------------------------------------
local function onCharacter(player: Player, char: Model)
	local hum = char:WaitForChild("Humanoid") :: Humanoid
	hum.UseJumpPower = true
	player:SetAttribute("Frozen", nil)
	player:SetAttribute("FlashOn", false)
	player:SetAttribute("Carrying", nil)
	frozenAt[player] = nil
	Crew.applySpeed(player)
	hum.Died:Connect(function()
		ctx.tasks.drop(player)
	end)
end

function Crew.onJoin(player: Player)
	local ls = Instance.new("Folder")
	ls.Name = "leaderstats"
	local cash = Instance.new("IntValue")
	cash.Name = "Cash"
	cash.Parent = ls
	ls.Parent = player
	player:SetAttribute("Fear", 0)
	player.CharacterAdded:Connect(function(char)
		onCharacter(player, char)
	end)
	if player.Character then
		task.spawn(onCharacter, player, player.Character)
	end
	local data = DataService.load(player)
	if not data then
		return
	end
	syncData(player)
	Crew.applySpeed(player)
	Crew.funnel(player, 1, "Joined")
	task.spawn(Crew.checkPasses, player)
end

------------------------------------------------------------------------
-- Freunde-Bonus und 2x-Geld-Pass
------------------------------------------------------------------------
local friendCache: { [Player]: { [number]: boolean } } = {}
function Crew.friendBonus(player: Player): number
	friendCache[player] = friendCache[player] or {}
	local friends = 0
	for _, other in Players:GetPlayers() do
		if other ~= player then
			local known = friendCache[player][other.UserId]
			if known == nil then
				local ok, isFriend = pcall(player.IsFriendsWith, player, other.UserId)
				known = ok and isFriend or false
				friendCache[player][other.UserId] = known
			end
			if known then
				friends += 1
			end
		end
	end
	return math.min(friends * Config.FriendBonus.perFriend, Config.FriendBonus.max)
end

function Crew.checkPasses(player: Player)
	local id = Config.GamePasses.DoubleCash
	if id > 0 then
		local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, id)
		player:SetAttribute("DoubleCash", ok and owns or nil)
	end
end

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, bought)
	if bought and passId == Config.GamePasses.DoubleCash then
		player:SetAttribute("DoubleCash", true)
		ctx.notify(player, "💰 2x Cash unlocked! Thank you!", Color3.fromRGB(255, 220, 120))
	end
end)

function Crew.onLeave(player: Player)
	friendCache[player] = nil
	ctx.tasks.drop(player)
	fear[player] = nil
	frozenAt[player] = nil
	rescueProgress[player] = nil
	flashDir[player] = nil
	lastAim[player] = nil
	Crew.bonus[player] = nil
	DataService.release(player)
end

-- Studio-Hinweis, falls ohne API gespielt wird
if RunService:IsStudio() then
	print("[Paranormal Janitors] Studio test: open the Output window to see warnings.")
end

return Crew
