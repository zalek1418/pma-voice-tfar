(function () {
    function getDebugResourceName() {
        const name = window.GetParentResourceName;

        if (typeof name === 'function') {
            return name();
        }

        if (typeof name === 'string') {
            return name;
        }

        return 'tfar_radio';
    }

    function sendTFARDebugError(type, payload) {
        try {
            fetch('https://' + getDebugResourceName() + '/tfar_js_error', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json'
                },
                body: JSON.stringify({
                    type: type,
                    payload: payload || {}
                })
            }).catch(() => { });
        } catch (err) {
            // Ignore debug reporting errors.
        }
    }

    window.addEventListener('error', function (event) {
        sendTFARDebugError('error', {
            message: event.message || 'Unknown JavaScript error',
            filename: event.filename || 'unknown',
            lineno: event.lineno || 0,
            colno: event.colno || 0
        });
    });

    window.addEventListener('unhandledrejection', function (event) {
        let reason = 'Unknown promise rejection';

        if (event.reason) {
            if (event.reason.message) {
                reason = event.reason.message;
            } else {
                reason = String(event.reason);
            }
        }

        sendTFARDebugError('promise', {
            reason: reason
        });
    });
})();

let primaryFreq = 42.0;
let secondaryFreq = 105.0;
let currentVolIndex = 2;
let isPowered = true;
let isInIntercom = false;
let activeRadio = 'radio_152';

let isRadioOpen = false;
let inputBuffer = "";

let activeChannel = 1;
let presetChannels = [42.0, 42.5, 43.0, 43.5, 44.0, 44.5, 45.0, 45.5];

let stereoMode = 0;
const stereoLabels = ["STEREO: L/R", "STEREO: L", "STEREO: R"];

let isSpeakerMode = false;

const soundCache = {};

function getResourceName() {
    const name = window.GetParentResourceName;

    if (typeof name === 'function') {
        return name();
    }

    if (typeof name === 'string') {
        return name;
    }

    return 'tfar_radio';
}

function playSound(path) {
    if (!path) return;

    if (typeof Howl === 'undefined') {
        console.error('Howler is not loaded.');
        return;
    }

    try {
        if (!soundCache[path]) {
            soundCache[path] = new Howl({
                src: [path],
                volume: 0.5
            });
        }

        soundCache[path].play();
    } catch (err) {
        console.error("Error playing sound:", path, err);
    }
}

// Web Audio API Static Noise Generator
let audioCtx = null;
let staticNoiseNode = null;
let noiseGainNode = null;

function initWebAudio() {
    if (audioCtx) return;

    try {
        const AudioContextClass = window.AudioContext || window.webkitAudioContext;
        if (!AudioContextClass) return;

        audioCtx = new AudioContextClass();

        const bufferSize = audioCtx.sampleRate * 2;
        const noiseBuffer = audioCtx.createBuffer(1, bufferSize, audioCtx.sampleRate);
        const output = noiseBuffer.getChannelData(0);

        for (let i = 0; i < bufferSize; i++) {
            output[i] = Math.random() * 2 - 1;
        }

        staticNoiseNode = audioCtx.createBufferSource();
        staticNoiseNode.buffer = noiseBuffer;
        staticNoiseNode.loop = true;

        noiseGainNode = audioCtx.createGain();
        noiseGainNode.gain.value = 0.0;

        staticNoiseNode.connect(noiseGainNode);
        noiseGainNode.connect(audioCtx.destination);

        staticNoiseNode.start();
    } catch (err) {
        console.error("Failed to initialize WebAudio:", err);
    }
}

function closeRadioNUI() {
    isRadioOpen = false;
    inputBuffer = "";

    const container = document.getElementById('radio-container');
    if (container) {
        container.className = 'hidden';
    }

    if (noiseGainNode && audioCtx) {
        noiseGainNode.gain.setTargetAtTime(0.0, audioCtx.currentTime, 0.05);
    }

    if (audioCtx && audioCtx.state === 'running') {
        audioCtx.suspend().catch(() => { });
    }

    fetch(`https://${getResourceName()}/closeRadio`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({})
    }).catch(err => {
        console.error('Error sending closeRadio callback:', err);
    });
}

