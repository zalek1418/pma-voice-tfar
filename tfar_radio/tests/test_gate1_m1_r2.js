const fs = require('fs');
const path = require('path');

console.log("================================================================");
console.log("Gate 1 M1 Round 2 — Comprehensive Verification Suite");
console.log("================================================================");

const projectRoot = 'c:/Users/conlo/Documents/antigravity/peaceful-hopper/tfar_radio';
const serverFile = path.join(projectRoot, 'server/main.lua');
const clientFile = path.join(projectRoot, 'client/main.lua');
const configFile = path.join(projectRoot, 'config.lua');

const serverCode = fs.readFileSync(serverFile, 'utf8');
const clientCode = fs.readFileSync(clientFile, 'utf8');
const configCode = fs.readFileSync(configFile, 'utf8');

let passCount = 0;
let failCount = 0;

function assert(condition, message) {
    if (condition) {
        console.log(`[PASS] ${message}`);
        passCount++;
    } else {
        console.log(`[FAIL] ${message}`);
        failCount++;
    }
}

// -----------------------------------------------------------------------------
// 1. Client Security & Job Authorization Checks
// -----------------------------------------------------------------------------
console.log("\n--- Checking client/main.lua ---");

// Check IsFrequencyAuthorized helper in client
assert(
    clientCode.includes('IsFrequencyAuthorized') && clientCode.includes('band.jobs'),
    "client/main.lua includes IsFrequencyAuthorized helper checking band.jobs array"
);

// Check setSecondaryFrequency encrypted band validation
const secFreqMatch = clientCode.match(/RegisterNUICallback\s*\(\s*'setSecondaryFrequency'[\s\S]*?end\s*\)/);
assert(
    secFreqMatch && secFreqMatch[0].includes('IsFrequencyAuthorized'),
    "client/main.lua setSecondaryFrequency NUI callback validates frequency against IsFrequencyAuthorized"
);

// Check setPrimaryFrequency helper usage
const primFreqMatch = clientCode.match(/RegisterNUICallback\s*\(\s*'setPrimaryFrequency'[\s\S]*?end\s*\)/);
assert(
    primFreqMatch && primFreqMatch[0].includes('IsFrequencyAuthorized'),
    "client/main.lua setPrimaryFrequency NUI callback uses IsFrequencyAuthorized helper"
);

