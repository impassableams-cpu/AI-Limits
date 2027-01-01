use ai_limits_core::{
    generation_profile::GenerationProfile,
    memory_guard::{MemoryGuard, Modality, A15_NOMINAL_RAM_MB},
};

fn main() {
    println!("AI Limits v0.12.5");
    println!("Target: Apple A15 Bionic (6 GB unified RAM | 4,096 MiB hard cap)");

    let profile = GenerationProfile::HIGH;
    let mut guard = MemoryGuard::new(A15_NOMINAL_RAM_MB);
    let reserved = guard.reserve(Modality::Text, Modality::Text.default_budget_mb());
    println!(
        "Local Core ML profiles: Low, Medium, High, Ultra | High = {} tokens, {} steps",
        profile.max_tokens, profile.steps
    );
    println!(
        "Model memory reservation: {} | {} / {} MiB",
        if reserved { "ready" } else { "rejected" },
        guard.used_mb(),
        guard.snapshot().hard_cap_mb
    );
}
