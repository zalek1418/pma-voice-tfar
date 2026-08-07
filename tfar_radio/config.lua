Config = {}
Config.Debug = false

-- Keybindings
Config.RadioKey = 'K'              -- Open Radio UI (Separate from PTT N key)
Config.AltRadioKey = 'LMENU'       -- Secondary PTT (Alt Key)

-- Frequency Limits
Config.MinFrequency = 30.0
Config.MaxFrequency = 999.9

-- Server Metadata Save Rate Limiting / Debounce (in milliseconds)
Config.MetadataSaveCooldown = 1000

-- Faction Encrypted Frequency Bands
Config.EncryptedBands = {
    ['nato'] = {
        min = 30.0,
        max = 87.975,
        label = "OTAN Secure Tactical",
        defaultFreq = 32.5,
        jobs = { 'nato', 'police', 'sheriff' }
    },
    ['pmc'] = {
        min = 100.0,
        max = 150.0,
        label = "PMC Secure Tactical",
        defaultFreq = 105.0,
        jobs = { 'pmc', 'military' }
    }
}

-- Radio Volume Levels
Config.VolumeLevels = {
    [1] = 0.2, -- Whisper
    [2] = 0.5, -- Normal
    [3] = 0.8, -- Yell
    [4] = 1.0  -- Max
}

-- Sound Effects Configuration
Config.Sounds = {
    ['mic_click_start'] = 'sounds/sw/local_start.wav',
    ['mic_click_end'] = 'sounds/sw/local_end.wav',
    ['remote_start'] = 'sounds/sw/remote_start.wav',
    ['remote_end'] = 'sounds/sw/remote_end.wav',
    ['button_click'] = 'sounds/official/switchClick.wav',
    ['button_push'] = 'sounds/official/switchPush.wav',
    ['knob_turn'] = 'sounds/official/softClick.wav',
    ['power_on'] = 'sounds/official/hardPush.wav',
    ['power_off'] = 'sounds/official/softPush.wav'
}

-- Radios Definition
Config.Radios = {
    ['radio_152'] = {
        name = 'AN/PRC-152 (Short Range)',
        type = 'sr',
        image = 'images/152.png',
        defaultFreq = 42.0,
        range = 3000.0
    },
    ['radio_117f'] = {
        name = 'RT-1523G / AN/PRC-117F (Long Range)',
        type = 'lr',
        image = 'images/rt1523g.png',
        defaultFreq = 112.0,
        range = 15000.0
    }
}

-- Vehicle Intercom (ICS) Enabled Classes
Config.ICSVehicleClasses = {
    [15] = true, -- Helicopters
    [16] = true, -- Planes
    [19] = true, -- Military Armored Vehicles
}

-- Repeater Antenna Config
Config.RepeaterModel = `prop_antenna_01`
Config.RepeaterBoostRange = 5000.0

-- Repeater deployment security / limits
Config.RepeaterCooldown = 30
Config.MaxGlobalRepeaters = 10
Config.MaxPlayerRepeaters = 2
Config.RepeaterLifetime = 3600
Config.RepeaterDeployTimeout = 20

-- ============================================================
-- Debug Tool
-- ============================================================
Config.Debug = true
Config.DebugAdminOnly = false