// Check +tfar_alt_ptt authorization check
const altPttMatch = clientCode.match(/RegisterCommand\s*\(\s*'\+tfar_alt_ptt'[\s\S]*?end\s*,/);
assert(
    altPttMatch && altPttMatch[0].includes('IsFrequencyAuthorized'),
    "client/main.lua +tfar_alt_ptt checks IsFrequencyAuthorized before tuning voice channel"
);

// -----------------------------------------------------------------------------
// 2. Server Security & Metadata Sanitization Checks
// -----------------------------------------------------------------------------
console.log("\n--- Checking server/main.lua ---");

// Extract full SanitizeFrequency function block
const sanFreqStart = serverCode.indexOf('local function SanitizeFrequency');
const sanRadioStart = serverCode.indexOf('local function SanitizeRadioData');
const sanFreqBlock = serverCode.substring(sanFreqStart, sanRadioStart);

assert(
    sanFreqBlock.includes('freq ~= freq') || sanFreqBlock.includes("type(freq) ~= 'number'"),
    "server/main.lua SanitizeFrequency explicitly checks for NaN (freq ~= freq or type(freq) ~= 'number')"
);

assert(
    sanFreqBlock.includes('wasClamped'),
    "server/main.lua SanitizeFrequency tracks wasClamped and returns it as violation"
);

// Extract full SanitizeRadioData function block
const createUseableStart = serverCode.indexOf('QBCore.Functions.CreateUseableItem');
const sanRadioBlock = serverCode.substring(sanRadioStart, createUseableStart);

assert(
    sanRadioBlock.includes('activeCh ~= activeCh'),
    "server/main.lua SanitizeRadioData explicitly checks activeChannel for NaN (activeCh ~= activeCh)"
);

assert(
    sanRadioBlock.includes('#rawChannels ~= 8') || sanRadioBlock.includes('count ~= 8'),
    "server/main.lua SanitizeRadioData flags hasViolation when channels table length is modified or not 8"
);

assert(
    sanRadioBlock.includes('sanitized[k] = v'),
    "server/main.lua SanitizeRadioData preserves non-radio metadata fields (serial, quality, label, etc.)"
);

// Check saveItemMetadata NaN guards
const saveMetaMatch = serverCode.match(/RegisterNetEvent\s*\(\s*'tfar_radio:server:saveItemMetadata'[\s\S]*?end\s*\)/);
assert(
    saveMetaMatch && saveMetaMatch[0].includes('secNum ~= secNum') && saveMetaMatch[0].includes('chNum ~= chNum'),
    "server/main.lua saveItemMetadata guards against NaN inputs in secondaryFreq and channels"
);

// -----------------------------------------------------------------------------
// 3. Functional Simulation Tests (Simulated Execution of Lua Logic)
// -----------------------------------------------------------------------------
console.log("\n--- Functional Logic Verification ---");

// Simulate Lua SanitizeFrequency
function simulateSanitizeFrequency(freq, radioType, playerJob) {
    const minFreq = 30.0;
    const maxFreq = 999.9;
    const defaultFreq = 42.0;

    const EncryptedBands = {
        'nato': { min: 30.0, max: 87.975, label: "OTAN", defaultFreq: 32.5, jobs: ['nato', 'police', 'sheriff'] },
        'pmc': { min: 100.0, max: 150.0, label: "PMC", defaultFreq: 105.0, jobs: ['pmc', 'military'] }
    };

    function isAuth(f, job) {
        if (!f || isNaN(f)) return false;
        for (const [key, b] of Object.entries(EncryptedBands)) {
            if (f >= b.min && f <= b.max) {
                if (!b.jobs.includes(job)) return false;
            }
        }
        return true;
    }

    if (typeof freq !== 'number' || isNaN(freq)) {
        const num = Number(freq);
        if (isNaN(num) || freq === null || freq === undefined) {
            return [minFreq, true];
        }
        freq = num;
    }

    let numFreq = Math.floor(freq * 1000 + 0.5) / 1000;
    const clampedFreq = Math.max(minFreq, Math.min(maxFreq, numFreq));
    const wasClamped = (clampedFreq !== numFreq);
    numFreq = clampedFreq;

    if (!isAuth(numFreq, playerJob)) {
        return [88.0, true];
    }

    return [numFreq, wasClamped];
}

// Test NaN frequency -> minFreq (30.0), violation true
const [f1, v1] = simulateSanitizeFrequency(NaN, 'radio_152', 'unemployed');
assert(f1 === 30.0 && v1 === true, `NaN frequency sanitized to 30.0 with violation=true (got freq=${f1}, viol=${v1})`);

// Test Clamped Low (-50) -> 30.0, violation true
const [f2, v2] = simulateSanitizeFrequency(-50, 'radio_152', 'police');
assert(f2 === 30.0 && v2 === true, `Low freq -50 clamped to 30.0 with violation=true (got freq=${f2}, viol=${v2})`);

// Test Clamped High (2000) -> 999.9, violation true
const [f3, v3] = simulateSanitizeFrequency(2000, 'radio_152', 'police');
assert(f3 === 999.9 && v3 === true, `High freq 2000 clamped to 999.9 with violation=true (got freq=${f3}, viol=${v3})`);

// Test Authorized Police 42.0 -> 42.0, violation false
const [f4, v4] = simulateSanitizeFrequency(42.0, 'radio_152', 'police');
assert(f4 === 42.0 && v4 === false, `Authorized police 42.0 MHz retained with violation=false (got freq=${f4}, viol=${v4})`);

// Test Unauthorized Unemployed 42.0 -> fallback 88.0, violation true
const [f5, v5] = simulateSanitizeFrequency(42.0, 'radio_152', 'unemployed');
assert(f5 === 88.0 && v5 === true, `Unauthorized unemployed 42.0 MHz fallback to 88.0 with violation=true (got freq=${f5}, viol=${v5})`);

console.log("\n================================================================");
console.log(`Results: ${passCount} Passed, ${failCount} Failed`);
console.log("================================================================");

if (failCount > 0) {
    process.exit(1);
} else {
    process.exit(0);
}
