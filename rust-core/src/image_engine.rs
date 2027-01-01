//! Sharp, high-detail local RGBA8 image synthesizer tuned for A15 Bionic.
//! Uses crisp procedural scenes, sharp geometric edges, layered fBM detail, and an
//! unsharp-mask pass so outputs are razor-sharp instead of blurry blobs.

use crate::text_engine::prompt_hash;

pub const MAX_IMAGE_DIM: u32 = 1024;
pub const MIN_IMAGE_DIM: u32 = 128;

#[derive(Debug, Clone)]
pub struct ImageOutput {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

#[derive(Clone, Copy)]
enum SceneKind {
    City,
    Mountains,
    Ocean,
    Forest,
    Space,
    Crystal,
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
fn smoothstep(edge0: f32, edge1: f32, x: f32) -> f32 {
    let t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

#[inline]
fn hash2i(x: i32, y: i32, seed: u64) -> f32 {
    let mut n = (x as i64).wrapping_mul(374_761_393)
        ^ (y as i64).wrapping_mul(668_265_263)
        ^ (seed as i64);
    n = (n ^ (n >> 13)).wrapping_mul(1_274_126_177);
    ((n ^ (n >> 16)) & 0xFFFF) as f32 / 65_535.0
}

#[inline]
fn value_noise(x: f32, y: f32, seed: u64) -> f32 {
    let ix = x.floor() as i32;
    let iy = y.floor() as i32;
    let fx = x - x.floor();
    let fy = y - y.floor();
    let ux = fx * fx * (3.0 - 2.0 * fx);
    let uy = fy * fy * (3.0 - 2.0 * fy);

    let a = hash2i(ix, iy, seed);
    let b = hash2i(ix + 1, iy, seed);
    let c = hash2i(ix, iy + 1, seed);
    let d = hash2i(ix + 1, iy + 1, seed);

    lerp(lerp(a, b, ux), lerp(c, d, ux), uy)
}

fn fbm(mut x: f32, mut y: f32, octaves: usize, seed: u64) -> f32 {
    let mut value = 0.0f32;
    let mut amp = 0.5f32;
    let mut norm = 0.0f32;
    for i in 0..octaves {
        value += amp * value_noise(x, y, seed.wrapping_add(i as u64 * 1013));
        norm += amp;
        x *= 2.07;
        y *= 2.07;
        amp *= 0.5;
    }
    if norm > 0.0 { value / norm } else { 0.0 }
}

fn pick_scene(lower: &str, seed: u64) -> SceneKind {
    if lower.contains("city") || lower.contains("cyber") || lower.contains("neon") || lower.contains("building") || lower.contains("street") {
        SceneKind::City
    } else if lower.contains("mountain") || lower.contains("sunset") || lower.contains("desert") || lower.contains("peak") || lower.contains("snow") {
        SceneKind::Mountains
    } else if lower.contains("ocean") || lower.contains("sea") || lower.contains("water") || lower.contains("wave") || lower.contains("beach") {
        SceneKind::Ocean
    } else if lower.contains("forest") || lower.contains("tree") || lower.contains("nature") || lower.contains("jungle") || lower.contains("green") {
        SceneKind::Forest
    } else if lower.contains("space") || lower.contains("star") || lower.contains("galaxy") || lower.contains("planet") || lower.contains("moon") || lower.contains("night") {
        SceneKind::Space
    } else if lower.contains("glass") || lower.contains("crystal") || lower.contains("diamond") || lower.contains("prism") || lower.contains("ice") {
        SceneKind::Crystal
    } else {
        match seed % 6 {
            0 => SceneKind::Crystal,
            1 => SceneKind::City,
            2 => SceneKind::Mountains,
            3 => SceneKind::Ocean,
            4 => SceneKind::Space,
            _ => SceneKind::Forest,
        }
    }
}

/// Renders a sharp RGB pixel (0..255) for a given scene, normalized coordinates (nx, ny).
fn shade_pixel(scene: SceneKind, nx: f32, ny: f32, octaves: usize, seed: u64) -> [f32; 3] {
    match scene {
        SceneKind::City => {
            // Crisp cyberpunk skyline with lit window grids and reflective wet street
            let horizon = 0.68;
            let mut r = lerp(12.0, 48.0, (ny / horizon).clamp(0.0, 1.0));
            let mut g = lerp(10.0, 22.0, (ny / horizon).clamp(0.0, 1.0));
            let mut b = lerp(34.0, 86.0, (ny / horizon).clamp(0.0, 1.0));

            // Sharp stars in upper sky
            let sx = (nx * 190.0) as i32;
            let sy = (ny * 190.0) as i32;
            if ny < 0.48 && hash2i(sx, sy, seed) > 0.992 {
                r = 245.0; g = 248.0; b = 255.0;
            }

            // Neon sun disc
            let dx = nx - (0.35 + ((seed % 30) as f32) * 0.01);
            let dy = ny - 0.34;
            let d = (dx * dx + dy * dy).sqrt();
            if d < 0.145 {
                let stripe = ((ny * 110.0).sin() > -0.15 || ny < 0.34) as u8 as f32;
                let t = (ny - 0.20) / 0.28;
                if stripe > 0.5 {
                    r = lerp(255.0, 255.0, t);
                    g = lerp(218.0, 72.0, t);
                    b = lerp(92.0, 152.0, t);
                }
            }

            // Foreground & midground razor-sharp buildings
            for layer in 0..2 {
                let cols = if layer == 0 { 16.0 } else { 10.0 };
                let bx = (nx * cols).floor() as i32;
                let lx = (nx * cols).fract();
                let b_h = 0.18 + hash2i(bx, layer * 77 + 3, seed) * if layer == 0 { 0.34 } else { 0.24 };
                let top = horizon - b_h;
                if ny >= top && ny <= horizon {
                    let shade = if layer == 0 { 0.55 } else { 0.24 };
                    r = 16.0 * shade + 8.0;
                    g = 18.0 * shade + 12.0;
                    b = 38.0 * shade + 24.0;
                    // Sharp roof rim light
                    if (ny - top) < 0.005 || lx < 0.03 {
                        let rim_c = if bx % 2 == 0 { [0.0, 238.0, 255.0] } else { [255.0, 68.0, 188.0] };
                        r = rim_c[0]; g = rim_c[1]; b = rim_c[2];
                    } else if lx > 0.12 && lx < 0.88 {
                        let wy = ((ny - top) * 58.0).fract();
                        let wx = ((lx - 0.12) * 5.2).fract();
                        let win_id_x = ((lx - 0.12) * 5.2).floor() as i32;
                        let win_id_y = ((ny - top) * 58.0).floor() as i32;
                        if wx > 0.20 && wx < 0.82 && wy > 0.22 && wy < 0.78 {
                            let lit = hash2i(bx * 13 + win_id_x, win_id_y + layer * 91, seed);
                            if lit > 0.62 {
                                if lit > 0.88 {
                                    r = 0.0; g = 235.0; b = 255.0;
                                } else if lit > 0.76 {
                                    r = 255.0; g = 88.0; b = 175.0;
                                } else {
                                    r = 255.0; g = 224.0; b = 148.0;
                                }
                            }
                        }
                    }
                }
            }

            // Sharp perspective neon grid on road below horizon
            if ny > horizon {
                let py = (ny - horizon) / (1.0 - horizon);
                let persp = 1.0 / (py + 0.08);
                let gx = ((nx - 0.5) * persp * 1.6).fract().abs();
                let gy = (persp * 0.9).fract();
                let line = gx < 0.045 || gx > 0.955 || gy < 0.07;
                r = 10.0 + py * 14.0;
                g = 8.0 + py * 10.0;
                b = 26.0 + py * 28.0;
                if line {
                    r = 255.0 * (1.0 - py * 0.35);
                    g = 56.0 + py * 165.0;
                    b = 230.0;
                }
            }
            [r, g, b]
        }
        SceneKind::Mountains => {
            // Crisp sunset sky + layered sharp ridged mountain peaks + sun reflection lake
            let horizon = 0.66;
            let mut r = lerp(34.0, 255.0, (ny / horizon).powf(0.85).clamp(0.0, 1.0));
            let mut g = lerp(24.0, 118.0, (ny / horizon).powf(0.95).clamp(0.0, 1.0));
            let mut b = lerp(78.0, 88.0, (ny / horizon).clamp(0.0, 1.0));

            let sun_x = 0.52 + ((seed % 20) as f32 - 10.0) * 0.015;
            let sd = ((nx - sun_x).powi(2) + (ny - 0.42).powi(2)).sqrt();
            if sd < 0.11 {
                r = 255.0; g = 242.0; b = 196.0;
            } else if sd < 0.22 {
                let glow = (1.0 - (sd - 0.11) / 0.11).powi(2) * 0.5;
                r = lerp(r, 255.0, glow);
                g = lerp(g, 200.0, glow);
                b = lerp(b, 120.0, glow);
            }

            // Sharp wispy clouds
            if ny < 0.50 {
                let cn = fbm(nx * 6.0, ny * 18.0, 3, seed);
                if cn > 0.58 {
                    let ct = ((cn - 0.58) / 0.25).clamp(0.0, 1.0) * 0.55;
                    r = lerp(r, 255.0, ct);
                    g = lerp(g, 198.0, ct);
                    b = lerp(b, 168.0, ct);
                }
            }

            // 3 sharp mountain ridges with snow highlight lines
            for layer in 0..3 {
                let lf = layer as f32;
                let base_y = 0.46 + lf * 0.095;
                let freq = 2.6 + lf * 1.9;
                let ridge = 1.0 - (fbm(nx * freq + lf * 3.1, lf * 2.7, octaves.max(3), seed + layer * 41) * 2.0 - 1.0).abs();
                let peak_y = base_y - ridge.powf(1.4) * (0.20 - lf * 0.035);
                if ny >= peak_y && ny <= horizon {
                    let slope = (fbm((nx + 0.008) * freq + lf * 3.1, lf * 2.7, 3, seed + layer * 41) - ridge).abs();
                    let tex = fbm(nx * 42.0, ny * 42.0, 3, seed + 99) * 24.0;
                    if ny - peak_y < 0.012 && layer == 0 {
                        r = 255.0; g = 236.0; b = 228.0;
                    } else {
                        let dark = 1.0 - lf * 0.26;
                        r = (92.0 - lf * 28.0 + tex * 0.6) * dark + slope * 140.0;
                        g = (52.0 - lf * 14.0 + tex * 0.4) * dark;
                        b = (94.0 - lf * 20.0 + tex * 0.7) * dark;
                    }
                }
            }

            // Crisp rippled water reflection
            if ny > horizon {
                let py = (ny - horizon) / (1.0 - horizon);
                let ripple = (ny * 220.0 + fbm(nx * 14.0, ny * 60.0, 2, seed) * 12.0).sin();
                let shimmer = ((nx - sun_x).abs() < 0.08 + py * 0.14 && ripple > 0.25) as u8 as f32;
                r = lerp(62.0, 18.0, py) + ripple.abs() * 20.0 + shimmer * 195.0;
                g = lerp(38.0, 22.0, py) + ripple.abs() * 14.0 + shimmer * 175.0;
                b = lerp(74.0, 52.0, py) + ripple.abs() * 22.0 + shimmer * 95.0;
            }
            [r, g, b]
        }
        SceneKind::Ocean => {
            let horizon = 0.44;
            if ny < horizon {
                let t = (ny / horizon).clamp(0.0, 1.0);
                let mut r = lerp(18.0, 118.0, t);
                let mut g = lerp(84.0, 212.0, t);
                let mut b = lerp(176.0, 248.0, t);
                let cloud = fbm(nx * 7.5, ny * 16.0, 4, seed);
                if cloud > 0.56 {
                    let c = ((cloud - 0.56) * 3.0).clamp(0.0, 1.0);
                    r = lerp(r, 250.0, c);
                    g = lerp(g, 252.0, c);
                    b = lerp(b, 255.0, c);
                }
                [r, g, b]
            } else {
                let py = (ny - horizon) / (1.0 - horizon);
                let wave_y = ny * (26.0 + py * 44.0) + (nx * 18.0).sin() * 1.4;
                let detail = fbm(nx * 24.0, py * 32.0, octaves.max(3), seed);
                let crest = (wave_y + detail * 3.0).sin() * 0.5 + 0.5;
                let foam = smoothstep(0.84, 0.96, crest);
                let r = lerp(12.0, 6.0, py) + crest * 42.0 + foam * 210.0;
                let g = lerp(96.0, 42.0, py) + crest * 88.0 + foam * 185.0;
                let b = lerp(168.0, 92.0, py) + crest * 92.0 + foam * 165.0;
                [r, g, b]
            }
        }
        SceneKind::Forest => {
            let mut r = lerp(18.0, 74.0, ny);
            let mut g = lerp(52.0, 148.0, ny);
            let mut b = lerp(42.0, 78.0, ny);

            // Crisp sunbeams cutting diagonally
            let beam = ((nx * 8.0 + ny * 3.0).sin() * 0.5 + 0.5).powf(5.0) * (1.0 - ny);
            r += beam * 120.0;
            g += beam * 145.0;
            b += beam * 85.0;

            // Layered sharp pine silhouettes
            for layer in 0..3 {
                let lf = layer as f32;
                let count = 7.0 + lf * 5.0;
                let tx = (nx * count + lf * 0.37).floor() as i32;
                let lx = (nx * count + lf * 0.37).fract() - 0.5;
                let tree_h = 0.40 + hash2i(tx, layer * 53, seed) * 0.32;
                let top = 0.92 - tree_h;
                if ny >= top {
                    let branch_phase = ((ny - top) * 28.0).fract();
                    let width = ((ny - top) / tree_h) * (0.28 + branch_phase * 0.22);
                    if lx.abs() < width {
                        let micro = fbm(nx * 55.0, ny * 55.0, 2, seed + (layer as u64) * 19);
                        let shade = 0.32 + lf * 0.24 + micro * 0.28;
                        r = 16.0 * shade;
                        g = (118.0 - lf * 24.0) * shade;
                        b = 58.0 * shade;
                    }
                }
            }
            [r, g, b]
        }
        SceneKind::Space => {
            // Deep black starfield + sharp ringed planet + crisp dust nebula
            let neb = fbm(nx * 4.5, ny * 4.5, octaves.max(3), seed);
            let dust = (fbm(nx * 14.0, ny * 14.0, 3, seed + 55) - 0.45).max(0.0);
            let mut r = 4.0 + neb.powf(2.4) * 145.0 + dust * 90.0;
            let mut g = 6.0 + neb.powf(3.0) * 68.0 + dust * 60.0;
            let mut b = 14.0 + neb.powf(1.8) * 195.0 + dust * 115.0;

            // Pin-sharp stars
            let s1 = hash2i((nx * 260.0) as i32, (ny * 260.0) as i32, seed);
            if s1 > 0.991 {
                let br = 180.0 + (s1 - 0.991) * 8_000.0;
                r = br; g = br * 0.98; b = br;
            }

            // Sharp planet with crisp terminator & tilted ring
            let px = nx - 0.52;
            let py = ny - 0.50;
            let dist = (px * px + py * py).sqrt();
            let rx = px * 0.92 + py * 0.38;
            let ry = (-px * 0.38 + py * 0.92) * 3.8;
            let ring_d = (rx * rx + ry * ry).sqrt();
            let ring_front = ry > 0.0;
            let in_ring = ring_d > 0.25 && ring_d < 0.41;

            if in_ring && !ring_front {
                let bands = ((ring_d * 180.0).sin() * 0.5 + 0.5) * 0.7 + 0.3;
                r = 215.0 * bands; g = 188.0 * bands; b = 152.0 * bands;
            }
            if dist < 0.19 {
                let z = (0.19 * 0.19 - dist * dist).sqrt();
                let light = ((-px * 0.65 - py * 0.45 + z * 0.60) / 0.19).max(0.04);
                let bands = fbm(px * 12.0, py * 38.0, 3, seed + 77);
                r = (110.0 + bands * 135.0) * light;
                g = (95.0 + bands * 98.0) * light;
                b = (155.0 + bands * 92.0) * light;
            } else if dist < 0.205 {
                let rim = 1.0 - (dist - 0.19) / 0.015;
                r = lerp(r, 110.0, rim * 0.7);
                g = lerp(g, 210.0, rim * 0.7);
                b = lerp(b, 255.0, rim * 0.9);
            }
            if in_ring && ring_front {
                let bands = ((ring_d * 180.0).sin() * 0.5 + 0.5) * 0.75 + 0.25;
                r = 235.0 * bands; g = 208.0 * bands; b = 166.0 * bands;
            }
            [r, g, b]
        }
        SceneKind::Crystal => {
            // Razor-sharp Voronoi faceted glass/crystal refraction
            let scale = 6.5;
            let gx = nx * scale;
            let gy = ny * scale;
            let ix = gx.floor() as i32;
            let iy = gy.floor() as i32;

            let mut best1 = 99.0f32;
            let mut best2 = 99.0f32;
            let mut cell_id = 0.0f32;

            for dy in -1..=1 {
                for dx in -1..=1 {
                    let cx = ix + dx;
                    let cy = iy + dy;
                    let fx = cx as f32 + hash2i(cx, cy, seed) * 0.85 + 0.075;
                    let fy = cy as f32 + hash2i(cx + 17, cy - 31, seed) * 0.85 + 0.075;
                    let d = ((gx - fx).powi(2) + (gy - fy).powi(2)).sqrt();
                    if d < best1 {
                        best2 = best1;
                        best1 = d;
                        cell_id = hash2i(cx * 7, cy * 13, seed);
                    } else if d < best2 {
                        best2 = d;
                    }
                }
            }

            let edge = 1.0 - smoothstep(0.0, 0.042, best2 - best1);
            let facet = 0.35 + cell_id * 0.65;
            let spec = (1.0 - smoothstep(0.0, 0.28, best1)).powf(2.2) * 0.45;
            let hue_t = (nx * 0.6 + ny * 0.4 + cell_id * 0.4).fract();

            let r = lerp(24.0, 210.0, hue_t) * facet + spec * 180.0 + edge * 245.0;
            let g = lerp(175.0, 118.0, hue_t) * facet + spec * 210.0 + edge * 250.0;
            let b = lerp(245.0, 255.0, hue_t) * facet + spec * 255.0 + edge * 255.0;
            [r, g, b]
        }
    }
}

/// Applies a crisp 3x3 unsharp-mask pass in-place to eliminate softness.
pub fn sharpen_rgba(rgba: &mut [u8], width: u32, height: u32, amount: f32) {
    if width < 3 || height < 3 || amount <= 0.0 {
        return;
    }
    let w = width as usize;
    let h = height as usize;
    let src = rgba.to_vec();

    for y in 1..(h - 1) {
        for x in 1..(w - 1) {
            let c_idx = (y * w + x) * 4;
            let u_idx = ((y - 1) * w + x) * 4;
            let d_idx = ((y + 1) * w + x) * 4;
            let l_idx = (y * w + (x - 1)) * 4;
            let r_idx = (y * w + (x + 1)) * 4;

            for ch in 0..3 {
                let c = src[c_idx + ch] as f32;
                let blur = (src[u_idx + ch] as f32
                    + src[d_idx + ch] as f32
                    + src[l_idx + ch] as f32
                    + src[r_idx + ch] as f32)
                    * 0.25;
                let sharp = c + (c - blur) * amount;
                rgba[c_idx + ch] = clamp_u8(sharp);
            }
        }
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
    let octaves = ((steps / 6).clamp(2, 5)) as usize;
    let base_seed = if seed == 0 {
        prompt_hash(prompt)
    } else {
        seed ^ prompt_hash(prompt)
    };
    let scene = pick_scene(&prompt.to_lowercase(), base_seed);

    let mut rgba = vec![0u8; (w * h * 4) as usize];
    for y in 0..h {
        let ny = y as f32 / (h - 1) as f32;
        for x in 0..w {
            let nx = x as f32 / (w - 1) as f32;
            let rgb = shade_pixel(scene, nx, ny, octaves, base_seed);
            let idx = ((y * w + x) * 4) as usize;
            rgba[idx] = clamp_u8(rgb[0]);
            rgba[idx + 1] = clamp_u8(rgb[1]);
            rgba[idx + 2] = clamp_u8(rgb[2]);
            rgba[idx + 3] = 255;
        }
    }

    // Crisp unsharp mask scaled subtly by steps
    sharpen_rgba(&mut rgba, w, h, 0.55);

    ImageOutput {
        rgba,
        width: w,
        height: h,
    }
}
