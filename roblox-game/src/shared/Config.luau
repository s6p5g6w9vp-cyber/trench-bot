--!strict
-- Zentrale Spielwerte. Alles Balancing passiert hier.

local Config = {}

-- Schleim-Stufen: zwei gleiche Schleime fusionieren zur nächsten Stufe.
-- income = Münzen pro Sekunde pro Schleim
Config.Tiers = {
	{ name = "Goopy", color = Color3.fromRGB(120, 230, 120), income = 1 },
	{ name = "Bubbly", color = Color3.fromRGB(90, 200, 255), income = 3 },
	{ name = "Wobbly", color = Color3.fromRGB(255, 220, 90), income = 8 },
	{ name = "Fizzy", color = Color3.fromRGB(255, 150, 60), income = 20 },
	{ name = "Bouncy", color = Color3.fromRGB(255, 90, 160), income = 50 },
	{ name = "Crystal", color = Color3.fromRGB(170, 120, 255), income = 125 },
	{ name = "Lava", color = Color3.fromRGB(255, 60, 30), income = 320 },
	{ name = "Frost", color = Color3.fromRGB(200, 245, 255), income = 800 },
	{ name = "Toxic", color = Color3.fromRGB(80, 255, 40), income = 2000 },
	{ name = "Galaxy", color = Color3.fromRGB(60, 40, 160), income = 5000 },
	{ name = "Gold King", color = Color3.fromRGB(255, 200, 0), income = 13000 },
	{ name = "Rainbow God", color = Color3.fromRGB(255, 255, 255), income = 35000 },
}
Config.MaxTier = #Config.Tiers

-- Wilde Schleime im Feld
Config.WildSlimeCount = 40
Config.WildRespawnSeconds = 2

-- Server-Events: alle paar Minuten passiert etwas, auf das alle warten
Config.Events = {
	firstDelay = 150, -- Sekunden nach Serverstart bis zum ersten Event
	interval = 420, -- Pause zwischen Events
	duration = 75,
	rainExtra = 60, -- zusätzliche wilde Schleime bei Slime Rain
	goldenMult = 5, -- Mutations-Chance x5 bei Golden Hour
	list = {
		{ key = "Rain", name = "🌧️ SLIME RAIN", desc = "Slimes fall from the sky!" },
		{ key = "Golden", name = "✨ GOLDEN HOUR", desc = "5x mutation chance!" },
	},
}

-- Upgrades: cost = base * growth ^ level
Config.Upgrades = {
	Capacity = { label = "Space +4", base = 50, growth = 1.6, max = 40, start = 10, step = 4 },
	Luck = { label = "Luck +5%", base = 200, growth = 2.0, max = 20, step = 0.05 },
	Speed = { label = "Speed +2", base = 100, growth = 1.8, max = 10, start = 16, step = 2 },
	AutoMerge = { label = "Auto Fuse", base = 5000, growth = 1, max = 1 },
	Pet = { label = "Slime Pet", base = 2000, growth = 2.5, max = 5 },
}

-- Mutationen: seltene Varianten beim Fangen. Können nicht fusioniert werden,
-- bringen aber ein Vielfaches an Einkommen (Sammler-Jagd!).
Config.Mutations = {
	{ key = "golden", name = "Gold", chance = 0.02, mult = 3, color = Color3.fromRGB(255, 205, 40), textColor = Color3.fromRGB(255, 215, 60) },
	{ key = "shadow", name = "Shadow", chance = 0.004, mult = 10, color = Color3.fromRGB(35, 15, 55), textColor = Color3.fromRGB(190, 120, 255) },
}

-- Haustier: folgt dir und fängt automatisch Schleime in der Nähe
Config.PetBaseRadius = 12
Config.PetRadiusStep = 4
Config.PetBaseInterval = 3
Config.PetIntervalStep = 0.4

-- Spieler gegen Spieler
Config.Steal = {
	holdTime = 2, -- Sekunden gedrückt halten am fremden Nest
	carrySpeed = 13, -- Dieb ist langsam -> kann eingeholt werden
	timeout = 40, -- so lange hat er Zeit, zur eigenen Farm zu kommen
	minIncomeRatio = 0.5, -- nur Spieler mit mind. 50% deines Einkommens beklaubar
	-- Diebes-Fusion: Geklauter Schleim + gleicher Schleim zu Hause = sofortige Fusion,
	-- mit Chance auf Gold-Mutation. Macht Klauen zur Abkürzung im Fusions-Spiel.
	heistFusionGoldChance = 0.25,
	heistCoinSeconds = 30, -- plus Beute: so viele Sekunden Einkommen des neuen Schleims
}
Config.Push = { cooldown = 1.5, range = 10, force = 70 }
Config.Shield = { duration = 60, cooldown = 180, joinProtection = 120 }

