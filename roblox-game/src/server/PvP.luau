-- Spieler gegen Spieler: Schubsen, Klauen, Schild.
-- Gleichgewicht: Klauen ist spannend, aber nie unfair (Schild, Neulingsschutz, Rückholen per Schubs).
local Players = game:GetService("Players")

local Config = require(game.ReplicatedStorage.Shared.Config)
local Util = require(game.ReplicatedStorage.Shared.Util)

local PvP = {}

type Carry = { owner: Player, tier: number, mutation: string?, part: BasePart, highlight: Highlight, startedAt: number }
type State = { pushReadyAt: number, shieldUntil: number, shieldReadyAt: number, carrying: Carry? }

local ctx: any -- { live, notify, renderPlot, pushState, DataService, World, KnockRemote, PushFxRemote }
local states: { [Player]: State } = {}

local RED = Color3.fromRGB(255, 110, 110)
local GREEN = Color3.fromRGB(150, 255, 150)
local ORANGE = Color3.fromRGB(255, 200, 120)

local function getState(player: Player): State
	local st = states[player]
	if not st then
		st = { pushReadyAt = 0, shieldUntil = 0, shieldReadyAt = 0, carrying = nil }
		states[player] = st
	end
	return st
end

local function root(player: Player): BasePart?
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return nil
	end
	return char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function normalSpeed(player: Player): number
	local data = ctx.DataService.get(player)
	local u = Config.Upgrades.Speed
	return u.start + (data and data.upgrades.Speed or 0) * u.step
end

local function setSpeed(player: Player, speed: number)
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.WalkSpeed = speed
	end
end

local function listFor(data: any, mutation: string?)
	return mutation and data[mutation] or data.slimes
end

local function slimeName(tier: number, mutation: string?): string
	local name = Config.Tiers[tier].name
	if mutation == "golden" then
		return "Gold " .. name
	elseif mutation == "shadow" then
		return "Shadow " .. name
	end
	return name
end

local function income(player: Player): number
	local data = ctx.DataService.get(player)
	local s = ctx.live[player]
	if not data or not s then
		return 0
	end
	return Util.totalIncome(data) * Util.multiplier(data, s.double)
end

-- Getragenen Schleim beenden: zurück zum Besitzer (returned) oder an den Dieb (delivered)
local function endCarry(thief: Player, delivered: boolean, reason: string?)
	local st = states[thief]
	local carry = st and st.carrying
	if not carry then
		return
	end
	st.carrying = nil
	carry.part:Destroy()
	carry.highlight:Destroy()
	setSpeed(thief, normalSpeed(thief))
	local name = slimeName(carry.tier, carry.mutation)

	local thiefData = ctx.DataService.get(thief)
	local thiefSession = ctx.live[thief]
	if delivered and thiefData and thiefSession then
		-- ⚡ Diebes-Fusion: passender normaler Schleim zu Hause -> sofort fusionieren
		local tier = carry.tier
		if not carry.mutation and tier < Config.MaxTier and thiefData.slimes[tier] > 0 then
			thiefData.slimes[tier] -= 1
			local newTier = tier + 1
			local golden = math.random() < Config.Steal.heistFusionGoldChance
			if golden then
				thiefData.golden[newTier] += 1
			else
				thiefData.slimes[newTier] += 1
			end
			if newTier > thiefData.bestTier then
				thiefData.bestTier = newTier
			end
			local mult = golden and Config.Mutations[1].mult or 1
			local loot = Config.Tiers[newTier].income * mult * Util.multiplier(thiefData, thiefSession.double) * Config.Steal.heistCoinSeconds
			thiefData.coins += loot
			thiefData.totalCoins += loot
			local result = slimeName(newTier, golden and "golden" or nil)
			ctx.notify(thief, "⚡ HEIST FUSION! " .. result .. " + 🪙" .. Util.format(loot), golden and Color3.fromRGB(255, 215, 60) or GREEN)
			if carry.owner.Parent then
				ctx.notify(carry.owner, "😡 " .. thief.DisplayName .. " stole your " .. name .. "! Steal it back!", RED)
			end
			ctx.HeistFxRemote:FireAllClients(thief, golden)
			ctx.renderPlot(thief)
			ctx.pushState(thief)
			return
		end
		if Util.totalSlimes(thiefData) < Util.capacity(thiefData, thiefSession.vip) then
			listFor(thiefData, carry.mutation)[carry.tier] += 1
			if carry.tier > thiefData.bestTier then
				thiefData.bestTier = carry.tier
			end
			ctx.notify(thief, "🦹 Stolen: " .. name .. "!", GREEN)
			ctx.fx(thief, "Reward")
			if carry.owner.Parent then
				ctx.notify(carry.owner, "😡 " .. thief.DisplayName .. " stole your " .. name .. "! Steal it back!", RED)
			end
			ctx.renderPlot(thief)
			ctx.pushState(thief)
			return
		end
		ctx.notify(thief, "Farm full, the slime hopped back!", ORANGE)
	elseif reason and thief.Parent then
		ctx.notify(thief, reason, RED)
	end

	-- Zurück zum Besitzer
	local ownerData = ctx.DataService.get(carry.owner)
	if ownerData then
		listFor(ownerData, carry.mutation)[carry.tier] += 1
		ctx.notify(carry.owner, "💚 Your " .. name .. " is back!", GREEN)
		ctx.renderPlot(carry.owner)
		ctx.pushState(carry.owner)
	end
