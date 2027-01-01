pub mod generation_profile;
pub mod memory_guard;
use std::os::raw::c_char;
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
#[derive(Debug, Clone, Copy)]
pub struct AiGenerationProfile {
    pub max_tokens: u32,
    pub steps: u32,
    pub audio_seconds: u32,
    pub temperature: f32,
    pub effort: u32,
}

static VERSION_INFO: &[u8] = b"AI Limits v0.13.5 (A15 Bionic | 4096 MiB Cap)\0";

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
pub extern "C" fn ai_limits_generation_profile(profile: u32) -> AiGenerationProfile {
    generation_profile::GenerationProfile::from_u32(profile).into()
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
    fn inference_profiles_increase_effort_monotonically() {
        let low = generation_profile::GenerationProfile::from_u32(0);
        let medium = generation_profile::GenerationProfile::from_u32(1);
        let high = generation_profile::GenerationProfile::from_u32(2);
        let ultra = generation_profile::GenerationProfile::from_u32(3);

        assert!(low.effort < medium.effort);
        assert!(medium.effort < high.effort);
        assert!(high.effort < ultra.effort);
        assert!(low.steps < medium.steps);
        assert!(medium.steps < high.steps);
        assert!(high.steps < ultra.steps);
    }

    #[test]
    fn unknown_profile_uses_medium_effort() {
        assert_eq!(
            generation_profile::GenerationProfile::from_u32(u32::MAX),
            generation_profile::GenerationProfile::MEDIUM
        );
    }
}
