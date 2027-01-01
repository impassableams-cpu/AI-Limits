//! Fast local RGBA8 image synthesizer tuned for A15 Bionic (capped at 512x512).
//! Generates smooth layered diffusion-inspired visual art directly in Rust so the Image tab
//! works instantaneously offline without requiring a 2 GB model download on first launch.

use crate::text_engine::prompt_hash;

pub const MAX_IMAGE_DIM: u32 = 512;
pub const MIN_IMAGE_DIM: u32 = 64;

#[derive(Debug, Clone)]
pub struct ImageOutput {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

#[inline]
fn xorshift64(state: &mut u64) -> u64 {
    let mut x = *state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *state = x;
    x
}

#[inline]
fn clamp_u8(v: f32) -> u8 {
    (v.clamp(0.0, 255.0)) as u8
}

#[inline]
fn hash_palette(seed: u64, prompt_lower: &str) -> ([f32; 3], [f32; 3], [f32; 3]) {
    if prompt_lower.contains("sunset") || prompt_lower.contains("fire") || prompt_lower.contains("warm") {
        ([255.0, 108.0, 62.0], [166.0, 46.0, 118.0], [28.0, 18.0, 56.0])
    } else if prompt_lower.contains("ocean") || prompt_lower.contains("water") || prompt_lower.contains("glass") {
        ([74.0, 214.0, 255.0], [32.0, 102.0, 224.0], [10.0, 20.0, 58.0])
    } else if prompt_lower.contains("forest") || prompt_lower.contains("nature") || prompt_lower.contains("green") {
        ([110.0, 232.0, 154.0], [24.0, 134.0, 112.0], [12.0, 32.0, 38.0])
    } else {
        // Liquid Glass iridescent default palette
        let shift = ((seed & 0xFF) as f32) / 255.0;
        (
            [80.0 + 130.0 * shift, 175.0 - 40.0 * shift, 255.0],
            [185.0 - 65.0 * shift, 92.0 + 70.0 * shift, 248.0],
            [16.0, 22.0 + 18.0 * shift, 52.0],
        )
    }
}

pub fn generate_image(
    prompt: &str,
    width: u32,
    height: u32,
    steps: u32,
    seed: u64,
) -> ImageOutput {
    let w = width.clamp(MIN_IMAGE_DIM, MAX_IMAGE_DIM);
    let h = height.clamp(MIN_IMAGE_DIM, MAX_IMAGE_DIM);
    let s = steps.clamp(1, 30) as f32;
    let base_seed = if seed == 0 {
        prompt_hash(prompt)
    } else {
        seed ^ prompt_hash(prompt)
    };

    let lower = prompt.to_lowercase();
    let (c1, c2, bg) = hash_palette(base_seed, &lower);

    let mut rng = base_seed.max(1);
    let mut orbs = [(0.0f32, 0.0f32, 0.0f32, 0.0f32); 5];
    for orb in &mut orbs {
        let fx = (xorshift64(&mut rng) % 1000) as f32 / 1000.0;
        let fy = (xorshift64(&mut rng) % 1000) as f32 / 1000.0;
        let radius = 0.22 + ((xorshift64(&mut rng) % 1000) as f32 / 1000.0) * 0.28;
        let phase = ((xorshift64(&mut rng) % 1000) as f32 / 1000.0) * std::f32::consts::TAU;
        *orb = (fx, fy, radius, phase);
    }

    let sharpness = 0.6 + (s / 30.0) * 0.9;
    let freq = 2.5 + (s / 10.0);
    let mut rgba = vec![0u8; (w * h * 4) as usize];

    for y in 0..h {
        let ny = y as f32 / h as f32;
        for x in 0..w {
            let nx = x as f32 / w as f32;

            let wave = ((nx * freq + ny * 1.9).sin() * 0.5 + 0.5)
                * ((ny * (freq * 0.8) - nx * 1.4).cos() * 0.5 + 0.5);

            let mut glow1 = 0.0f32;
            let mut glow2 = 0.0f32;
            for (i, &(ox, oy, rad, phase)) in orbs.iter().enumerate() {
                let dx = nx - ox;
                let dy = ny - oy;
                let d2 = dx * dx + dy * dy;
                let energy = (-d2 / (rad * rad)).exp() * (0.85 + 0.15 * (phase + wave * 3.0).sin());
                if i % 2 == 0 {
                    glow1 += energy;
                } else {
                    glow2 += energy;
                }
            }

            let t1 = (glow1 * sharpness * 0.72 + wave * 0.25).clamp(0.0, 1.0);
            let t2 = (glow2 * sharpness * 0.68).clamp(0.0, 1.0);

            // Subtle specular glass highlight band
            let diag = (nx * 0.85 + ny * 0.55 - 0.62).abs();
            let sheen = (1.0 - (diag * 9.0).clamp(0.0, 1.0)).powf(2.4) * 0.32;

            let r = bg[0] * (1.0 - t1) + c1[0] * t1 + c2[0] * t2 * 0.65 + 255.0 * sheen;
            let g = bg[1] * (1.0 - t1) + c1[1] * t1 + c2[1] * t2 * 0.65 + 255.0 * sheen;
            let b = bg[2] * (1.0 - t1) + c1[2] * t1 + c2[2] * t2 * 0.75 + 255.0 * sheen;

            let idx = ((y * w + x) * 4) as usize;
            rgba[idx] = clamp_u8(r);
            rgba[idx + 1] = clamp_u8(g);
            rgba[idx + 2] = clamp_u8(b);
            rgba[idx + 3] = 255;
        }
    }

    ImageOutput {
        rgba,
        width: w,
        height: h,
    }
}
