local SoundService = game:GetService("SoundService")
local ContentProvider = game:GetService("ContentProvider")
local Debris = game:GetService("Debris")

local SoundController = {}

local SOUND_IDS = {
	Coin = "rbxasset://sounds/electronicpingshort.wav",
	AuctionStart = "rbxasset://sounds/swoosh.wav",
	Bid = "rbxasset://sounds/clickfast.wav",
	Tick = "rbxasset://sounds/clickfast.wav",
	Sold = "rbxasset://sounds/electronicpingshort.wav",
	Chaos = "rbxasset://sounds/swoosh.wav",
	Eliminated = "rbxasset://sounds/action_jump_land.mp3",
	Victory = "rbxasset://sounds/electronicpingshort.wav",
	UseItem = "rbxasset://sounds/swoosh.wav",
}

local SOUND_SETTINGS = {
	Coin = { Volume = 0.35, Speed = 2 },
	AuctionStart = { Volume = 0.6, Speed = 0.9 },
	Bid = { Volume = 0.5, Speed = 1.2 },
	Tick = { Volume = 0.4, Speed = 1.8 },
	Sold = { Volume = 0.6, Speed = 0.8 },
	Chaos = { Volume = 0.9, Speed = 0.5 },
	Eliminated = { Volume = 1, Speed = 0.6 },
	Victory = { Volume = 0.9, Speed = 1.6 },
	UseItem = { Volume = 0.6, Speed = 1.3 },
}

local soundGroup = nil
local templates = {}

function SoundController.Init()
	if soundGroup then
		return
	end
	soundGroup = Instance.new("SoundGroup")
	soundGroup.Name = "AuctionArenaSFX"
	soundGroup.Volume = 0.8
	soundGroup.Parent = SoundService

	local preloadList = {}
	for name, soundId in pairs(SOUND_IDS) do
		local settings = SOUND_SETTINGS[name]
		local sound = Instance.new("Sound")
		sound.Name = name
		sound.SoundId = soundId
		sound.Volume = settings and settings.Volume or 0.5
		sound.PlaybackSpeed = settings and settings.Speed or 1
		sound.SoundGroup = soundGroup
		sound.Parent = soundGroup
		templates[name] = sound
		table.insert(preloadList, sound)
	end

	task.spawn(function()
		ContentProvider:PreloadAsync(preloadList, function(contentId, status)
			if status ~= Enum.AssetFetchStatus.Success then
				warn("[AuctionArena] Sound konnte nicht geladen werden: " .. tostring(contentId))
			end
		end)
	end)
end

function SoundController.Play(name, pitchVariation, volumeMultiplier)
	local template = templates[name]
	if not template then
		return
	end
	local sound = template:Clone()
	if pitchVariation and pitchVariation > 0 then
		sound.PlaybackSpeed = template.PlaybackSpeed * (1 + (math.random() - 0.5) * pitchVariation)
	end
	if volumeMultiplier then
		sound.Volume = template.Volume * volumeMultiplier
	end
	sound.Parent = soundGroup
	sound.Ended:Once(function()
		sound:Destroy()
	end)
	sound:Play()
	Debris:AddItem(sound, 10)
end

return SoundController
