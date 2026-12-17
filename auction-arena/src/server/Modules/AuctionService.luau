local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Modules = script.Parent
local PlayerDataService = require(Modules:WaitForChild("PlayerDataService"))
local ArenaService = require(Modules:WaitForChild("ArenaService"))
local EffectService = require(Modules:WaitForChild("EffectService"))

local GameSystem = ReplicatedStorage:WaitForChild("GameSystem")
local Remotes = GameSystem:WaitForChild("Remotes")
local Values = GameSystem:WaitForChild("Values")
local Config = GameSystem:WaitForChild("Config")

local AuctionService = {}

local MAX_BID = 1000000
local SNIPE_WINDOW = 3
local MAX_EXTENSIONS = 5

local auctionToken = 0
local botWinHandler = nil

-- Bots sind Lua-Tabellen; ein Player-Objekt darf nicht nach IsBot gefragt werden (Fehler)
local function isBot(participant)
	return typeof(participant) == "table" and participant.IsBot == true
end
local state = {
	Active = false,
	Entry = nil,
	CurrentBid = 0,
	HighestBidder = nil,
	TimeLeft = 0,
	Extensions = 0,
}

local function getMinimumBid()
	if state.HighestBidder then
		return state.CurrentBid + Config.MinBidIncrement.Value
	end
	return state.Entry.StartBid
end

local function syncValues()
	Values.AuctionActive.Value = state.Active
	Values.CurrentAuctionItem.Value = (state.Active and state.Entry) and state.Entry.Id or ""
	Values.CurrentBid.Value = state.CurrentBid
	Values.HighestBidder.Value = state.HighestBidder and state.HighestBidder.DisplayName or ""
	Values.AuctionTimer.Value = state.Active and state.TimeLeft or 0
end

local function broadcastUpdate()
	syncValues()
	Remotes.AuctionUpdate:FireAllClients({
		Id = state.Entry.Id,
		CurrentBid = state.CurrentBid,
		HighestBidder = state.HighestBidder and state.HighestBidder.DisplayName or nil,
		MinimumBid = getMinimumBid(),
		TimeLeft = state.TimeLeft,
	})

	local info
	if state.HighestBidder then
		info = string.format("%d 💰 von %s • %d s", state.CurrentBid, state.HighestBidder.DisplayName, state.TimeLeft)
	else
		info = string.format("Startgebot %d 💰 • %d s", state.Entry.StartBid, state.TimeLeft)
	end
	ArenaService.SetAuctionBillboard(state.Entry.Name, info, state.Entry.Color)
end

local function resetState()
	state.Active = false
	state.Entry = nil
	state.CurrentBid = 0
	state.HighestBidder = nil
	state.TimeLeft = 0
	state.Extensions = 0
	syncValues()
end

local function finish(token)
	if token ~= auctionToken or not state.Active then
		return
	end
	auctionToken += 1

	local entry = state.Entry
	local winner = state.HighestBidder
	local price = state.CurrentBid
	resetState()

	local sold = false
	if isBot(winner) then
		sold = botWinHandler ~= nil and botWinHandler(winner, entry, price) == true
	elseif winner and winner.Parent and PlayerDataService.IsAlive(winner) and PlayerDataService.GetCoins(winner) >= price then
		if EffectService.ApplyAuctionWin(winner, entry) then
			PlayerDataService.TrySpendCoins(winner, price)
			sold = true
		end
	end

	Remotes.AuctionEnded:FireAllClients({
		Id = entry.Id,
		Name = entry.Name,
		Category = entry.Category,
		Sold = sold,
		WinnerName = sold and winner.DisplayName or nil,
		Price = sold and price or 0,
		Cancelled = false,
	})

	if sold then
		ArenaService.SetAuctionBillboard("VERKAUFT!", string.format("%s an %s für %d 💰", entry.Name, winner.DisplayName, price), entry.Color)
	else
		ArenaService.SetAuctionBillboard(entry.Name, "Nicht verkauft", entry.Color)
	end
end

function AuctionService.IsActive()
	return state.Active
end

function AuctionService.GetMinimumBid()
	if not state.Active or not state.Entry then
		return 0
	end
	return getMinimumBid()
end

function AuctionService.GetHighestBidder()
	return state.HighestBidder