end

function PvP.init(context)
	ctx = context

	-- Träger prüfen: angekommen, Zeit abgelaufen oder gestorben?
	task.spawn(function()
		while true do
			task.wait(0.2)
			local now = os.clock()
			for thief, st in states do
				local carry = st.carrying
				if carry then
					local r = root(thief)
					local s = ctx.live[thief]
					if not r then
						endCarry(thief, false, "You lost the slime!")
					elseif now - carry.startedAt > Config.Steal.timeout then
						endCarry(thief, false, "Too slow! The slime hopped back home.")
					elseif s and s.plot then
						local rel = s.plot.base.CFrame:PointToObjectSpace(r.Position)
						local half = Config.PlotSize / 2 + 1
						if math.abs(rel.X) < half and math.abs(rel.Z) < half then
							endCarry(thief, true)
						end
					end
				end
			end
		end
	end)
end

function PvP.onJoin(player: Player)
	-- Neulingsschutz: Schild direkt beim Beitreten
	local st = getState(player)
	st.shieldUntil = os.clock() + Config.Shield.joinProtection
end

function PvP.onLeave(player: Player)
	endCarry(player, false)
	states[player] = nil
end

-- Klau-Aufforderung am Schleimnest einer Farm
function PvP.attachPrompt(nest: BasePart, owner: Player): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Steal random slime"
	prompt.ObjectText = owner.DisplayName .. "'s Nest"
	prompt.HoldDuration = Config.Steal.holdTime
	prompt.MaxActivationDistance = 9
	prompt.RequiresLineOfSight = false
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt:SetAttribute("OwnerId", owner.UserId)
	prompt.Parent = nest
	prompt.Triggered:Connect(function(thief)
		PvP.trySteal(thief, owner)
	end)
	return prompt
end

-- Zufälliger Schleim, gewichtet nach Anzahl
local function randomSlime(data: any): (number?, string?)
	local total = Util.totalSlimes(data)
	if total <= 0 then
		return nil, nil
	end
	local pick = math.random(1, total)
	local groups = { { list = data.slimes }, { list = data.golden, mutation = "golden" }, { list = data.shadow, mutation = "shadow" } }
	for _, g in groups do
		for tier, count in g.list do
			pick -= count
			if pick <= 0 then
				return tier, g.mutation
			end
		end
	end
	return nil, nil
end

