--!strict
local Config = require(script.Parent.Config)

local Util = {}

local SUFFIXES = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }

function Util.format(n: number): string
	if n < 1000 then
		return tostring(math.floor(n))
	end
	local i = 1
	while n >= 1000 and i < #SUFFIXES do
		n /= 1000
		i += 1
	end
	return string.format(n >= 100 and "%.0f%s" or "%.1f%s", n, SUFFIXES[i])
end

function Util.upgradeCost(key: string, level: number): number
	local u = Config.Upgrades[key]
	return math.floor(u.base * u.growth ^ level)
end

function Util.rebirthCost(rebirths: number): number
	return math.floor(Config.RebirthBaseCost * Config.RebirthCostGrowth ^ rebirths)
end

function Util.capacity(data: any, vip: boolean): number
	local u = Config.Upgrades.Capacity
	return u.start + data.upgrades.Capacity * u.step + (vip and 8 or 0)
end

function Util.luck(data: any, vip: boolean): number
	return data.upgrades.Luck * Config.Upgrades.Luck.step + (vip and 0.5 or 0)
end

function Util.multiplier(data: any, double: boolean): number
	return (1 + data.rebirths * Config.RebirthBonus) * (double and 2 or 1)
end

function Util.baseIncome(slimes: { number }): number
	local total = 0
	for tier, count in slimes do
		total += Config.Tiers[tier].income * count
	end
	return total
end

function Util.slimeCount(slimes: { number }): number
	local total = 0
	for _, count in slimes do
		total += count
	end
	return total
end

-- Einkommen inkl. Mutationen (ohne Multiplikator)
function Util.totalIncome(data: any): number
	local total = Util.baseIncome(data.slimes)
	for _, m in Config.Mutations do
		total += Util.baseIncome(data[m.key]) * m.mult
	end
	return total
end

function Util.totalSlimes(data: any): number
	local total = Util.slimeCount(data.slimes)
	for _, m in Config.Mutations do
		total += Util.slimeCount(data[m.key])
	end
	return total
end

function Util.petRadius(level: number): number
	return Config.PetBaseRadius + (level - 1) * Config.PetRadiusStep
end

function Util.petInterval(level: number): number
	return Config.PetBaseInterval - (level - 1) * Config.PetIntervalStep
end

return Util
