-- Paranormal Janitors: alle Zahlen an einer Stelle. Zum Balancing nur hier ändern.
local Config = {}

-- Runden
Config.RoundTime = 360 -- 6 Minuten
Config.LobbyTime = 45 -- startet automatisch, wenn niemand den START-Knopf drückt
Config.ResultsTime = 12

-- Aufgaben pro Runde: { min, max }
Config.Counts = {
	Stain = { 10, 15 }, -- Ektoplasma-Flecken (Mopp)
	Orb = { 8, 10 }, -- Orbs, Spinnweben, Staubwolken (Staubsauger)
	Cursed = { 5, 7 }, -- verfluchte Gegenstände (Handschuhe, in den Van tragen)
	Furniture = { 5, 8 }, -- umgeworfene Möbel (Handschuhe, aufrichten)
}
Config.TaskNames = {
	Stain = "Ectoplasm",
	Orb = "Spooky dust",
	Cursed = "Cursed items",
	Furniture = "Furniture",
}

-- Werkzeuge
Config.Tools = {
	Mop = { label = "Mop", icon = "🧽", desc = "Wipes away green ectoplasm on floors and walls." },
	Vacuum = { label = "Ghost Vacuum", icon = "🌀", desc = "Hold to suck up ghost orbs, cobwebs and dust." },
	Flashlight = { label = "UV Flashlight", icon = "🔦", desc = "Lights up rooms, shows hidden footprints, scares the ghost away, frees friends." },
	Gloves = { label = "Grabber Gloves", icon = "🧤", desc = "Pick up cursed items and lift fallen furniture." },
}
Config.ToolOrder = { "Mop", "Vacuum", "Flashlight", "Gloves" }

Config.Mop = { range = 11, cooldown = 0.3 }
Config.Vacuum = { cone = 0.7, pullSpeed = 6 }
Config.Flashlight = { angle = 24, banishTime = 0.8 }
Config.CarrySlowdown = 4
Config.InteractRange = 14 -- Abstand zu Spind/Terminal

-- Upgrades: Werte je Stufe (Stufe 0 = erster Eintrag), Preise für die nächste Stufe
Config.Upgrades = {
	Mop = { name = "Turbo Mop", desc = "Fewer strokes per stain", values = { 3, 2, 1 }, prices = { 150, 450 }, unit = " strokes" },
	Vacuum = { name = "Mega Vacuum", desc = "More range and suction", values = { 12, 16, 20, 25 }, power = { 1, 1.5, 2.1, 2.8 }, prices = { 120, 320, 750 }, unit = " studs" },
	Speed = { name = "Running Shoes", desc = "Walk faster", values = { 16, 18, 20, 22 }, prices = { 100, 260, 600 }, unit = " speed" },
	Flashlight = { name = "Brighter Flashlight", desc = "Flashlight reaches further", values = { 40, 55, 70, 90 }, prices = { 100, 260, 600 }, unit = " studs" },
}
Config.UpgradeOrder = { "Mop", "Vacuum", "Speed", "Flashlight" }

-- Angst
Config.Fear = {
	sightRate = 16, -- pro Sekunde, während der Geist dich sieht
	darkRate = 1.2, -- pro Sekunde im dunklen Haus ohne Taschenlampe
	vanRecover = 15, -- pro Sekunde im Van
	litRecover = 2, -- pro Sekunde in hellen Räumen
	scareAmount = 35, -- wenn der Geist ganz nah kommt
	scareDistance = 7,
	scareCooldown = 6,
	selfRecover = 25, -- Sekunden: danach steht man allein wieder auf (sonst wäre man allein für immer eingefroren)
	rescueHold = 1.5, -- Sekunden anleuchten oder Knopf halten zum Retten
	afterRescue = 40,
}

-- Geist
Config.Ghost = {
	speed = 7,
	chaseSpeed = 10,
	sightRange = 45,
	chaseTime = 6,
	banishedFor = 10,
	flickerCooldown = 4,
	sabotageMin = 45,
	sabotageMax = 75,
	slowProgress = 0.06, -- weniger als 6 % Fortschritt in 60 s = "zu langsam" -> neuer Fleck
}

-- Bezahlung
Config.Pay = {
	perTask = 4, -- für alle im Team
	personalPerTask = 2, -- extra für den, der es erledigt hat
	perCleanPercent = 1.5,
	fullBonus = 60,
	timeBonusPerSecond = 0.25, -- übrige Sekunden bei 100 %
	banish = 5,
	rescue = 5,
}

Config.StartCash = 0

return Config