function PvP.trySteal(thief: Player, owner: Player)
	if thief == owner or not owner.Parent then
		return
	end
	local tst, ost = getState(thief), getState(owner)
	local thiefData, ownerData = ctx.DataService.get(thief), ctx.DataService.get(owner)
	local ts = ctx.live[thief]
	if not thiefData or not ownerData or not ts or not root(thief) then
		return
	end
	if tst.carrying then
		return ctx.notify(thief, "You are already carrying one!", ORANGE)
	end
	if os.clock() < ost.shieldUntil then
		return ctx.notify(thief, "🛡️ This farm is shielded!", ORANGE)
	end
	if os.clock() < tst.shieldUntil then
		return ctx.notify(thief, "You can't steal while your shield is up.", ORANGE)
	end
	-- Fair bleiben: keine viel kleineren Spieler ausrauben
	if income(owner) < income(thief) * Config.Steal.minIncomeRatio then
		return ctx.notify(thief, "Pick on someone your own size! 😉", ORANGE)
	end
	if Util.totalSlimes(thiefData) >= Util.capacity(thiefData, ts.vip) then
		return ctx.notify(thief, "Your farm is full!", ORANGE)
	end

	local tier, mutation = randomSlime(ownerData)
	if not tier then
		return ctx.notify(thief, "Nothing to steal here.", ORANGE)
	end
	listFor(ownerData, mutation)[tier] -= 1
	ctx.renderPlot(owner)
	ctx.pushState(owner)

	-- Schleim über dem Kopf tragen
	local head = thief.Character and thief.Character:FindFirstChild("Head") :: BasePart?
	local carried = ctx.World.makeSlime(tier, 2.5, mutation)
	carried.Anchored = false
	carried.Massless = true
	carried.CanCollide = false
	carried.CanTouch = false
	if head then
		carried.CFrame = head.CFrame * CFrame.new(0, 2.6, 0)
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = head
		weld.Part1 = carried
		weld.Parent = carried
	end
	carried.Parent = thief.Character

	-- Dieb ist für alle sichtbar markiert
	local hl = Instance.new("Highlight")
	hl.FillColor = Color3.fromRGB(255, 40, 40)
	hl.FillTransparency = 0.6
	hl.OutlineColor = Color3.fromRGB(255, 255, 255)
	hl.Parent = thief.Character

	tst.carrying = { owner = owner, tier = tier, mutation = mutation, part = carried, highlight = hl, startedAt = os.clock() }
	setSpeed(thief, Config.Steal.carrySpeed)

	local name = slimeName(tier, mutation)
	ctx.notify(thief, "🦹 " .. name .. " grabbed! Run to your farm! (" .. Config.Steal.timeout .. "s)", Color3.fromRGB(255, 220, 80))
	ctx.fx(owner, "Alarm")
	ctx.notify(owner, "🚨 " .. thief.DisplayName .. " is stealing your " .. name .. "! PUSH THEM!", RED)
end

-- Aktion: Schubsen (Taste F oder Button)
function PvP.push(player: Player)
	local st = getState(player)
	local now = os.clock()
	if now < st.pushReadyAt then
		return
	end
	local r = root(player)
	if not r then
		return
	end
	st.pushReadyAt = now + Config.Push.cooldown
	ctx.PushFxRemote:FireAllClients(r.Position)
	ctx.fx(nil, "Push", r.Position)

	for _, other in Players:GetPlayers() do
		local orr = other ~= player and root(other)
		if orr then
			local offset = orr.Position - r.Position
			if offset.Magnitude <= Config.Push.range then
				local flat = Vector3.new(offset.X, 0, offset.Z)
				local dir = flat.Magnitude > 0.1 and flat.Unit or r.CFrame.LookVector
				ctx.KnockRemote:FireClient(other, dir * Config.Push.force)
				local ost = states[other]
				if ost and ost.carrying then
					endCarry(other, false, "💥 Pushed! You dropped the slime!")
					ctx.notify(player, "💪 Thief stopped!", GREEN)
				end
			end
		end
	end
end

-- Aktion: Schild für die eigene Farm
function PvP.shield(player: Player)
	local st = getState(player)
	local now = os.clock()
	if now < st.shieldReadyAt then
		return ctx.notify(player, "Shield recharging: " .. math.ceil(st.shieldReadyAt - now) .. "s", ORANGE)
	end
	if st.carrying then
		return ctx.notify(player, "Not while stealing!", ORANGE)
	end
	st.shieldUntil = now + Config.Shield.duration
	st.shieldReadyAt = now + Config.Shield.cooldown
	ctx.notify(player, "🛡️ Farm " .. Config.Shield.duration .. "s protected!", GREEN)
end

-- Für die Anzeige im Client
function PvP.status(player: Player)
	local st = getState(player)
	local now = os.clock()
	return {
		shieldLeft = math.max(0, math.ceil(st.shieldUntil - now)),
		shieldCooldown = math.max(0, math.ceil(st.shieldReadyAt - now)),
		carrying = st.carrying ~= nil,
		carryLeft = st.carrying and math.max(0, math.ceil(Config.Steal.timeout - (now - st.carrying.startedAt))) or 0,
	}
end

-- Nur für das Test-Menü
function PvP.clearShield(player: Player)
	local st = getState(player)
	st.shieldUntil = 0
	st.shieldReadyAt = 0
end

function PvP.isShielded(player: Player): boolean
	return os.clock() < getState(player).shieldUntil
end

return PvP
