local ItemCatalog = {}

ItemCatalog.ChaosChance = 0.5
ItemCatalog.MaxInventory = 3

ItemCatalog.Entries = {
	SpeedBoost = {
		Id = "SpeedBoost",
		Category = "Item",
		Kind = "Instant",
		Name = "Turbo-Schuhe",
		Description = "+60 % Laufgeschwindigkeit für 15 Sekunden.",
		Duration = 15,
		StartBid = 5,
		Weight = 10,
		Color = Color3.fromRGB(0, 220, 255),
	},
	SuperJump = {
		Id = "SuperJump",
		Category = "Item",
		Kind = "Instant",
		Name = "Sprungfedern",
		Description = "Deutlich höhere Sprünge für 15 Sekunden.",
		Duration = 15,
		StartBid = 5,
		Weight = 9,
		Color = Color3.fromRGB(120, 255, 120),
	},
	RescueShield = {
		Id = "RescueShield",
		Category = "Item",
		Kind = "Instant",
		Name = "Rettungsschild",
		Description = "Rettet dich einmalig aus der Todeszone zurück in die Arena.",
		Duration = 0,
		StartBid = 15,
		Weight = 6,
		Color = Color3.fromRGB(80, 160, 255),
	},
	GoldRush = {
		Id = "GoldRush",
		Category = "Item",
		Kind = "Instant",
		Name = "Goldrausch",
		Description = "Doppelte Münzen für 20 Sekunden.",
		Duration = 20,
		StartBid = 5,
		Weight = 8,
		Color = Color3.fromRGB(255, 200, 40),
	},
	Shockwave = {
		Id = "Shockwave",
		Category = "Item",
		Kind = "Usable",
		Name = "Schockwelle",
		Description = "Benutzbar: Schleudert alle Gegner in deiner Nähe weg.",
		Duration = 0,
		StartBid = 10,
		Weight = 8,
		Color = Color3.fromRGB(255, 0, 170),
	},
	RocketDash = {
		Id = "RocketDash",
		Category = "Item",
		Kind = "Usable",
		Name = "Raketen-Dash",
		Description = "Benutzbar: Katapultiert dich blitzschnell nach vorne.",
		Duration = 0,
		StartBid = 5,
		Weight = 8,
		Color = Color3.fromRGB(255, 140, 0),
	},
	ShrinkArena = {
		Id = "ShrinkArena",
		Category = "Chaos",
		Kind = "Chaos",
		Name = "Arena-Schrumpfung",
		Description = "Die Arena schrumpft dauerhaft um 20 %.",
		Duration = 3,
		StartBid = 10,
		Weight = 6,
		Color = Color3.fromRGB(255, 60, 60),
	},
	LowGravity = {
		Id = "LowGravity",
		Category = "Chaos",
		Kind = "Chaos",
		Name = "Schwerelos",
		Description = "Die Schwerkraft sinkt 12 Sekunden lang drastisch.",
		Duration = 12,
		StartBid = 5,
		Weight = 6,
		Color = Color3.fromRGB(170, 120, 255),
	},
	MeteorShower = {
		Id = "MeteorShower",
		Category = "Chaos",
		Kind = "Chaos",
		Name = "Meteoritenhagel",
		Description = "10 Sekunden Meteoriten! Der Auslöser ist immun.",
		Duration = 10,
		StartBid = 15,
		Weight = 5,
		Color = Color3.fromRGB(255, 90, 20),
	},
	Windstorm = {
		Id = "Windstorm",
		Category = "Chaos",
		Kind = "Chaos",
		Name = "Sturmböe",
		Description = "10 Sekunden heftiger Wind! Der Auslöser ist immun.",
		Duration = 10,
		StartBid = 10,
		Weight = 5,
		Color = Color3.fromRGB(150, 220, 255),
	},
	CoinRain = {
		Id = "CoinRain",
		Category = "Chaos",
		Kind = "Chaos",
		Name = "Münzregen",
		Description = "20 Bonus-Münzen regnen auf die Arena.",
		Duration = 4,
		StartBid = 5,
		Weight = 5,
		Color = Color3.fromRGB(255, 220, 80),
	},
}

function ItemCatalog.Get(id)
	if typeof(id) ~= "string" then
		return nil
	end
	return ItemCatalog.Entries[id]
end

function ItemCatalog.GetByCategory(category)
	local result = {}
	for _, entry in pairs(ItemCatalog.Entries) do
		if entry.Category == category then
			table.insert(result, entry)
		end
	end
	table.sort(result, function(a, b)
		return a.Id < b.Id
	end)
	return result
end

function ItemCatalog.PickRandom(category, rng)
	local pool = ItemCatalog.GetByCategory(category)
	local totalWeight = 0
	for _, entry in ipairs(pool) do
		totalWeight += entry.Weight
	end
	local roll = rng:NextNumber() * totalWeight
	for _, entry in ipairs(pool) do
		roll -= entry.Weight
		if roll <= 0 then
			return entry
		end
	end
	return pool[#pool]
end

return ItemCatalog
