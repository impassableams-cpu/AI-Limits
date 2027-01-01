//! Fast local 16-bit mono PCM WAV audio synthesizer in pure Rust.
//! Produces real playable audio with prompt-driven harmonic progression and smooth envelopes.

use crate::text_engine::prompt_hash;

pub const SAMPLE_RATE: u32 = 24_000;
pub const MAX_DURATION_SECS: u32 = 10;

pub fn generate_audio_wav(prompt: &str, duration_seconds: u32, seed: u64) -> Vec<u8> {
    let secs = duration_seconds.clamp(1, MAX_DURATION_SECS);
    let total_samples = (secs * SAMPLE_RATE) as usize;
    let base_seed = if seed == 0 {
        prompt_hash(prompt)
    } else {
        seed ^ prompt_hash(prompt)
    };

    let lower = prompt.to_lowercase();
    let root_hz: f32 = if lower.contains("bass") || lower.contains("deep") || lower.contains("dark") {
        110.0
    } else if lower.contains("bright") || lower.contains("glass") || lower.contains("chime") {
        329.63
    } else if lower.contains("calm") || lower.contains("ambient") || lower.contains("rain") {
        220.0
    } else {
        let notes = [196.0, 220.0, 261.63, 293.66, 329.63];
        notes[(base_seed as usize) % notes.len()]
    };

    // Pentatonic chord ratios for pleasant harmonic shimmer
    let chord = [1.0f32, 1.25, 1.5, 2.0];
    let mut pcm = Vec::with_capacity(total_samples);

    for i in 0..total_samples {
        let t = i as f32 / SAMPLE_RATE as f32;
        let norm = i as f32 / total_samples as f32;

        // Smooth fade-in and fade-out envelope to avoid clicks
        let attack = (t / 0.18).min(1.0);
        let release = ((secs as f32 - t) / 0.35).min(1.0).max(0.0);
        let env = attack * release;

        let lfo = 0.72 + 0.28 * (t * 1.45 * std::f32::consts::TAU).sin();
        let mut sample = 0.0f32;
        for (idx, ratio) in chord.iter().enumerate() {
            let detune = 1.0 + (idx as f32 - 1.5) * 0.003;
            let phase = t * root_hz * ratio * detune * std::f32::consts::TAU;
            let weight = 0.32 / (idx as f32 + 1.0);
            sample += (phase + (norm * 2.0).sin() * 0.3).sin() * weight;
        }

        let val = (sample * lfo * env * 0.85 * i16::MAX as f32).clamp(i16::MIN as f32, i16::MAX as f32);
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
    buf.extend_from_slice(&16u32.to_le_bytes()); // PCM chunk size
    buf.extend_from_slice(&1u16.to_le_bytes());  // PCM format
    buf.extend_from_slice(&1u16.to_le_bytes());  // Mono
    buf.extend_from_slice(&sample_rate.to_le_bytes());
    buf.extend_from_slice(&byte_rate.to_le_bytes());
    buf.extend_from_slice(&2u16.to_le_bytes());  // Block align
    buf.extend_from_slice(&16u16.to_le_bytes()); // Bits per sample
    buf.extend_from_slice(b"data");
    buf.extend_from_slice(&data_len.to_le_bytes());

    for &s in samples {
        buf.extend_from_slice(&s.to_le_bytes());
    }
    buf
}
