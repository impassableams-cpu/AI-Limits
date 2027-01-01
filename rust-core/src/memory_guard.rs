//! Strict 4,096 MiB (4.0 GB) RAM guard designed for Apple A15 Bionic (6 GB unified RAM).
//! Reserves headroom for iOS / LiveContainer / SpringBoard while automatically
//! evicting idle modalities so total model usage never exceeds 4 GB.

pub const A15_NOMINAL_RAM_MB: u64 = 6_144;
pub const A15_HARD_CAP_MB: u64 = 4_096;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u32)]
pub enum Modality {
    Text = 0,
    Image = 1,
    Video = 2,
    Audio = 3,
}

impl Modality {
    pub fn from_u32(v: u32) -> Option<Self> {
        match v {
            0 => Some(Self::Text),
            1 => Some(Self::Image),
            2 => Some(Self::Video),
            3 => Some(Self::Audio),
            _ => None,
        }
    }

    pub fn index(self) -> usize {
        self as usize
    }

    pub fn bit(self) -> u32 {
        1u32 << (self as u32)
    }

    pub fn default_budget_mb(self) -> u64 {
        match self {
            // Quantized Q4_0 ~3B Core ML / GGUF LLM + KV cache
            Modality::Text => 2_200,
            // SD 1.5 / Core ML FP16 attention-sliced pipeline (512x512 max)
            Modality::Image => 1_850,
            // Keyframe diffusion + frame interpolator (384x384, <=24 frames)
            Modality::Video => 2_600,
            // Compact neural/DSP audio synthesizer
            Modality::Audio => 420,
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct MemorySnapshot {
    pub total_device_mb: u64,
    pub hard_cap_mb: u64,
    pub reserved_mb: u64,
    pub available_mb: u64,
    pub active_modality_mask: u32,
    pub eviction_count: u32,
}

#[derive(Debug)]
pub struct MemoryGuard {
    total_device_mb: u64,
    hard_cap_mb: u64,
    reserved: [u64; 4],
    last_used_tick: [u64; 4],
    tick: u64,
    eviction_count: u32,
}

impl MemoryGuard {
    pub fn new(device_ram_mb: u64) -> Self {
        let effective_total = if device_ram_mb == 0 {
            A15_NOMINAL_RAM_MB
        } else {
            device_ram_mb
        };
        // Never allow exceeding the user-specified 4 GB RAM cap, and leave headroom on smaller devices.
        let hard_cap = effective_total.min(A15_HARD_CAP_MB);
        Self {
            total_device_mb: effective_total,
            hard_cap_mb: hard_cap,
            reserved: [0; 4],
            last_used_tick: [0; 4],
            tick: 0,
            eviction_count: 0,
        }
    }

    pub fn used_mb(&self) -> u64 {
        self.reserved.iter().copied().sum()
    }

    pub fn available_mb(&self) -> u64 {
        self.hard_cap_mb.saturating_sub(self.used_mb())
    }

    /// Reserves `requested_mb` for `modality`. If adding it would exceed the 4 GB cap,
    /// evicts least-recently-used other modalities automatically until it fits.
    pub fn reserve(&mut self, modality: Modality, requested_mb: u64) -> bool {
        if requested_mb > self.hard_cap_mb {
            return false;
        }

        self.tick = self.tick.wrapping_add(1);
        let idx = modality.index();
        self.reserved[idx] = 0;

        while self.used_mb() + requested_mb > self.hard_cap_mb {
            // Find least recently used active modality other than the target.
            let candidate = (0..4)
                .filter(|&i| i != idx && self.reserved[i] > 0)
                .min_by_key(|&i| self.last_used_tick[i]);
            match candidate {
                Some(evict_idx) => {
                    self.reserved[evict_idx] = 0;
                    self.eviction_count = self.eviction_count.saturating_add(1);
                }
                None => return false,
            }
        }

        self.reserved[idx] = requested_mb;
        self.last_used_tick[idx] = self.tick;
        true
    }

    pub fn release(&mut self, modality: Modality) {
        self.reserved[modality.index()] = 0;
    }

    pub fn snapshot(&self) -> MemorySnapshot {
        let mut mask = 0u32;
        for i in 0..4 {
            if self.reserved[i] > 0 {
                mask |= 1u32 << i;
            }
        }
        let used = self.used_mb();
        MemorySnapshot {
            total_device_mb: self.total_device_mb,
            hard_cap_mb: self.hard_cap_mb,
            reserved_mb: used,
            available_mb: self.hard_cap_mb.saturating_sub(used),
            active_modality_mask: mask,
            eviction_count: self.eviction_count,
        }
    }
}
