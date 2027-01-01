# AI Limits (`v0.13`)

**Target:** Apple A15 Bionic (6 GB unified RAM • **4,096 MiB hard cap**)  
**Stack:** Rust memory guard and inference profiles + Swift Core ML/SwiftUI + AVFoundation

## Local model setup

AI Limits does not bundle model weights or generate procedural stand-ins. Import one compatible `.mlmodelc`, `.mlpackage`, or `.mlmodel` through the **Models** screen. Image generation also accepts a converted Stable Diffusion resource folder containing `TextEncoder.mlmodelc`, `VAEDecoder.mlmodelc`, `vocab.json`, and `merges.txt`. Inference runs on-device using the selected Core ML compute units; there are no cloud calls.

The model must expose a required String prompt input. Scalar inputs whose names identify token limits, temperature, steps, seed, width, height, frame count, duration, effort/quality, or frame rate are populated from the controls. Unsupported required inputs are reported rather than silently ignored. Speed profiles only affect inference when the model exposes corresponding effort inputs.

Supported output contracts:
- **Chat text:** a String output.
- **Image:** an image output or a rank-3/4 RGB(A)/grayscale multi-array with 128–1024 pixel sides.
- **Video:** a named `video`/`frame` rank-4 `[T,C,H,W]` / `[T,H,W,C]` or singleton-batch rank-5 RGB(A)/grayscale multi-array, with 2–24 frames.
- **Speech/audio:** a named `audio`/`wave`/`sample`/`pcm` rank-1 or singleton-channel rank-2 multi-array.

The runtime displays model inputs and outputs after loading. Models requiring tokenizer-specific tensor inputs, split pipelines, or output formats outside these contracts need a dedicated adapter and will return an explicit unsupported-schema error. The Will Smith eating spaghetti prompt is prefilled in the Image and Video studios for manual model acceptance testing; output quality depends on the imported model.

## Speed / quality and diagnostics

Choose **Low**, **Medium**, **High**, or **Ultra**. These profiles increase the model effort parameters when the imported model exposes matching scalar inputs; the app reports measured generation duration in seconds or minutes and does not promise fixed completion times. Select **Auto**, **CPU**, **GPU**, or **NPU** to choose Core ML compute units. The opt-in game-style diagnostics HUD is controlled under **Models → Developer Options** and shows elapsed time, memory, thermal state, selected profile, active model, and task. iOS does not expose a reliable public live GPU or Neural Engine utilization counter.

## Run Rust core locally

```bash
cd rust-core
cargo test
cargo run --release
```

The iOS build uses Rust for the memory guard and inference profile configuration, with Swift calling Core ML because it is the native iOS inference API.

## Install on iPhone (LiveContainer)

Download `AI-Limits-0.13.ipa` from the **v0.13** GitHub Release and import it into **LiveContainer**. Tap **+ Insert CoreML** in any studio to choose a model. Errors and app launches are saved in `Documents/Logs/AI-Limits.log`; use **Export Log** to share the file.