end

function AuctionService.SetBotWinHandler(handler)
	botWinHandler = handler
end

local function acceptBid(bidder, amount)
	local previousBidder = state.HighestBidder
	state.CurrentBid = amount
	state.HighestBidder = bidder

	if state.TimeLeft < SNIPE_WINDOW and state.Extensions < MAX_EXTENSIONS then
		state.TimeLeft = SNIPE_WINDOW
		state.Extensions += 1
	end

	broadcastUpdate()

	if previousBidder and not isBot(previousBidder) and previousBidder.Parent then
		Remotes.Notify:FireClient(previousBidder, "Du wurdest überboten!", "Warning")
	end
end

function AuctionService.HandleBotBid(bot, amount)
	if not state.Active or not state.Entry then
		return false
	end
	if not isBot(bot) or not bot.Alive or state.HighestBidder == bot then
		return false
	end
	if typeof(amount) ~= "number" or amount % 1 ~= 0 or amount < getMinimumBid() or amount > bot.Coins then
		return false
	end
	if state.Entry.Kind == "Usable" and state.Entry.Id ~= "Shockwave" then
		return false
	end
	acceptBid(bot, amount)
	return true
end

function AuctionService.Start(entry, duration)
	if state.Active or not entry then
		return false
	end
	auctionToken += 1
	local token = auctionToken

	state.Active = true
	state.Entry = entry
	state.CurrentBid = 0
	state.HighestBidder = nil
	state.TimeLeft = duration
	state.Extensions = 0

	Remotes.AuctionStarted:FireAllClients({
		Id = entry.Id,
		Category = entry.Category,
		Kind = entry.Kind,
		Name = entry.Name,
		Description = entry.Description,
		StartBid = entry.StartBid,
		Duration = duration,
	})
	broadcastUpdate()

	task.spawn(function()
		while true do
			task.wait(1)
			if token ~= auctionToken or not state.Active then
				return
			end
			state.TimeLeft -= 1
			if state.TimeLeft <= 0 then
				break
			end
			broadcastUpdate()
		end
		finish(token)
	end)

	return true
end

function AuctionService.HandleBid(player, amount)
	if not state.Active or not state.Entry then
		return false, "Gerade läuft keine Auktion."
	end
	if typeof(amount) ~= "number" or amount ~= amount or amount % 1 ~= 0 or amount < 1 or amount > MAX_BID then
		return false, "Ungültiges Gebot."
	end

	local data = PlayerDataService.Get(player)
	if not data or not PlayerDataService.IsAlive(player) then
		return false, "Nur lebende Spieler in der Arena dürfen bieten."
	end

	local now = os.clock()
	if now - data.LastBidTime < Config.BidCooldown.Value then
		return false, nil
	end
	data.LastBidTime = now

	if state.HighestBidder == player then
		return false, "Du bist bereits Höchstbietender."
	end

	local minimumBid = getMinimumBid()
	if amount < minimumBid then
		return false, string.format("Mindestgebot: %d Münzen.", minimumBid)
	end
	if data.Coins < amount then
		return false, "Nicht genug Münzen."
	end
	if state.Entry.Kind == "Usable" and not PlayerDataService.HasInventorySpace(player) then
		return false, "Dein Inventar ist voll."
	end

	acceptBid(player, amount)
	return true, nil
end

function AuctionService.OnPlayerEliminated(player)
	if not state.Active or state.HighestBidder ~= player then
		return
	end
	state.HighestBidder = nil
	state.CurrentBid = 0
	broadcastUpdate()
	Remotes.Notify:FireAllClients("Der Höchstbietende ist ausgeschieden – Gebot zurückgesetzt!", "Warning")
end

function AuctionService.Cancel()
	if state.Active and state.Entry then
		local entry = state.Entry
		auctionToken += 1
		resetState()
		Remotes.AuctionEnded:FireAllClients({
			Id = entry.Id,
			Name = entry.Name,
			Category = entry.Category,
			Sold = false,
			WinnerName = nil,
			Price = 0,
			Cancelled = true,
		})
	else
		auctionToken += 1
		resetState()
	end
	ArenaService.SetAuctionBillboard("AUKTION", "Warte auf die nächste Runde", nil)
end

return AuctionService
