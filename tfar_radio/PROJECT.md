# Project: tfar_radio Security & Bugfix Initiative

## Architecture
- FiveM Resource: tfar_radio (QBCore framework, pma-voice integration, Howler JS audio, WebAudio API static noise)
- Framework dependencies: QBCore (QBCore.Functions.GetPlayer, CreateUseableItem, TriggerCallback), pma-voice (exports['pma-voice']:setRadioChannel, setEffectSubmix, etc.)
- Shared files: `config.lua`, `fxmanifest.lua`
- Server files: `server/main.lua`
- Client files: `client/main.lua`, `client/repeater.lua`
- NUI Frontend: `html/index.html`, `html/style.css`, `html/js/app.js`, `html/js/howler.min.js`, `html/sounds/*`

## Feature Inventory
Every requirement from R1 through R5 is mapped to a specific milestone.

| # | Feature | Description | Milestone | Source |
|---|---------|-------------|-----------|--------|
| 1 | Server Metadata Save Contract & Type Verification | Client sends radioType; server verifies player, valid slot, slot item exists, and item.name matches radioType | M1 | R1.1, R1.2 |
| 2 | Server Metadata Clamping & Sanitization | Clamp activeChannel (1..8), 8 numeric freqs (Min..Max Freq), secondaryFreq, volume index (1..4). Reset invalid stored metadata. | M1 | R1.3, R1.5 |
| 3 | Server Encrypted Band Enforcement | Enforce Config.EncryptedBands on primary preset channels and secondaryFreq against player job server-side | M1 | R1.4 |
| 4 | Server Metadata Save Rate Limiting | Rate limit / debounce saveItemMetadata to prevent DB and inventory spam | M1 | R1.6 |
| 5 | Radio Item Possession & Auto-Close | Command /tfar_radio checks item ownership. Close UI & stop transmission if radio item lost while open. | M2 | R2.1-R2.6 |
| 6 | Repeater Deployment Security & Lifecycle | Two-step server deployment validation (possession, cooldown, global/per-player limits, pos check -> progressbar -> confirmation -> item removal & prop spawn). Expired cleanup & sync. | M2 | R2.7-R2.12 |
| 7 | NUI HTML DOM Structure & Button Wiring | Valid HTML5, include all LCD elements and required buttons (btn-ch-up, btn-ch-down, keypad 0-9 & dot button). Load local Howler/CSS/JS. | M3 | R3.1-R3.4 |
| 8 | CSS Layout & Hotspot Calibration | Fix `{` rule to `* {`. Calibrate button positioning & pointer-events to eliminate hotspot overlaps (btn-key-clr/btn-close, btn-key-0/btn-stereo, btn-key-0/btn-speaker). | M3 | R3.5-R3.7 |
| 9 | JS State Machine, Audio & Event Handling | Maintain `isRadioOpen`, ignore keyboard when closed, null checks, parse JSON `{ powered }` in togglePower, sync stereo/speaker modes on open, cache Howler sounds, mute static noise on close. | M3 | R3.8-R3.15 |
| 10 | Resource Stop & Audio Lifecycle Cleanup | Delete submixes on resource stop, reset talker submixes, clear activeRadioTalkers, reset pma-voice channel, call SetNuiFocus(false, false) on stop/close/power off. | M4 | R4.1-R4.3, R4.6 |
| 11 | ALT PTT Behavior & Frequency Security | ALT PTT release restores primary channel if powered on, sets channel 0 if off. Client NUI callback validation & encrypted band checks for secondary freq. Init job on resource start. | M4 | R4.4, R4.5, R4.7-R4.9 |
| 12 | Performance Optimization & Stability | Signal loop interval to >=1000ms, updateSignalOcclusion NUI thresholding, client UI save debouncing, nil guards for Config.Radios[currentRadio]. | M4 | R5.1-R5.5 |

## Milestones
| # | Name | Scope | Dependencies | Status |
|---|------|-------|-------------|--------|
| M1 | Server Security & Metadata Validation | `server/main.lua`, `config.lua`, `fxmanifest.lua` | None | DONE |
| M2 | Item Possession & Repeater Security | `client/repeater.lua`, `client/main.lua`, `server/main.lua`, `config.lua` | M1 | IN_PROGRESS |
| M3 | NUI HTML, CSS, JS Reliability | `html/index.html`, `html/style.css`, `html/js/app.js` | None | DONE |
| M4 | Client Audio, Submix, PTT & Performance | `client/main.lua`, `config.lua` | M1, M3 | PLANNED |

## Interface Contracts

### Client ↔ Server Metadata Save
- Event: `TriggerServerEvent('tfar_radio:server:saveItemMetadata', slot, radioType, radioData)`
- Parameters:
  - `slot` (number): Inventory slot index
  - `radioType` (string): 'radio_152' or 'radio_117f'
  - `radioData` (table): `{ activeChannel = number, channels = table (8 numbers), secondaryFreq = number, volume = number }`

### Client ↔ Server Repeater Deployment Callback
- Callback: `QBCore.Functions.TriggerCallback('tfar_radio:server:requestRepeaterDeploy', function(success, reason)...)`
- Event: `TriggerServerEvent('tfar_radio:server:confirmRepeaterDeploy', netPos)`

### Client NUI ↔ Lua Callbacks
- `togglePower`: returns JSON `{ powered = boolean }`
- `saveRadioData`: debounced client payload to server
- `closeRadio`: calls `SetNuiFocus(false, false)` and resets audio/talker state

## Code Layout
```
tfar_radio/
├── fxmanifest.lua
├── config.lua
├── server/
│   └── main.lua
├── client/
│   ├── main.lua
│   └── repeater.lua
└── html/
    ├── index.html
    ├── style.css
    ├── js/
    │   ├── app.js
    │   └── howler.min.js
    └── sounds/
        ├── click.ogg
        ├── ptt_on.ogg
        ├── ptt_off.ogg
        └── static.ogg
```