// NUI Event Listener
window.addEventListener('message', (event) => {
    const data = event.data;

    if (!data || !data.action) return;

    if (data.action === "openRadio") {
        isRadioOpen = !!data.display;

        const container = document.getElementById('radio-container');

        if (isRadioOpen) {
            initWebAudio();

            if (audioCtx && audioCtx.state === 'suspended') {
                audioCtx.resume().catch(() => { });
            }

            activeRadio = data.radio || 'radio_152';

            if (container) {
                container.className = activeRadio === 'radio_117f' ? 'radio-117f' : 'radio-152';
            }

            activeChannel = (data.activeChannel && data.activeChannel >= 1 && data.activeChannel <= 8)
                ? data.activeChannel
                : 1;

            if (data.channels && Array.isArray(data.channels) && data.channels.length >= 8) {
                presetChannels = data.channels;
            }

            primaryFreq = typeof data.primaryFreq === 'number'
                ? data.primaryFreq
                : (presetChannels[activeChannel - 1] || 42.0);

            secondaryFreq = typeof data.secondaryFreq === 'number'
                ? data.secondaryFreq
                : 105.0;

            currentVolIndex = (data.volume && data.volume >= 1 && data.volume <= 4)
                ? data.volume
                : 2;

            isPowered = data.powered !== false;
            isInIntercom = !!data.intercom;

            if (typeof data.stereoMode === 'number') {
                stereoMode = data.stereoMode;
            } else {
                stereoMode = 0;
            }

            if (typeof data.speakerMode === 'boolean') {
                isSpeakerMode = data.speakerMode;
            } else {
                isSpeakerMode = false;
            }

            const bgElem = document.getElementById('radio-bg');
            if (bgElem) {
                if (data.radioData && data.radioData.image) {
                    bgElem.src = data.radioData.image;
                } else {
                    bgElem.src = activeRadio === 'radio_117f' ? 'images/rt1523g.png' : 'images/152.png';
                }
            }

            inputBuffer = "";
            updateLCD();
        } else {
            if (container) {
                container.className = 'hidden';
            }

            inputBuffer = "";

            if (noiseGainNode && audioCtx) {
                noiseGainNode.gain.setTargetAtTime(0.0, audioCtx.currentTime, 0.05);
            }

            if (audioCtx && audioCtx.state === 'running') {
                audioCtx.suspend().catch(() => { });
            }
        }
    } else if (data.action === "playSound") {
        playSound(data.sound);
    } else if (data.action === "updateSignalOcclusion") {
        if (noiseGainNode && audioCtx) {
            if (isRadioOpen && isPowered) {
                const targetGain = (typeof data.occlusion === 'number') ? data.occlusion * 0.25 : 0.0;
                noiseGainNode.gain.setTargetAtTime(targetGain, audioCtx.currentTime, 0.1);
            } else {
                noiseGainNode.gain.setTargetAtTime(0.0, audioCtx.currentTime, 0.05);
            }
        }
    }
});

function appendDigit(digit) {
    if (!isRadioOpen || !isPowered) return;

    if (digit === '.' && inputBuffer.includes('.')) return;
    if (inputBuffer.length >= 7) return;

    inputBuffer += digit;
    updateLCD();
}

function commitInputBuffer() {
    if (!isRadioOpen || !isPowered || !inputBuffer) return;

    const val = parseFloat(inputBuffer);

    if (!isNaN(val) && val >= 30.0 && val <= 999.9) {
        primaryFreq = val;
        presetChannels[activeChannel - 1] = val;
        updatePrimaryFreqServer();
    }

    inputBuffer = "";
    updateLCD();
}

function clearInputBuffer() {
    if (!isRadioOpen || !isPowered) return;

    inputBuffer = "";
    updateLCD();
}

