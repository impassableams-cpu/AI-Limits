pub mod audio_engine;
pub mod image_engine;
pub mod memory_guard;
pub mod text_engine;
pub mod video_engine;

use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::ptr;
use std::sync::{Mutex, OnceLock};

use memory_guard::{MemoryGuard, Modality, A15_HARD_CAP_MB, A15_NOMINAL_RAM_MB};

static GLOBAL_GUARD: OnceLock<Mutex<MemoryGuard>> = OnceLock::new();

fn guard() -> &'static Mutex<MemoryGuard> {
    GLOBAL_GUARD.get_or_init(|| Mutex::new(MemoryGuard::new(A15_NOMINAL_RAM_MB)))
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct AiMemoryStats {
    pub total_device_mb: u64,
    pub hard_cap_mb: u64,
    pub reserved_mb: u64,
    pub available_mb: u64,
    pub active_modality_mask: u32,
    pub eviction_count: u32,
}

#[repr(C)]
pub struct AiByteBuffer {
    pub ptr: *mut u8,
    pub len: usize,
    pub width: u32,
    pub height: u32,
    pub frame_count: u32,
    pub sample_rate: u32,
}

impl AiByteBuffer {
    fn from_vec(mut v: Vec<u8>, width: u32, height: u32, frame_count: u32, sample_rate: u32) -> Self {
        v.shrink_to_fit();
        let len = v.len();
        let ptr = v.as_mut_ptr();
        std::mem::forget(v);
        Self {
            ptr,
            len,
            width,
            height,
            frame_count,
            sample_rate,
        }
    }

    fn empty() -> Self {
        Self {
            ptr: ptr::null_mut(),
            len: 0,
            width: 0,
            height: 0,
            frame_count: 0,
            sample_rate: 0,
        }
    }
}

fn cstr_to_string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr).to_string_lossy().into_owned() }
}

static VERSION_INFO: &[u8] = b"AI Limits v0.0.7 by Hotfix (A15 Bionic | 4096 MiB Cap)\0";

#[no_mangle]
pub extern "C" fn ai_limits_version_info() -> *const c_char {
    VERSION_INFO.as_ptr() as *const c_char
}

#[no_mangle]
pub extern "C" fn ai_limits_init(device_ram_mb: u64) -> bool {
    if let Ok(mut g) = guard().lock() {
        *g = MemoryGuard::new(device_ram_mb);
        return true;
    }
    false
}

#[no_mangle]
pub extern "C" fn ai_limits_reserve_modality(modality: u32, requested_mb: u64) -> bool {
    let Some(m) = Modality::from_u32(modality) else {
        return false;
    };
    let budget = if requested_mb == 0 {
        m.default_budget_mb()
    } else {
        requested_mb
    };
    if let Ok(mut g) = guard().lock() {
        g.reserve(m, budget)
    } else {
        false
    }
}

#[no_mangle]
pub extern "C" fn ai_limits_release_modality(modality: u32) {
    if let Some(m) = Modality::from_u32(modality) {
        if let Ok(mut g) = guard().lock() {
            g.release(m);
        }
    }
}

#[no_mangle]
pub extern "C" fn ai_limits_memory_stats() -> AiMemoryStats {
    if let Ok(g) = guard().lock() {
        let s = g.snapshot();
        AiMemoryStats {
            total_device_mb: s.total_device_mb,
            hard_cap_mb: s.hard_cap_mb,
            reserved_mb: s.reserved_mb,
            available_mb: s.available_mb,
            active_modality_mask: s.active_modality_mask,
            eviction_count: s.eviction_count,
        }
    } else {
        AiMemoryStats {
            total_device_mb: A15_NOMINAL_RAM_MB,
            hard_cap_mb: A15_HARD_CAP_MB,
            reserved_mb: 0,
            available_mb: A15_HARD_CAP_MB,
            active_modality_mask: 0,
            eviction_count: 0,
        }
    }
}