-- Tutorial für neue Spieler
Config.Tutorial = {
	catchGoal = 3,
	reward = 250,
}

-- Sounds: eingebaute Roblox-Sounds (rbxasset). Bessere Sounds und Musik aus dem
-- Creator Store als "rbxassetid://<ID>" eintragen. Leer lassen = aus.
Config.Sounds = {
	Catch = { id = "rbxasset://sounds/electronicpingshort.wav", pitch = 1.4, volume = 0.5 },
	Fuse = { id = "rbxasset://sounds/electronicpingshort.wav", pitch = 0.8, volume = 0.7 },
	Coin = { id = "rbxasset://sounds/electronicpingshort.wav", pitch = 2.0, volume = 0.4 },
	Click = { id = "rbxasset://sounds/clickfast.wav", pitch = 1.0, volume = 0.5 },
	Push = { id = "rbxasset://sounds/swoosh.wav", pitch = 1.0, volume = 0.8 },
	Hit = { id = "rbxasset://sounds/action_jump_land.mp3", pitch = 0.7, volume = 1 },
	Alarm = { id = "rbxasset://sounds/electronicpingshort.wav", pitch = 2.6, volume = 0.8 },
	Error = { id = "rbxasset://sounds/electronicpingshort.wav", pitch = 0.5, volume = 0.4 },
	Music = { id = "", pitch = 1, volume = 0.25 }, -- z. B. "rbxassetid://1234567890"
}

-- Spielzeit-Geschenke: alle 5 Minuten eins, max. 6 pro Besuch
Config.PlaytimeGifts = { interval = 300, max = 6, incomeSeconds = 120, minCoins = 150 }

-- Offline-Einnahmen: 50% des Einkommens, max. 2 Stunden
Config.Offline = { rate = 0.5, maxHours = 2, minSeconds = 120 }

-- Freunde-Bonus: +10% pro Freund auf dem Server, max. +50%
Config.FriendBoost = { perFriend = 0.1, max = 0.5 }

-- Developer Products (Robux-Käufe, beliebig oft). IDs aus dem Creator Hub, 0 = aus.
-- Belohnung = so viele Sekunden des aktuellen Einkommens, mindestens minCoins.
Config.Products = {
	{ key = "CoinsSmall", id = 0, label = "💰 Coin Pack", incomeSeconds = 900, minCoins = 2000 },
	{ key = "CoinsBig", id = 0, label = "💰💰 Coin Mountain", incomeSeconds = 5400, minCoins = 15000 },
}

-- Freunde einladen & favorisieren (Werbung innerhalb von Roblox)
Config.Social = {
	inviteIncomeSeconds = 300, -- Belohnung, wenn ein eingeladener Freund beitritt
	inviteMinCoins = 1000,
	favoriteCoins = 500, -- einmalig fürs Favorisieren (wächst mit Rebirths)
	favoritePromptAfter = 360, -- Sekunden Spielzeit bis zur Frage
}

-- Rebirth
Config.RebirthBaseCost = 25000
Config.RebirthCostGrowth = 4
Config.RebirthBonus = 0.5 -- +50% Einkommen pro Rebirth
Config.RebirthStartTier = 1 -- pro 3 Rebirths eine höhere Start-Stufe in der Wildnis

-- Tägliche Belohnung (Streak steigert die Belohnung)
Config.DailyCooldown = 20 * 60 * 60
Config.DailyStreakReset = 48 * 60 * 60
Config.DailyRewards = { 100, 250, 500, 1000, 2000, 4000, 10000 }

-- Codes (Großschreibung egal). Neue Codes = Updates = Spieler kommen zurück.
Config.Codes = {
	RELEASE = 500,
	SLIME = 1000,
	FUSION = 2500,
}

-- Monetarisierung: IDs aus dem Creator Dashboard eintragen (0 = deaktiviert)
Config.GamePasses = {
	DoubleCoins = 0, -- 2x Münzen
	VIP = 0, -- +50% Glück, +8 Platz
}

-- Weltaufbau
Config.PlotCount = 8 -- erster Ring (passt zu 8 Spielern pro Server); bei Bedarf werden automatisch mehr gebaut
Config.PlotRadius = 135
Config.PlotSize = 50
Config.FieldRadius = 90
Config.MaxVisibleSlimesPerPlot = 40

return Config
