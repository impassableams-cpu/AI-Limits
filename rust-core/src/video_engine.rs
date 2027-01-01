//! Sharp multi-frame RGBA8 video synthesizer tuned for A15 Bionic (4 GB RAM cap).
//! Renders crisp animated geometry, parallax horizons, starfields, and sharp waves
//! with per-frame unsharp-mask sharpening up to 512x512 / 24 frames (~24 MB packed).

use crate::image_engine::sharpen_rgba;
use crate::text_engine::prompt_hash;

pub const MAX_VIDEO_DIM: u32 = 512;
pub const MIN_VIDEO_DIM: u32 = 128;
pub const MAX_VIDEO_FRAMES: u32 = 24;

#[derive(Debug, Clone)]
pub struct VideoOutput {
    pub rgba_frames: Vec<u8>,
    pub width: u32,
    pub height: u32,
    pub frame_count: u32,
}

#[inline]
fn clamp_u8(v: f32) -> u8 {
    v.clamp(0.0, 255.0) as u8
}

#[inline]
fn lerp(a: f32, b: f32, t: f32) -> f32 {
    a + (b - a) * t.clamp(0.0, 1.0)
}

#[inline]
fn hash2i(x: i32, y: i32, seed: u64) -> f32 {
    let mut n = (x as i64).wrapping_mul(374_761_393)
        ^ (y as i64).wrapping_mul(668_265_263)
        ^ (seed as i64);
    n = (n ^ (n >> 13)).wrapping_mul(1_274_126_177);
    ((n ^ (n >> 16)) & 0xFFFF) as f32 / 65_535.0
}

pub fn generate_video_frames(
    prompt: &str,
    width: u32,
    height: u32,
    frame_count: u32,
    seed: u64,
) -> VideoOutput {
    let w = width.clamp(MIN_VIDEO_DIM, MAX_VIDEO_DIM);
    let h = height.clamp(MIN_VIDEO_DIM, MAX_VIDEO_DIM);
    let frames = frame_count.clamp(4, MAX_VIDEO_FRAMES);
    let base_seed = if seed == 0 {
        prompt_hash(prompt)
    } else {
        seed ^ prompt_hash(prompt)
    };

    let lower = prompt.to_lowercase();
    let mode = if lower.contains("ocean") || lower.contains("wave") || lower.contains("water") {
        1
    } else if lower.contains("space") || lower.contains("star") || lower.contains("warp") {
        2
    } else {
        0 // Sharp synthwave / sunset horizon flyover
    };

    let frame_stride = (w * h * 4) as usize;
    let mut out = vec![0u8; frame_stride * frames as usize];

    for f in 0..frames {
        let phase = f as f32 / frames as f32;
        let angle = phase * std::f32::consts::TAU;
        let offset = f as usize * frame_stride;

        for y in 0..h {
            let ny = y as f32 / (h - 1) as f32;
            for x in 0..w {
                let nx = x as f32 / (w - 1) as f32;
                let (r, g, b) = match mode {
                    1 => {
                        // Crisp sunlit ocean flyover with sharp moving wave crests
                        let horizon = 0.42;
                        if ny < horizon {
                            let t = ny / horizon;
                            (lerp(16.0, 128.0, t), lerp(82.0, 218.0, t), lerp(180.0, 252.0, t))
                        } else {
                            let py = (ny - horizon) / (1.0 - horizon);
                            let wy = (py * 38.0 - phase * 12.0 + (nx * 14.0 + angle).sin() * 0.6).fract();
                            let crest = if wy > 0.86 { 1.0 } else { 0.0 };
                            let mid = ((wy * std::f32::consts::PI).sin()).powf(1.5);
                            (
                                lerp(8.0, 14.0, py) + mid * 28.0 + crest * 225.0,
                                lerp(108.0, 52.0, py) + mid * 68.0 + crest * 205.0,
                                lerp(182.0, 102.0, py) + mid * 72.0 + crest * 195.0,
                            )
                        }
                    }
                    2 => {
                        // Crisp warp-speed starfield
                        let cx = nx - 0.5;
                        let cy = ny - 0.5;
                        let dist = (cx * cx + cy * cy).sqrt().max(0.01);
                        let theta = cy.atan2(cx);
                        let spoke = ((theta * 36.0).floor()) as i32;
                        let speed = 0.4 + hash2i(spoke, 19, base_seed) * 1.4;
                        let radial = (dist * 4.5 - phase * speed * 4.0).fract();
                        let streak = if radial > 0.88 && (theta * 36.0).fract() > 0.35 && (theta * 36.0).fract() < 0.65 {
                            1.0
                        } else {
                            0.0
                        };
                        let core = (1.0 - (dist * 4.0).clamp(0.0, 1.0)).powf(2.0);
                        (
                            6.0 + streak * 215.0 + core * 95.0,
                            10.0 + streak * 238.0 + core * 145.0,
                            24.0 + streak * 255.0 + core * 245.0,
                        )
                    }
                    _ => {
                        // Razor-sharp synthwave sun, mountain ridge & scrolling neon grid
                        let horizon = 0.56;
                        if ny < horizon {
                            let t = (ny / horizon).clamp(0.0, 1.0);
                            let mut r = lerp(24.0, 232.0, t.powf(1.2));
                            let mut g = lerp(12.0, 68.0, t);
                            let mut b = lerp(68.0, 148.0, t);

                            let sd = ((nx - 0.5).powi(2) + (ny - 0.34).powi(2)).sqrt();
                            if sd < 0.17 {
                                let band = ((ny - 0.17) * 68.0 + phase * 4.0).sin();
                                if ny < 0.34 || band > -0.1 {
                                    let st = ((ny - 0.17) / 0.34).clamp(0.0, 1.0);
                                    r = 255.0;
                                    g = lerp(228.0, 74.0, st);
                                    b = lerp(96.0, 152.0, st);
                                }
                            }

                            // Scrolling sharp mountain ridge
                            let mx = nx * 8.0 + phase * 2.0;
                            let ridge = 0.54 - ((mx.sin().abs() * 0.08) + ((mx * 2.3).cos().abs() * 0.05));
                            if ny >= ridge {
                                r = 18.0; g = 10.0; b = 36.0;
                                if (ny - ridge) < 0.008 {
                                    r = 0.0; g = 242.0; b = 255.0;
                                }
                            }
                            (r, g, b)
                        } else {
                            let py = (ny - horizon) / (1.0 - horizon);
                            let persp = 1.0 / (py + 0.09);
                            let gx = ((nx - 0.5) * persp * 1.45).fract().abs();
                            let gy = (persp * 0.85 + phase * 2.0).fract();
                            let line = gx < 0.055 || gx > 0.945 || gy < 0.08;
                            if line {
                                (lerp(255.0, 40.0, py), lerp(82.0, 238.0, py), 255.0)
                            } else {
                                (10.0 + py * 12.0, 8.0 + py * 10.0, 28.0 + py * 24.0)
                            }
                        }
                    }
                };

                let idx = offset + ((y * w + x) * 4) as usize;
                out[idx] = clamp_u8(r);
                out[idx + 1] = clamp_u8(g);
                out[idx + 2] = clamp_u8(b);
                out[idx + 3] = 255;
            }
        }

        // Crisp unsharp-mask pass per frame
        sharpen_rgba(&mut out[offset..offset + frame_stride], w, h, 0.45);
    }

    VideoOutput {
        rgba_frames: out,
        width: w,
        height: h,
        frame_count: frames,
    }
}
