//! Distinct prompt-driven 24 kHz 16-bit mono PCM WAV audio synthesizer in pure Rust.
//! Supports genuinely different modes: drums/beats, rain/ocean noise, piano/lofi melody,
//! bass/808 wobble, retro/sci-fi synth, plucked guitar/harp, and prompt-seeded scales.

use crate::text_engine::prompt_hash;

pub const SAMPLE_RATE: u32 = 24_000;
pub const MAX_DURATION_SECS: u32 = 10;

#[inline]
fn xorshift64(state: &mut u64) -> f32 {
    let mut x = *state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *state = x;
    ((x & 0xFFFF) as f32 / 32_767.5) - 1.0
}

#[derive(Clone, Copy)]
enum AudioStyle {
    DrumsBeat,
    RainOcean,
    BassWobble,
    PianoMelody,
    RetroSynth,
    PluckString,
}

fn pick_style(lower: &str, seed: u64) -> AudioStyle {
    if lower.contains("drum") || lower.contains("beat") || lower.contains("kick") || lower.contains("trap") || lower.contains("hip hop") || lower.contains("techno") || lower.contains("edm") {
        AudioStyle::DrumsBeat
    } else if lower.contains("rain") || lower.contains("storm") || lower.contains("wind") || lower.contains("ocean") || lower.contains("wave") || lower.contains("noise") {
        AudioStyle::RainOcean
    } else if lower.contains("bass") || lower.contains("808") || lower.contains("dubstep") || lower.contains("heavy") || lower.contains("dark") || lower.contains("deep") {
        AudioStyle::BassWobble
    } else if lower.contains("piano") || lower.contains("keys") || lower.contains("lofi") || lower.contains("lo-fi") || lower.contains("chill") || lower.contains("melody") {
        AudioStyle::PianoMelody
    } else if lower.contains("sci-fi") || lower.contains("scifi") || lower.contains("laser") || lower.contains("retro") || lower.contains("8bit") || lower.contains("game") || lower.contains("synth") {
        AudioStyle::RetroSynth
    } else if lower.contains("guitar") || lower.contains("harp") || lower.contains("pluck") || lower.contains("acoustic") || lower.contains("string") {
        AudioStyle::PluckString
    } else {
        match seed % 6 {
            0 => AudioStyle::PianoMelody,
            1 => AudioStyle::DrumsBeat,
            2 => AudioStyle::RetroSynth,
            3 => AudioStyle::PluckString,
            4 => AudioStyle::BassWobble,
            _ => AudioStyle::RainOcean,
        }
    }
}

