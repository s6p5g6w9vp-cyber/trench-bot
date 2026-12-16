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
Config.Flashlight = { angle = 32, banishTime = 0.5 }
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
	sightRate = 7, -- pro Sekunde, während der Geist dich sieht
	darkRate = 0.5,
	darkCap = 50, -- höher steigt die Angst im Dunkeln nicht -- pro Sekunde im dunklen Haus ohne Taschenlampe
	vanRecover = 15, -- pro Sekunde im Van
	litRecover = 3, -- pro Sekunde in hellen Räumen
	scareAmount = 25, -- wenn der Geist ganz nah kommt
	scareDistance = 7,
	scareCooldown = 8,
	selfRecover = 15, -- Sekunden: danach steht man allein wieder auf (sonst wäre man allein für immer eingefroren)
	rescueHold = 1.5, -- Sekunden anleuchten oder Knopf halten zum Retten
	afterRescue = 40,
}

-- Geist
Config.Ghost = {
	startDelay = 25, -- Sekunden nach Schichtbeginn, bis der Geist erscheint
	speed = 7,
	chaseSpeed = 9,
	sightRange = 45,
	chaseTime = 6,
	banishedFor = 22,
	flickerCooldown = 4,
	sabotageMin = 60,
	sabotageMax = 95,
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

-- Mehr Spieler = mehr Dreck (Faktor pro zusätzlichem Spieler, gedeckelt)
Config.PlayerScaling = { perPlayer = 0.2, max = 2.0 }

-- Mit Freunden spielen: +10 % Geld pro Freund auf dem Server (max. +30 %)
Config.FriendBonus = { perFriend = 0.1, max = 0.3 }

-- Robux: IDs aus dem Creator Hub eintragen (0 = noch nicht angelegt, Knopf zeigt "Coming soon")
Config.GamePasses = {
	DoubleCash = 0, -- 2x Geld nach jeder Schicht
}
Config.Products = {
	{ key = "CashSmall", id = 0, cash = 500, label = "💵 Cash Bag  +$500" },
	{ key = "CashBig", id = 0, cash = 3000, label = "💰 Cash Truck  +$3000" },
}

-- Sounds: "rbxasset://..." sind eingebaute Roblox-Sounds (immer verfügbar).
-- Leere IDs ("") bitte im Creator Store (Audio) suchen und als "rbxassetid://123..." eintragen,
-- z. B. "horror ambience", "ghost whisper", "jumpscare", "vacuum".
Config.Sounds = {
	Ambience = { id = "", volume = 0.35 }, -- Grusel-Hintergrund im Einsatz (Schleife)
	LobbyMusic = { id = "", volume = 0.25 }, -- ruhige Musik am Van (Schleife)
	Scare = { id = "rbxasset://sounds/swoosh.wav", volume = 0.6, pitch = 1.1 },
	Heartbeat = { id = "rbxasset://sounds/action_jump_land.mp3", volume = 0.7, pitch = 0.45 },
	Mop = { id = "rbxasset://sounds/splat.wav", volume = 0.6 },
	Clean = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.5, pitch = 1.3 },
	Vacuum = { id = "rbxasset://sounds/action_swim.mp3", volume = 0.5, pitch = 1.8 }, -- Schleife beim Saugen
	Click = { id = "rbxasset://sounds/clickfast.wav", volume = 0.6 },
	Door = { id = "rbxasset://sounds/snap.wav", volume = 0.8, pitch = 0.5 },
	PowerOut = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.9, pitch = 0.35 },
	Banish = { id = "rbxasset://sounds/swoosh.wav", volume = 0.9, pitch = 1.4 },
	Reward = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.7, pitch = 1.6 },
	Error = { id = "rbxasset://sounds/clickfast.wav", volume = 0.6, pitch = 0.5 },
}

return Config
