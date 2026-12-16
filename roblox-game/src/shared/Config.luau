--!strict
-- Zentrale Spielwerte. Alles Balancing passiert hier.

local Config = {}

-- Schleim-Stufen: zwei gleiche Schleime fusionieren zur nächsten Stufe.
-- income = Münzen pro Sekunde pro Schleim
Config.Tiers = {
	{ name = "Glibber", color = Color3.fromRGB(120, 230, 120), income = 1 },
	{ name = "Blubb", color = Color3.fromRGB(90, 200, 255), income = 3 },
	{ name = "Wabbel", color = Color3.fromRGB(255, 220, 90), income = 8 },
	{ name = "Sprudel", color = Color3.fromRGB(255, 150, 60), income = 20 },
	{ name = "Flummi", color = Color3.fromRGB(255, 90, 160), income = 50 },
	{ name = "Kristall", color = Color3.fromRGB(170, 120, 255), income = 125 },
	{ name = "Lava", color = Color3.fromRGB(255, 60, 30), income = 320 },
	{ name = "Frost", color = Color3.fromRGB(200, 245, 255), income = 800 },
	{ name = "Gift", color = Color3.fromRGB(80, 255, 40), income = 2000 },
	{ name = "Galaxie", color = Color3.fromRGB(60, 40, 160), income = 5000 },
	{ name = "Gold-König", color = Color3.fromRGB(255, 200, 0), income = 13000 },
	{ name = "Regenbogen-Gott", color = Color3.fromRGB(255, 255, 255), income = 35000 },
}
Config.MaxTier = #Config.Tiers

-- Wilde Schleime im Feld
Config.WildSlimeCount = 40
Config.WildRespawnSeconds = 2

-- Upgrades: cost = base * growth ^ level
Config.Upgrades = {
	Capacity = { label = "Platz +4", base = 50, growth = 1.6, max = 40, start = 10, step = 4 },
	Luck = { label = "Glück +5%", base = 200, growth = 2.0, max = 20, step = 0.05 },
	Speed = { label = "Tempo +2", base = 100, growth = 1.8, max = 10, start = 16, step = 2 },
	AutoMerge = { label = "Auto-Fusion", base = 5000, growth = 1, max = 1 },
	Pet = { label = "Schleim-Haustier", base = 2000, growth = 2.5, max = 5 },
}

-- Mutationen: seltene Varianten beim Fangen. Können nicht fusioniert werden,
-- bringen aber ein Vielfaches an Einkommen (Sammler-Jagd!).
Config.Mutations = {
	{ key = "golden", name = "Gold", chance = 0.02, mult = 3, color = Color3.fromRGB(255, 205, 40), textColor = Color3.fromRGB(255, 215, 60) },
	{ key = "shadow", name = "Schatten", chance = 0.004, mult = 10, color = Color3.fromRGB(35, 15, 55), textColor = Color3.fromRGB(190, 120, 255) },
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
	SCHLEIM = 1000,
	FUSION = 2500,
}

-- Monetarisierung: IDs aus dem Creator Dashboard eintragen (0 = deaktiviert)
Config.GamePasses = {
	DoubleCoins = 0, -- 2x Münzen
	VIP = 0, -- +50% Glück, +8 Platz
}

-- Weltaufbau
Config.PlotCount = 12 -- erster Ring; werden bei Bedarf automatisch mehr
Config.PlotRadius = 140
Config.PlotSize = 50
Config.FieldRadius = 90
Config.MaxVisibleSlimesPerPlot = 40

return Config
