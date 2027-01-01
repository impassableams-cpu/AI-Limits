use crate::AiGenerationProfile;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GenerationProfile {
    pub max_tokens: u32,
    pub steps: u32,
    pub audio_seconds: u32,
    pub effort: u32,
}

impl GenerationProfile {
    pub const LOW: Self = Self {
        max_tokens: 128,
        steps: 8,
        audio_seconds: 2,
        effort: 1,
    };
    pub const MEDIUM: Self = Self {
        max_tokens: 256,
        steps: 16,
        audio_seconds: 4,
        effort: 2,
    };
    pub const HIGH: Self = Self {
        max_tokens: 512,
        steps: 24,
        audio_seconds: 6,
        effort: 3,
    };
    pub const ULTRA: Self = Self {
        max_tokens: 1024,
        steps: 32,
        audio_seconds: 8,
        effort: 4,
    };

    pub fn from_u32(value: u32) -> Self {
        match value {
            0 => Self::LOW,
            2 => Self::HIGH,
            3 => Self::ULTRA,
            _ => Self::MEDIUM,
        }
    }
}

impl From<GenerationProfile> for AiGenerationProfile {
    fn from(profile: GenerationProfile) -> Self {
        Self {
            max_tokens: profile.max_tokens,
            steps: profile.steps,
            audio_seconds: profile.audio_seconds,
            temperature: 0.7,
            effort: profile.effort,
        }
    }
}