#[no_mangle]
pub extern "C" fn ai_limits_generate_text(
    prompt: *const c_char,
    max_tokens: u32,
    temperature: f32,
) -> *mut c_char {
    let p = cstr_to_string(prompt);
    let _ = ai_limits_reserve_modality(Modality::Text as u32, 0);
    let text = text_engine::generate_local_text(&p, max_tokens, temperature);
    match CString::new(text) {
        Ok(c) => c.into_raw(),
        Err(_) => ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn ai_limits_generate_image(
    prompt: *const c_char,
    width: u32,
    height: u32,
    steps: u32,
    seed: u64,
) -> AiByteBuffer {
    let p = cstr_to_string(prompt);
    let _ = ai_limits_reserve_modality(Modality::Image as u32, 0);
    let out = image_engine::generate_image(&p, width, height, steps, seed);
    if out.rgba.is_empty() {
        return AiByteBuffer::empty();
    }
    AiByteBuffer::from_vec(out.rgba, out.width, out.height, 1, 0)
}

#[no_mangle]
pub extern "C" fn ai_limits_generate_video(
    prompt: *const c_char,
    width: u32,
    height: u32,
    frame_count: u32,
    seed: u64,
) -> AiByteBuffer {
    let p = cstr_to_string(prompt);
    let _ = ai_limits_reserve_modality(Modality::Video as u32, 0);
    let out = video_engine::generate_video_frames(&p, width, height, frame_count, seed);
    if out.rgba_frames.is_empty() {
        return AiByteBuffer::empty();
    }
    AiByteBuffer::from_vec(out.rgba_frames, out.width, out.height, out.frame_count, 0)
}

#[no_mangle]
pub extern "C" fn ai_limits_generate_audio_wav(
    prompt: *const c_char,
    duration_seconds: u32,
    seed: u64,
) -> AiByteBuffer {
    let p = cstr_to_string(prompt);
    let _ = ai_limits_reserve_modality(Modality::Audio as u32, 0);
    let wav = audio_engine::generate_audio_wav(&p, duration_seconds, seed);
    if wav.is_empty() {
        return AiByteBuffer::empty();
    }
    AiByteBuffer::from_vec(wav, 0, 0, 1, audio_engine::SAMPLE_RATE)
}

#[no_mangle]
pub extern "C" fn ai_limits_free_string(s: *mut c_char) {
    if !s.is_null() {
        unsafe {
            let _ = CString::from_raw(s);
        }
    }
}

#[no_mangle]
pub extern "C" fn ai_limits_free_buffer(buf: AiByteBuffer) {
    if !buf.ptr.is_null() && buf.len > 0 {
        unsafe {
            let _ = Vec::from_raw_parts(buf.ptr, buf.len, buf.len);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn memory_guard_enforces_4gb_cap_and_evicts_lru() {
        let mut g = MemoryGuard::new(6_144);
        assert_eq!(g.snapshot().hard_cap_mb, 4_096);

        assert!(g.reserve(Modality::Text, 2_200));
        assert!(g.reserve(Modality::Image, 1_850));
        assert_eq!(g.used_mb(), 4_050);

        // Video needs 2,600 MiB -> must evict Text (2,200) and Image (1,850) to stay <= 4,096
        assert!(g.reserve(Modality::Video, 2_600));
        assert!(g.used_mb() <= 4_096);
        assert!(g.snapshot().eviction_count >= 2);

        // Cannot reserve more than 4 GB ceiling
        assert!(!g.reserve(Modality::Video, 4_500));
    }

    #[test]
    fn text_engine_produces_output() {
        let out = text_engine::generate_local_text("Tell me about A15 RAM limits", 512, 0.7);
        assert!(out.contains("4,096 MiB"));
        assert!(out.contains("A15 Bionic"));
    }

    #[test]
    fn image_engine_caps_dimensions() {
        let img = image_engine::generate_image("cyberpunk neon city", 2048, 2048, 12, 42);
        assert_eq!(img.width, 1024);
        assert_eq!(img.height, 1024);
        assert_eq!(img.rgba.len(), 1024 * 1024 * 4);
    }

    #[test]
    fn video_engine_caps_frames_and_dimensions() {
        let vid = video_engine::generate_video_frames("sunset loop", 800, 800, 60, 7);
        assert_eq!(vid.width, 512);
        assert_eq!(vid.height, 512);
        assert_eq!(vid.frame_count, 24);
        assert_eq!(vid.rgba_frames.len(), 512 * 512 * 4 * 24);
    }

    #[test]
    fn audio_engine_emits_valid_distinct_wavs() {
        let drums = audio_engine::generate_audio_wav("heavy trap drum beat", 2, 11);
        let rain = audio_engine::generate_audio_wav("calm ocean rain storm", 2, 11);
        assert_eq!(&drums[0..4], b"RIFF");
        assert_eq!(&drums[8..12], b"WAVE");
        assert_eq!(drums.len(), 44 + 2 * audio_engine::SAMPLE_RATE as usize * 2);
        assert_ne!(&drums[44..2048], &rain[44..2048]);
    }
}
