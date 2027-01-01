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

typedef struct {
    uint32_t max_tokens;
    uint32_t steps;
    uint32_t audio_seconds;
    float temperature;
    uint32_t effort;
} AiGenerationProfile;

/// Returns static metadata string: "AI Limits v0.12.1 (A15 Bionic | 4096 MiB Cap)".
const char* ai_limits_version_info(void);

/// Initializes the global A15 Bionic memory guard with a strict 4096 MiB ceiling.
bool ai_limits_init(uint64_t device_ram_mb);

/// Attempts to reserve memory (in MiB) for a modality, auto-evicting inactive ones if needed.
bool ai_limits_reserve_modality(AiModality modality, uint64_t requested_mb);

/// Releases memory reserved for a modality.
void ai_limits_release_modality(AiModality modality);

/// Returns the current memory guard snapshot.
AiMemoryStats ai_limits_memory_stats(void);

/// Returns Low/Medium/High/Ultra settings for a profile index (0 through 3).
AiGenerationProfile ai_limits_generation_profile(uint32_t profile);

#ifdef __cplusplus
}
#endif

#endif /* AI_LIMITS_CORE_H */
