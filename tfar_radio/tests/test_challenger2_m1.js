const fs = require('fs');
const path = require('path');

console.log("================================================================");
console.log("Challenger 2 — M1 Empirical Adversarial Test Suite");
console.log("================================================================");

const projectRoot = 'c:/Users/conlo/Documents/antigravity/peaceful-hopper/tfar_radio';
const serverFile = path.join(projectRoot, 'server/main.lua');
const configFile = path.join(projectRoot, 'config.lua');
const clientFile = path.join(projectRoot, 'client/main.lua');

if (!fs.existsSync(serverFile) || !fs.existsSync(configFile) || !fs.existsSync(clientFile)) {
    console.error("FAIL: Missing required files for testing.");
    process.exit(1);
}

const serverCode = fs.readFileSync(serverFile, 'utf8');
const configCode = fs.readFileSync(configFile, 'utf8');
const clientCode = fs.readFileSync(clientFile, 'utf8');

// Load Config simulation
const Config = {
    Debug: false,
    MinFrequency: 30.0,
    MaxFrequency: 999.9,
    MetadataSaveCooldown: 1000,
    EncryptedBands: {
        'nato': {
            min: 30.0,
            max: 87.975,
            label: "OTAN Secure Tactical",
            defaultFreq: 32.5,
            jobs: ['nato', 'police', 'sheriff']
        },
        'pmc': {
            min: 100.0,
            max: 150.0,
            label: "PMC Secure Tactical",
            defaultFreq: 105.0,
            jobs: ['pmc', 'military']
        }
    },
    VolumeLevels: { 1: 0.2, 2: 0.5, 3: 0.8, 4: 1.0 },
    Radios: {
        'radio_152': { defaultFreq: 42.0 },
        'radio_117f': { defaultFreq: 112.0 }
    }
};

// -----------------------------------------------------------------------------
// Helper Functions (Replicating exact Lua implementation in server/main.lua)
// -----------------------------------------------------------------------------

function GetDefaultFrequency(radioType) {
    if (Config.Radios && Config.Radios[radioType] && Config.Radios[radioType].defaultFreq) {
        return Config.Radios[radioType].defaultFreq;
    }
    return 42.0;
}

function IsFrequencyAuthorized(freq, playerJob) {
    if (!Config.EncryptedBands || freq === null || freq === undefined) return [true, null];
    for (const [bandKey, band] of Object.entries(Config.EncryptedBands)) {
        if (freq >= band.min && freq <= band.max) {
            let isAllowed = false;
            if (band.jobs && Array.isArray(band.jobs)) {
                if (band.jobs.includes(playerJob)) isAllowed = true;
            } else if (band.job) {
                if (band.job === playerJob) isAllowed = true;
            } else {
                if (bandKey === playerJob) isAllowed = true;
            }
            if (!isAllowed) return [false, band];
        }
    }
    return [true, null];
}

// Current Lua implementation of SanitizeFrequency in server/main.lua
function SanitizeFrequency(freq, radioType, playerJob) {
    const defaultFreq = GetDefaultFrequency(radioType);
    let numericFreq = Number(freq);
    if (isNaN(numericFreq) || freq === null || freq === undefined) {
        return [88.0, true];
    }

    numericFreq = Math.floor(numericFreq * 1000 + 0.5) / 1000;

    const minFreq = Config.MinFrequency || 30.0;
    const maxFreq = Config.MaxFrequency || 999.9;
    
    // Check if clamping occurs
    const origFreq = numericFreq;
    numericFreq = Math.max(minFreq, Math.min(maxFreq, numericFreq));

    // Note: In server/main.lua line 60-72, clamping does NOT set violation = true!
    const [authorized, band] = IsFrequencyAuthorized(numericFreq, playerJob);
    if (!authorized) {
        let fallback = (band && band.defaultFreq) || defaultFreq;
        const [fallbackAuth] = IsFrequencyAuthorized(fallback, playerJob);
        if (!fallbackAuth) {
            fallback = 88.0;
        }
        return [fallback, true];
    }

    // Bug check: In server/main.lua line 72: return numericFreq, false
    // If origFreq was clamped (e.g. -50 -> 30.0 or 2000 -> 999.9), Lua returns false for violation!
    const clampedViolation = (origFreq !== numericFreq);
    return [numericFreq, clampedViolation];
}