function updateLCD() {
    const priElem = document.getElementById('primary-freq-val');
    const secElem = document.getElementById('secondary-freq-val');
    const pwrElem = document.getElementById('lcd-status');
    const icsElem = document.getElementById('lcd-ics');
    const volElem = document.getElementById('lcd-vol');
    const secModeElem = document.getElementById('lcd-sec');

    if (!isPowered) {
        if (priElem) priElem.innerText = "---.---";
        if (secElem) secElem.innerText = "---.---";
        if (pwrElem) pwrElem.innerText = "PWR: OFF";
        if (icsElem) icsElem.innerText = "ICS: OFF";
        if (volElem) volElem.innerText = "VOL: OFF";
        if (secModeElem) secModeElem.innerText = "STEREO: OFF";
        return;
    }

    if (priElem) {
        if (inputBuffer.length > 0) {
            priElem.innerText = inputBuffer.padEnd(7, '_');
        } else {
            priElem.innerText = `C${activeChannel}: ` + primaryFreq.toFixed(3).padStart(7, '0');
        }
    }

    if (secElem) secElem.innerText = secondaryFreq.toFixed(3).padStart(7, '0');
    if (pwrElem) pwrElem.innerText = "PWR: ON";
    if (icsElem) icsElem.innerText = isInIntercom ? "ICS: ACTIVE" : "ICS: OFF";

    const vols = [20, 50, 80, 100];
    if (volElem) volElem.innerText = `VOL: ${vols[currentVolIndex - 1] || 50}%`;

    if (secModeElem) secModeElem.innerText = stereoLabels[stereoMode] || "STEREO: L/R";
}

// Keypad buttons
document.querySelectorAll('[data-key]').forEach(btn => {
    btn.addEventListener('click', (e) => {
        if (!isRadioOpen || !isPowered) return;

        const key = e.currentTarget ? e.currentTarget.getAttribute('data-key') : e.target.getAttribute('data-key');
        if (!key) return;

        appendDigit(key);
    });
});

const entBtn = document.querySelector('.btn-key-ent');
if (entBtn) {
    entBtn.addEventListener('click', () => {
        if (!isRadioOpen || !isPowered) return;
        commitInputBuffer();
    });
}

const clrBtn = document.querySelector('.btn-key-clr');
if (clrBtn) {
    clrBtn.addEventListener('click', () => {
        if (!isRadioOpen || !isPowered) return;
        clearInputBuffer();
    });
}

// Channel navigation
const chUpBtn = document.querySelector('.btn-ch-up');
if (chUpBtn) {
    chUpBtn.addEventListener('click', () => {
        if (!isRadioOpen || !isPowered) return;

        activeChannel = activeChannel >= 8 ? 1 : activeChannel + 1;
        primaryFreq = presetChannels[activeChannel - 1] || 42.0;
        updatePrimaryFreqServer();
    });
}

const chDownBtn = document.querySelector('.btn-ch-down');
if (chDownBtn) {
    chDownBtn.addEventListener('click', () => {
        if (!isRadioOpen || !isPowered) return;

        activeChannel = activeChannel <= 1 ? 8 : activeChannel - 1;
        primaryFreq = presetChannels[activeChannel - 1] || 42.0;
        updatePrimaryFreqServer();
    });
}

// Stereo mode
const stereoBtn = document.querySelector('.btn-stereo');
if (stereoBtn) {
    stereoBtn.addEventListener('click', () => {
        if (!isRadioOpen || !isPowered) return;

        stereoMode = (stereoMode + 1) % 3;
        updateLCD();

        fetch(`https://${getResourceName()}/setStereoMode`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ mode: stereoMode })
        }).catch(err => console.error('Error setting stereo mode:', err));
    });
}

// Speaker mode
function toggleSpeakers() {
    if (!isRadioOpen || !isPowered) return;

    isSpeakerMode = !isSpeakerMode;

    fetch(`https://${getResourceName()}/toggleSpeakers`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ speakers: isSpeakerMode })
    }).catch(err => console.error('Error toggling speakers:', err));

    updateLCD();
}

// Secondary frequency
function setSecondaryChannel() {
    if (!isRadioOpen || !isPowered) return;

    if (inputBuffer.length > 0) {
        const val = parseFloat(inputBuffer);

        if (!isNaN(val) && val >= 30.0 && val <= 999.9) {
            secondaryFreq = val;
            updateSecondaryFreqServer();
        }

        inputBuffer = "";
    } else {
        secondaryFreq = primaryFreq;
        updateSecondaryFreqServer();
    }

    updateLCD();
}

// Close button
const closeBtn = document.querySelector('.btn-close');
if (closeBtn) {
    closeBtn.addEventListener('click', () => {
        if (!isRadioOpen) return;
        closeRadioNUI();
    });
}

