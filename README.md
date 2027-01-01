# AI Limits (`v0.13.5`)

**Target:** Apple A15 Bionic (6 GB unified RAM • **4,096 MiB hard cap**)  
**Stack:** Rust memory guard and inference profiles + Swift Core ML/SwiftUI + AVFoundation

## Local model setup

AI Limits does not generate procedural stand-ins. Image and video generation need no user-imported model: on first setup, the app offers Apple's precompiled, 6-bit Stable Diffusion 1.5 archive, checks its size, asks the user to review/accept model terms, and downloads it into `Documents/Models`. The weights are not bundled in the IPA; the Swift pipeline uses Core ML internally. Text and audio studios still require an optional compatible all-in-one `.mlmodelc`, `.mlpackage`, or `.mlmodel` imported through the **Optional Model** button. A Stable Diffusion folder placed in `Documents/Models` is restored automatically at launch.

An individual Core ML model must expose a required String prompt input. Stable Diffusion resource folders use Apple's pipeline/tokenizer adapter instead of the single-model String-input runner. Scalar inputs whose names identify token limits, temperature, steps, seed, width, height, frame count, duration, effort/quality, or frame rate are populated from the controls. Unsupported required inputs are reported rather than silently ignored. Speed profiles only affect inference when the model exposes corresponding effort inputs.

Supported output contracts:
- **Chat text:** a String output.
- **Image:** an image output or a rank-3/4 RGB(A)/grayscale multi-array with 128–1024 pixel sides.
- **Video:** a named `video`/`frame` rank-4 `[T,C,H,W]` / `[T,H,W,C]` or singleton-batch rank-5 RGB(A)/grayscale multi-array, with 2–24 frames.
- **Speech/audio:** a named `audio`/`wave`/`sample`/`pcm` rank-1 or singleton-channel rank-2 multi-array.

The runtime displays model inputs and outputs after loading. Models requiring unsupported tokenizer-specific tensor inputs, split pipelines, or output formats need a dedicated adapter and return an explicit unsupported-schema error. Apple's Stable Diffusion resource-folder pipeline is supported for image and multi-frame video generation. The Will Smith eating spaghetti prompt is prefilled in the Image and Video studios for manual model acceptance testing; output quality depends on the imported model.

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

Download [AI-Limits-0.13.5.ipa](https://raw.githubusercontent.com/impassableams-cpu/AI-Limits/main/releases/AI-Limits-0.13.5.ipa) and import it into **LiveContainer**. In the Image or Video studio, use **Set Up Image & Video** once to download the default model. Errors and app launches are saved in `Documents/Logs/AI-Limits.log`; use **Export Log** to share the file.
