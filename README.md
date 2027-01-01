# AI Limits (`v0.0.1`)

**Developer:** Hotfix  
**Target:** Apple A15 Bionic (6 GB unified RAM • **4,096 MiB hard cap**)  
**Stack:** Rust (`aarch64-apple-ios`, `target-cpu=apple-a15`) + SwiftUI (iOS 26 **Liquid Glass**) + Core ML + AVFoundation

## Features
- **Liquid Glass Floating Bottom Bar**: Native iOS 26 `TabView` with **Text**, **Image**, **Video**, and **Audio** tabs, scroll-to-minimize behavior (`.tabBarMinimizeBehavior(.onScrollDown)`), and a live **A15 RAM Guard** bottom accessory (`.tabViewBottomAccessory`). Graceful translucent glass fallback on iOS 18.
- **Rust Core Engine (`rust-core/`)**:
  - Strict **4,096 MiB** RAM ceiling with automatic **LRU eviction** (`memory_guard.rs`).
  - Zero-dependency fast local engines for Text, Image (≤512×512 RGBA), Video (≤384×384, ≤24 frames), and Audio (24 kHz PCM16 WAV).
  - Clean C FFI header (`rust-core/include/ai_limits_core.h`) linked statically into Swift.
- **Core ML Ready**: Import `.mlmodelc` / `.mlpackage` models offline via Files app with A15 compute unit selection (`.all`, `.cpuAndGPU`, `.cpuAndNeuralEngine`) and `allowLowPrecisionAccumulationOnGPU = true`.
- **LiveContainer Ready IPA**: Unsigned `AI-Limits-0.0.1.ipa` built automatically on GitHub Actions `macos-26` (Xcode 26 / iOS 26 SDK) and published to **GitHub Releases**.

## Run Rust Core Locally
```bash
cd rust-core
cargo test
cargo run --release
```

## Install on iPhone (LiveContainer)
Download `AI-Limits-0.0.1.ipa` from the **v0.0.1** GitHub Release and import it into **LiveContainer**.
