use ai_limits_core::{
    audio_engine, image_engine,
    memory_guard::{MemoryGuard, Modality, A15_NOMINAL_RAM_MB},
    text_engine, video_engine,
};

fn main() {
    println!("AI Limits v0.0.1 by Hotfix");
    println!("Target: Apple A15 Bionic (6 GB unified RAM | 4,096 MiB hard cap)");
    println!("-------------------------------------------------------------");

    let mut guard = MemoryGuard::new(A15_NOMINAL_RAM_MB);

    // 1. Text
    guard.reserve(Modality::Text, Modality::Text.default_budget_mb());
    let text = text_engine::generate_local_text("Explain A15 Core ML limits", 512, 0.7);
    println!("[Text]  {} bytes | RAM {}/{} MiB", text.len(), guard.used_mb(), guard.snapshot().hard_cap_mb);

    // 2. Image
    guard.reserve(Modality::Image, Modality::Image.default_budget_mb());
    let img = image_engine::generate_image("liquid glass ocean", 256, 256, 10, 42);
    println!("[Image] {}x{} RGBA ({} bytes) | RAM {}/{} MiB", img.width, img.height, img.rgba.len(), guard.used_mb(), guard.snapshot().hard_cap_mb);

    // 3. Video (triggers LRU eviction to stay <= 4,096 MiB)
    guard.reserve(Modality::Video, Modality::Video.default_budget_mb());
    let vid = video_engine::generate_video_frames("sunset ripple", 192, 192, 8, 7);
    println!("[Video] {}x{}x{} frames ({} bytes) | RAM {}/{} MiB (evictions: {})", vid.width, vid.height, vid.frame_count, vid.rgba_frames.len(), guard.used_mb(), guard.snapshot().hard_cap_mb, guard.snapshot().eviction_count);

    // 4. Audio
    guard.reserve(Modality::Audio, Modality::Audio.default_budget_mb());
    let wav = audio_engine::generate_audio_wav("ambient glass chime", 2, 99);
    println!("[Audio] {} bytes WAV (24 kHz PCM16) | RAM {}/{} MiB", wav.len(), guard.used_mb(), guard.snapshot().hard_cap_mb);

    println!("-------------------------------------------------------------");
    println!("Local verification complete.");
}