// Power button
const powerBtn = document.querySelector('.btn-power');
if (powerBtn) {
    powerBtn.addEventListener('click', () => {
        if (!isRadioOpen) return;

        fetch(`https://${getResourceName()}/togglePower`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({})
        })
            .then(res => res.json())
            .then(data => {
                if (data && typeof data.powered === 'boolean') {
                    isPowered = data.powered;
                } else {
                    isPowered = !isPowered;
                }

                if (!isPowered && noiseGainNode && audioCtx) {
                    noiseGainNode.gain.setTargetAtTime(0.0, audioCtx.currentTime, 0.05);
                }

                updateLCD();
            })
            .catch(err => {
                console.error('Error toggling power:', err);
            });
    });
}

// Volume controls
const volKnobBtn = document.querySelector('.btn-vol');
if (volKnobBtn) {
    volKnobBtn.addEventListener('click', () => {
        if (!isRadioOpen || !isPowered) return;

        currentVolIndex = Math.max(1, currentVolIndex - 1);
        updateVolServer();
    });

    volKnobBtn.addEventListener('contextmenu', (e) => {
        e.preventDefault();

        if (!isRadioOpen || !isPowered) return;

        currentVolIndex = Math.min(4, currentVolIndex + 1);
        updateVolServer();
    });
}

const volUpBtn = document.querySelector('.btn-vol-up');
if (volUpBtn) {
    volUpBtn.addEventListener('click', () => {
        if (!isRadioOpen || !isPowered) return;

        currentVolIndex = Math.min(4, currentVolIndex + 1);
        updateVolServer();
    });
}

const volDownBtn = document.querySelector('.btn-vol-down');
if (volDownBtn) {
    volDownBtn.addEventListener('click', () => {
        if (!isRadioOpen || !isPowered) return;

        currentVolIndex = Math.max(1, currentVolIndex - 1);
        updateVolServer();
    });
}

// Speaker & secondary buttons
const speakerBtn = document.querySelector('.btn-speaker');
if (speakerBtn) {
    speakerBtn.addEventListener('click', toggleSpeakers);
}

const altSetBtn = document.querySelector('.btn-alt-set');
if (altSetBtn) {
    altSetBtn.addEventListener('click', setSecondaryChannel);
}

// Channel preset knob
const chPreBtn = document.querySelector('.btn-ch-pre');
if (chPreBtn) {
    chPreBtn.addEventListener('click', () => {
        if (!isRadioOpen || !isPowered) return;

        activeChannel = activeChannel >= 8 ? 1 : activeChannel + 1;
        primaryFreq = presetChannels[activeChannel - 1] || 42.0;
        updatePrimaryFreqServer();
    });

    chPreBtn.addEventListener('contextmenu', (e) => {
        e.preventDefault();

        if (!isRadioOpen || !isPowered) return;

        activeChannel = activeChannel <= 1 ? 8 : activeChannel - 1;
        primaryFreq = presetChannels[activeChannel - 1] || 42.0;
        updatePrimaryFreqServer();
    });
}

// Server sync functions
function updatePrimaryFreqServer() {
    updateLCD();

    fetch(`https://${getResourceName()}/setPrimaryFrequency`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            frequency: primaryFreq,
            activeChannel: activeChannel
        })
    }).catch(err => console.error('Error updating primary freq:', err));
}

function updateSecondaryFreqServer() {
    updateLCD();

    fetch(`https://${getResourceName()}/setSecondaryFrequency`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            frequency: secondaryFreq
        })
    }).catch(err => console.error('Error updating secondary freq:', err));
}

function updateVolServer() {
    updateLCD();

    fetch(`https://${getResourceName()}/setVolume`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            volume: currentVolIndex
        })
    }).catch(err => console.error('Error updating volume:', err));
}

// Keyboard listener
window.addEventListener('keydown', (e) => {
    if (!isRadioOpen) return;

    if (e.key === "Escape") {
        closeRadioNUI();
    } else if (e.key >= '0' && e.key <= '9') {
        appendDigit(e.key);
    } else if (e.key === '.' || e.key === ',') {
        appendDigit('.');
    } else if (e.key === "Enter") {
        commitInputBuffer();
    } else if (e.key === "Backspace") {
        if (!isPowered || !isRadioOpen) return;

        if (inputBuffer.length > 0) {
            inputBuffer = inputBuffer.slice(0, -1);
            updateLCD();
        }
    }
});