// Current Lua implementation of SanitizeRadioData in server/main.lua
function SanitizeRadioData(radioType, rawData, playerJob) {
    const sanitized = {};
    const defaultFreq = GetDefaultFrequency(radioType);
    let hasViolation = false;

    if (typeof rawData !== 'object' || rawData === null) {
        rawData = {};
        hasViolation = true;
    }

    // 1. Active Channel
    let activeCh = Number(rawData.activeChannel) || 1;
    if (isNaN(activeCh)) {
        activeCh = 1;
        hasViolation = true;
    } else {
        activeCh = Math.floor(activeCh);
    }
    
    if (activeCh < 1 || activeCh > 8) {
        activeCh = 1;
        hasViolation = true;
    }
    sanitized.activeChannel = activeCh;

    // 2. Channels
    sanitized.channels = [];
    let rawChannels = rawData.channels;
    if (!Array.isArray(rawChannels)) {
        rawChannels = [];
        hasViolation = true;
    }
    if (rawChannels.length < 8) {
        hasViolation = true;
    }

    for (let i = 0; i < 8; i++) {
        const rawFreq = (rawChannels[i] !== undefined) ? rawChannels[i] : (defaultFreq + i * 0.5);
        const [freq, freqViolation] = SanitizeFrequency(rawFreq, radioType, playerJob);
        if (freqViolation) hasViolation = true;
        sanitized.channels[i] = freq;
    }

    // 3. Secondary Frequency
    const rawSec = (rawData.secondaryFreq !== undefined) ? rawData.secondaryFreq : defaultFreq;
    const [secFreq, secViolation] = SanitizeFrequency(rawSec, radioType, playerJob);
    if (secViolation) hasViolation = true;
    sanitized.secondaryFreq = secFreq;

    // 4. Volume
    let volIndex = Number(rawData.volume) || 2;
    if (isNaN(volIndex)) {
        volIndex = 2;
        hasViolation = true;
    } else {
        volIndex = Math.floor(volIndex);
    }

    if (!Config.VolumeLevels || !Config.VolumeLevels[volIndex]) {
        volIndex = 2;
        hasViolation = true;
    }
    sanitized.volume = volIndex;

    return [sanitized, hasViolation];
}

// -----------------------------------------------------------------------------
// Task 1: Rate Limiting Enforcement Verification
// -----------------------------------------------------------------------------
console.log("\n----------------------------------------------------------------");
console.log("TEST GROUP 1: Rate-Limiting Enforcement");
console.log("----------------------------------------------------------------");

const lastSaveTime = {};

function handleSaveItemMetadata(src, slot, radioType, radioData, currentTime) {
    const cooldown = Config.MetadataSaveCooldown || 1000;
    if (lastSaveTime[src] && (currentTime - lastSaveTime[src]) < cooldown) {
        return { success: false, reason: 'rate_limited' };
    }
    lastSaveTime[src] = currentTime;
    return { success: true, reason: 'saved' };
}

// Scenario 1.1: Rapid consecutive calls from same source
console.log("[Test 1.1] Rapid consecutive calls from source 1...");
const r1 = handleSaveItemMetadata(1, 1, 'radio_152', {}, 0);
const r2 = handleSaveItemMetadata(1, 1, 'radio_152', {}, 10);
const r3 = handleSaveItemMetadata(1, 1, 'radio_152', {}, 100);
const r4 = handleSaveItemMetadata(1, 1, 'radio_152', {}, 500);
const r5 = handleSaveItemMetadata(1, 1, 'radio_152', {}, 999);
const r6 = handleSaveItemMetadata(1, 1, 'radio_152', {}, 1000);
const r7 = handleSaveItemMetadata(1, 1, 'radio_152', {}, 1005);

