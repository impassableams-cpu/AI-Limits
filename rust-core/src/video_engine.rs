//! Fast local multi-frame RGBA8 video synthesizer tuned for A15 Bionic (4 GB RAM cap).
//! Caps resolution at 384x384 and frame count at 24 frames so the packed buffer stays tiny
//! and encodes smoothly into MP4 via AVAssetWriter on iOS.

use crate::text_engine::prompt_hash;

pub const MAX_VIDEO_DIM: u32 = 384;
pub const MIN_VIDEO_DIM: u32 = 64;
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
    let (accent_r, accent_g, accent_b) = if lower.contains("fire") || lower.contains("sunset") {
        (255.0, 120.0, 68.0)
    } else if lower.contains("forest") || lower.contains("green") {
        (82.0, 230.0, 160.0)
    } else {
        let shift = ((base_seed & 0xFF) as f32) / 255.0;
        (86.0 + 120.0 * shift, 185.0 - 40.0 * shift, 255.0)
    };

    let frame_stride = (w * h * 4) as usize;
    let mut out = vec![0u8; frame_stride * frames as usize];

    for f in 0..frames {
        let t = (f as f32 / frames as f32) * std::f32::consts::TAU;
        let offset = f as usize * frame_stride;

        let cx1 = 0.5 + 0.28 * t.cos();
        let cy1 = 0.5 + 0.24 * (t * 1.0).sin();
        let cx2 = 0.5 + 0.26 * (t + 2.1).cos();
        let cy2 = 0.5 + 0.26 * (t * 2.0 + 0.7).sin();

        for y in 0..h {
            let ny = y as f32 / h as f32;
            for x in 0..w {
                let nx = x as f32 / w as f32;

                let d1 = (nx - cx1) * (nx - cx1) + (ny - cy1) * (ny - cy1);
                let d2 = (nx - cx2) * (nx - cx2) + (ny - cy2) * (ny - cy2);

                let orb1 = (-d1 / 0.085).exp();
                let orb2 = (-d2 / 0.11).exp();
                let ripple = ((nx * 8.0 - t).sin() * (ny * 8.0 + t).cos()) * 0.5 + 0.5;

                let r = 16.0 + accent_r * orb1 + 175.0 * orb2 * 0.65 + ripple * 28.0;
                let g = 22.0 + accent_g * orb1 + 92.0 * orb2 * 0.75 + ripple * 34.0;
                let b = 48.0 + accent_b * orb1 + 245.0 * orb2 * 0.70 + ripple * 56.0;

                let idx = offset + ((y * w + x) * 4) as usize;
                out[idx] = clamp_u8(r);
                out[idx + 1] = clamp_u8(g);
                out[idx + 2] = clamp_u8(b);
                out[idx + 3] = 255;
            }
        }
    }

    VideoOutput {
        rgba_frames: out,
        width: w,
        height: h,
        frame_count: frames,
    }
}