pub fn generate_audio_wav(prompt: &str, duration_seconds: u32, seed: u64) -> Vec<u8> {
    let secs = duration_seconds.clamp(1, MAX_DURATION_SECS);
    let total_samples = (secs * SAMPLE_RATE) as usize;
    let base_seed = if seed == 0 {
        prompt_hash(prompt)
    } else {
        seed ^ prompt_hash(prompt)
    };

    let style = pick_style(&prompt.to_lowercase(), base_seed);
    let mut rng = base_seed.max(1);
    let tau = std::f32::consts::TAU;

    // Distinct tempo & scale per prompt
    let bpm: f32 = 84.0 + ((base_seed % 64) as f32);
    let beat_len = 60.0 / bpm;
    let step_len = beat_len * 0.5; // eighth note
    let roots = [130.81f32, 146.83, 164.81, 196.0, 220.0, 246.94, 261.63];
    let root = roots[(base_seed as usize) % roots.len()];

    let scales: [&[f32]; 4] = [
        &[1.0, 1.122, 1.260, 1.498, 1.682, 2.0],   // Major pentatonic
        &[1.0, 1.189, 1.335, 1.498, 1.782, 2.0],   // Minor pentatonic
        &[1.0, 1.059, 1.335, 1.498, 1.587, 2.0],   // Phrygian dark
        &[1.0, 1.122, 1.189, 1.498, 1.682, 1.782], // Dorian
    ];
    let scale = scales[((base_seed >> 4) as usize) % scales.len()];

    // Prompt-seeded 8-step melody pattern
    let mut melody = [0usize; 8];
    for slot in &mut melody {
        *slot = ((rng >> 3) as usize) % scale.len();
        let _ = xorshift64(&mut rng);
    }

    let mut pcm = Vec::with_capacity(total_samples);
    let mut lp_state = 0.0f32;
    let mut hp_prev = 0.0f32;

    for i in 0..total_samples {
        let t = i as f32 / SAMPLE_RATE as f32;
        let attack_env = (t / 0.03).min(1.0);
        let release_env = ((secs as f32 - t) / 0.22).clamp(0.0, 1.0);

        let raw = match style {
            AudioStyle::DrumsBeat => {
                let beat_t = t % beat_len;
                let beat_idx = (t / beat_len) as usize;
                let step_t = t % step_len;
                let step_idx = (t / step_len) as usize;

                // Kick drum (pitch drop sine)
                let kick_env = (-beat_t * 11.0).exp();
                let kick_freq = 48.0 + 145.0 * (-beat_t * 28.0).exp();
                let kick = if beat_idx % 2 == 0 || beat_idx % 4 == 3 {
                    (tau * kick_freq * beat_t).sin() * kick_env * 0.95
                } else {
                    0.0
                };

                // Crisp snare on off-beats
                let noise = xorshift64(&mut rng);
                let snare = if beat_idx % 2 == 1 {
                    let s_env = (-beat_t * 18.0).exp();
                    (noise * 0.65 + (tau * 185.0 * beat_t).sin() * 0.35) * s_env * 0.72
                } else {
                    0.0
                };

                // Crisp hi-hat on every eighth step
                let hat_env = (-step_t * 52.0).exp();
                let hp = noise - hp_prev;
                hp_prev = noise;
                let hat = hp * hat_env * if step_idx % 2 == 1 { 0.34 } else { 0.16 };

                // Driving bassline
                let bass_freq = (root * 0.5) * scale[melody[step_idx % 8] % 3];
                let bass_env = (-step_t * 6.0).exp();
                let bass = ((tau * bass_freq * t).sin() + 0.35 * (tau * bass_freq * 2.0 * t).sin()) * bass_env * 0.42;

                (kick + snare + hat + bass).tanh() * 0.92
            }
            AudioStyle::RainOcean => {
                // Layered filtered noise + rolling surf/thunder swell
                let n = xorshift64(&mut rng);
                let swell = 0.42 + 0.58 * ((t * (0.35 + (base_seed % 5) as f32 * 0.12) * tau).sin() * 0.5 + 0.5);
                let cutoff = 0.04 + swell * 0.18;
                lp_state += cutoff * (n - lp_state);
                let drizzle = (n - lp_state) * 0.22;
                let thunder = (tau * (42.0 + (base_seed % 18) as f32) * t).sin() * swell.powi(3) * 0.28;
                (lp_state * (0.85 + swell * 0.75) + drizzle + thunder).clamp(-1.0, 1.0)
            }
            AudioStyle::BassWobble => {
                let wobble_rate = 1.5 + ((base_seed % 6) as f32) * 0.75;
                let lfo = (t * wobble_rate * tau).sin() * 0.5 + 0.5;
                let step_idx = (t / (beat_len * 2.0)) as usize;
                let freq = (root * 0.35) * scale[melody[step_idx % 8] % 3];
                // Sawtooth harmonic stack
                let p = (t * freq).fract();
                let saw = p * 2.0 - 1.0;
                let cutoff = 0.04 + lfo * 0.48;
                lp_state += cutoff * (saw - lp_state);
                let sub = (tau * freq * t).sin() * 0.65;
                ((lp_state * 1.15 + sub) * 1.4).tanh() * 0.9
            }
            AudioStyle::PianoMelody => {
                let step_idx = (t / step_len) as usize;
                let step_t = t % step_len;
                let note = root * scale[melody[step_idx % 8]];
                let env = (-step_t * 5.2).exp();
                let body = (tau * note * step_t).sin() * 0.65
                    + (tau * note * 2.0 * step_t).sin() * 0.22 * (-step_t * 9.0).exp()
                    + (tau * note * 3.0 * step_t).sin() * 0.10 * (-step_t * 14.0).exp();

                // Warm pad chord underneath
                let chord_env = 0.32;
                let pad = ((tau * root * 0.5 * t).sin()
                    + (tau * root * 0.5 * scale[2] * t).sin()
                    + (tau * root * 0.5 * scale[3] * t).sin())
                    * chord_env * 0.28;

                (body * env * 0.78 + pad).tanh()
            }
            AudioStyle::RetroSynth => {
                let fast_step = step_len * 0.5;
                let idx = (t / fast_step) as usize;
                let st = t % fast_step;
                let freq = root * scale[melody[idx % 8]] * if idx % 4 == 3 { 2.0 } else { 1.0 };
                let glide = 1.0 + 0.08 * (-st * 22.0).exp();
                let p = (t * freq * glide).fract();
                let sq = if p < 0.35 { 0.85 } else { -0.85 };
                let env = (-st * 8.5).exp();
                let tri_bass = ((t * root * 0.5).fract() * 2.0 - 1.0).abs() * 2.0 - 1.0;
                (sq * env * 0.58 + tri_bass * 0.32).tanh()
            }
            AudioStyle::PluckString => {
                let idx = (t / step_len) as usize;
                let st = t % step_len;
                let freq = root * scale[melody[idx % 8]];
                let env = (-st * 6.8).exp();
                let mut s = 0.0f32;
                for h in 1..=6 {
                    let hf = h as f32;
                    s += (tau * freq * hf * st).sin() * ((-st * hf * 3.2).exp() / hf);
                }
                (s * env * 0.85).tanh()
            }
        };

        let val = (raw * attack_env * release_env * 0.90 * i16::MAX as f32)
            .clamp(i16::MIN as f32, i16::MAX as f32);
        pcm.push(val as i16);
    }

    encode_wav_pcm16(&pcm, SAMPLE_RATE)
}

fn encode_wav_pcm16(samples: &[i16], sample_rate: u32) -> Vec<u8> {
    let data_len = (samples.len() * 2) as u32;
    let riff_len = 36 + data_len;
    let byte_rate = sample_rate * 2;

    let mut buf = Vec::with_capacity(44 + data_len as usize);
    buf.extend_from_slice(b"RIFF");
    buf.extend_from_slice(&riff_len.to_le_bytes());
    buf.extend_from_slice(b"WAVE");
    buf.extend_from_slice(b"fmt ");
    buf.extend_from_slice(&16u32.to_le_bytes());
    buf.extend_from_slice(&1u16.to_le_bytes());
    buf.extend_from_slice(&1u16.to_le_bytes());
    buf.extend_from_slice(&sample_rate.to_le_bytes());
    buf.extend_from_slice(&byte_rate.to_le_bytes());
    buf.extend_from_slice(&2u16.to_le_bytes());
    buf.extend_from_slice(&16u16.to_le_bytes());
    buf.extend_from_slice(b"data");
    buf.extend_from_slice(&data_len.to_le_bytes());

    for &s in samples {
        buf.extend_from_slice(&s.to_le_bytes());
    }
    buf
}