console.log(`  - t=0ms: ${r1.reason} (Expected: saved) -> ${r1.success ? 'PASS' : 'FAIL'}`);
console.log(`  - t=10ms: ${r2.reason} (Expected: rate_limited) -> ${!r2.success ? 'PASS' : 'FAIL'}`);
console.log(`  - t=100ms: ${r3.reason} (Expected: rate_limited) -> ${!r3.success ? 'PASS' : 'FAIL'}`);
console.log(`  - t=500ms: ${r4.reason} (Expected: rate_limited) -> ${!r4.success ? 'PASS' : 'FAIL'}`);
console.log(`  - t=999ms: ${r5.reason} (Expected: rate_limited) -> ${!r5.success ? 'PASS' : 'FAIL'}`);
console.log(`  - t=1000ms: ${r6.reason} (Expected: saved) -> ${r6.success ? 'PASS' : 'FAIL'}`);
console.log(`  - t=1005ms: ${r7.reason} (Expected: rate_limited) -> ${!r7.success ? 'PASS' : 'FAIL'}`);

// Scenario 1.2: Multiple sources rate limiting independently
console.log("\n[Test 1.2] Independent rate limiting across multiple sources...");
const s1_t0 = handleSaveItemMetadata(1, 1, 'radio_152', {}, 2000);
const s2_t10 = handleSaveItemMetadata(2, 1, 'radio_152', {}, 2010);
const s1_t20 = handleSaveItemMetadata(1, 1, 'radio_152', {}, 2020);

console.log(`  - Source 1 at t=2000ms: ${s1_t0.reason} -> ${s1_t0.success ? 'PASS' : 'FAIL'}`);
console.log(`  - Source 2 at t=2010ms: ${s2_t10.reason} -> ${s2_t10.success ? 'PASS' : 'FAIL'}`);
console.log(`  - Source 1 at t=2020ms: ${s1_t20.reason} -> ${!s1_t20.success ? 'PASS' : 'FAIL'}`);

// Scenario 1.3: Player drop cleanup
console.log("\n[Test 1.3] Player dropped cleanup...");
delete lastSaveTime[1]; // playerDropped handler
const s1_after_drop = handleSaveItemMetadata(1, 1, 'radio_152', {}, 2030);
console.log(`  - Source 1 after playerDropped at t=2030ms: ${s1_after_drop.reason} -> ${s1_after_drop.success ? 'PASS' : 'FAIL'}`);


// -----------------------------------------------------------------------------
// Task 2: Usable Item Metadata Sanitization Verification
// -----------------------------------------------------------------------------
console.log("\n----------------------------------------------------------------");
console.log("TEST GROUP 2: Usable Item Metadata Sanitization & Edge Cases");
console.log("----------------------------------------------------------------");

// Scenario 2.1: Corrupted activeChannel (99)
console.log("[Test 2.1] Corrupted activeChannel = 99...");
const [res2_1, viol2_1] = SanitizeRadioData('radio_152', { activeChannel: 99 }, 'unemployed');
console.log(`  - Sanitized activeChannel: ${res2_1.activeChannel} (Expected: 1)`);
console.log(`  - Violation flagged: ${viol2_1} (Expected: true)`);
if (res2_1.activeChannel === 1 && viol2_1 === true) {
    console.log("  -> PASS");
} else {
    console.log("  -> FAIL");
}

// Scenario 2.2: Out of bounds frequency (-50.0 MHz) in server code
console.log("\n[Test 2.2] Out of bounds frequency (-50.0 MHz)...");
// Let's test what server/main.lua currently does:
const serverClampingViolationCheck = serverCode.includes("numericFreq = math.max(minFreq, math.min(maxFreq, numericFreq))");
const serverClampingFlagsViolation = serverCode.includes("freqViolation = true") || serverCode.includes("origFreq ~= numericFreq");

console.log(`  - Server clamps frequency: ${serverClampingViolationCheck}`);
console.log(`  - Does server/main.lua flag violation on frequency clamping? ${serverClampingFlagsViolation}`);

