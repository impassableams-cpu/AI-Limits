#ifndef AI_LIMITS_CORE_H
#define AI_LIMITS_CORE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Modality identifiers matching the iOS Liquid Glass bottom bar.
typedef enum {
    AI_MODALITY_TEXT  = 0,
    AI_MODALITY_IMAGE = 1,
    AI_MODALITY_VIDEO = 2,
    AI_MODALITY_AUDIO = 3,
} AiModality;

/// Snapshot of the A15 Bionic 4 GB RAM guard state.
typedef struct {
    uint64_t total_device_mb;
    uint64_t hard_cap_mb;
    uint64_t reserved_mb;
    uint64_t available_mb;
    uint32_t active_modality_mask;
    uint32_t eviction_count;
} AiMemoryStats;

/// Byte buffer returned from Rust. Always free with ai_limits_free_buffer().
typedef struct {
    uint8_t* ptr;
    size_t len;
    uint32_t width;
    uint32_t height;
    uint32_t frame_count;
    uint32_t sample_rate;
} AiByteBuffer;

/// Returns static metadata string: "AI Limits v0.0.1 by Hotfix (A15 Bionic | 4GB Cap)".
const char* ai_limits_version_info(void);

/// Initializes the global A15 Bionic memory guard with a strict 4096 MiB ceiling.
bool ai_limits_init(uint64_t device_ram_mb);

/// Attempts to reserve memory (in MiB) for a modality, auto-evicting inactive ones if needed.
bool ai_limits_reserve_modality(AiModality modality, uint64_t requested_mb);

/// Releases memory reserved for a modality.
void ai_limits_release_modality(AiModality modality);

/// Returns the current memory guard snapshot.
AiMemoryStats ai_limits_memory_stats(void);

/// Generates a local text response on-device (returns UTF-8 C string; free with ai_limits_free_string()).
char* ai_limits_generate_text(const char* prompt, uint32_t max_tokens, float temperature);

/// Generates an RGBA8 image buffer capped to max 512x512 for A15 4 GB RAM safety.
AiByteBuffer ai_limits_generate_image(const char* prompt, uint32_t width, uint32_t height, uint32_t steps, uint64_t seed);

/// Generates a packed sequence of RGBA8 video frames capped to 384x384 and 24 frames.
AiByteBuffer ai_limits_generate_video(const char* prompt, uint32_t width, uint32_t height, uint32_t frame_count, uint64_t seed);

/// Generates a playable 16-bit mono PCM WAV audio file from the prompt.
AiByteBuffer ai_limits_generate_audio_wav(const char* prompt, uint32_t duration_seconds, uint64_t seed);

/// Frees a C string allocated by ai_limits_core.
void ai_limits_free_string(char* s);

/// Frees a byte buffer allocated by ai_limits_core.
void ai_limits_free_buffer(AiByteBuffer buf);

#ifdef __cplusplus
}
#endif

#endif /* AI_LIMITS_CORE_H */