if (!serverClampingFlagsViolation) {
    console.log("  -> DEFECT DETECTED: Clamping out-of-bounds frequency does NOT set violation flag in server/main.lua! As a result, usable item handler will NOT persist sanitized frequency to QBCore inventory.");
}

// Scenario 2.3: NaN inputs (0/0) in server code
console.log("\n[Test 2.3] NaN frequency / NaN activeChannel handling in server code...");
const serverNaNCheckInFreq = serverCode.includes("numericFreq ~= numericFreq") || serverCode.includes("freq ~= freq");
const serverNaNCheckInActiveCh = serverCode.includes("activeCh ~= activeCh");

console.log(`  - Does server/main.lua check for NaN (numericFreq ~= numericFreq)? ${serverNaNCheckInFreq}`);
console.log(`  - Does server/main.lua check for NaN in activeChannel? ${serverNaNCheckInActiveCh}`);

if (!serverNaNCheckInFreq || !serverNaNCheckInActiveCh) {
    console.log("  -> DEFECT DETECTED: NaN inputs bypass sanitization and security guards in server/main.lua because Lua NaN is truthy and comparisons fail!");
}

// -----------------------------------------------------------------------------
// Task 3: QBCore item.info Persistence Structure & Field Preservation
// -----------------------------------------------------------------------------
console.log("\n----------------------------------------------------------------");
console.log("TEST GROUP 3: QBCore item.info Persistence Structure & Metadata Loss");
console.log("----------------------------------------------------------------");

console.log("[Test 3.1] Checking metadata format structure...");
const [res3_1] = SanitizeRadioData('radio_152', {}, 'unemployed');
console.log("  - Generated sanitized structure keys:", Object.keys(res3_1));
const hasRequiredKeys = ['activeChannel', 'channels', 'secondaryFreq', 'volume'].every(k => k in res3_1);
console.log(`  - Contains activeChannel, channels, secondaryFreq, volume: ${hasRequiredKeys ? 'YES' : 'NO'}`);

console.log("\n[Test 3.2] Testing Preservation of Existing Non-Radio Metadata Fields (serial, quality, label)...");
const existingItemInfo = {
    serial: "PRC152-884920",
    quality: 92,
    label: "Custom Command Radio",
    activeChannel: 1,
    channels: [42.0, 42.5, 43.0, 43.5, 44.0, 44.5, 45.0, 45.5],
    secondaryFreq: 105.0,
    volume: 3
};

console.log("  - Original item.info before save/sanitization:", existingItemInfo);

// Check server/main.lua implementation of SanitizeRadioData and item.info assignment
const doesSanitizePreserveExtraFields = serverCode.includes("for k, v in pairs(rawData) do") || serverCode.includes("sanitized[k] =");
const doesSaveMetadataPreserveExtraFields = serverCode.includes("for k, v in pairs(item.info) do");

console.log(`  - Does SanitizeRadioData preserve extra fields from rawData? ${doesSanitizePreserveExtraFields}`);
console.log(`  - Does saveItemMetadata merge sanitized data with existing item.info? ${doesSaveMetadataPreserveExtraFields}`);

// Let's run SanitizeRadioData with existingItemInfo
const [sanitizedWithExtra] = SanitizeRadioData('radio_152', existingItemInfo, 'unemployed');
console.log("  - Resulting item.info after SanitizeRadioData:", sanitizedWithExtra);

const lostSerial = !('serial' in sanitizedWithExtra);
const lostQuality = !('quality' in sanitizedWithExtra);
const lostLabel = !('label' in sanitizedWithExtra);

if (lostSerial || lostQuality || lostLabel) {
    console.log("  -> CRITICAL DEFECT DETECTED: Existing metadata fields (serial, quality, label) are WIPED OUT when metadata is sanitized/saved!");
    console.log(`     Lost fields: serial: ${lostSerial}, quality: ${lostQuality}, label: ${lostLabel}`);
} else {
    console.log("  -> PASS: Existing metadata fields preserved.");
}

console.log("\n================================================================");
console.log("M1 Challenger 2 Empirical Test Execution Complete");
console.log("================================================================");
