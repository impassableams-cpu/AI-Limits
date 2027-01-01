import SwiftUI

/// Applies Apple's native Liquid Glass material on iOS 26+ SDK,
/// with a graceful translucent material fallback on iOS 17–18.
struct LiquidGlassCardModifier<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color? = nil
    var interactive: Bool = false

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: shape
                )
            } else {
                content.glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: shape
                )
            }
        } else {
            content
                .background {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(0.16))
                            }
                        }
                        .overlay {
                            shape.stroke(Color.white.opacity(0.24), lineWidth: 0.8)
                        }
                }
        }
    }
}

extension View {
    func liquidGlass<S: Shape>(
        in shape: S = RoundedRectangle(cornerRadius: 24, style: .continuous),
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(LiquidGlassCardModifier(shape: shape, tint: tint, interactive: interactive))
    }
}

/// Shared ambient mesh-like background so Liquid Glass refraction shines clearly.
struct LiquidBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.06, blue: 0.14),
                    Color(red: 0.08, green: 0.05, blue: 0.19),
                    Color(red: 0.02, green: 0.10, blue: 0.16),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.cyan.opacity(0.22))
                .frame(width: 280, height: 280)
                .blur(radius: 90)
                .offset(x: -110, y: -220)
            Circle()
                .fill(Color.purple.opacity(0.25))
                .frame(width: 320, height: 320)
                .blur(radius: 100)
                .offset(x: 120, y: 80)
            Circle()
                .fill(Color.blue.opacity(0.20))
                .frame(width: 260, height: 260)
                .blur(radius: 85)
                .offset(x: -90, y: 310)
        }
        .ignoresSafeArea()
    }
}

/// Compact A15 Bionic 4 GB RAM Guard pill shown in headers and the floating tab bar accessory.
struct MemoryGuardPill: View {
    @EnvironmentObject private var engine: A15EngineStore

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(engine.reservedMB > 3_500 ? Color.orange : Color.green)
                .frame(width: 7, height: 7)
            Text("A15 • \(engine.reservedMB)/\(engine.hardCapMB) MB")
                .font(.caption.weight(.semibold).monospacedDigit())
            Spacer(minLength: 4)
            Text("v0.13.5")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

struct InferenceProfilePicker: View {
    @EnvironmentObject private var engine: A15EngineStore
    private let profiles = ["Low", "Medium", "High", "Ultra"]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Speed / Quality")
                .font(.caption.weight(.semibold))
            Picker("Speed / Quality", selection: Binding(
                get: { engine.selectedProfileIndex },
                set: { engine.setGenerationProfile($0) }
            )) {
                ForEach(profiles.indices, id: \.self) { index in
                    Text(profiles[index]).tag(index)
                }
            }
            .pickerStyle(.segmented)
            Text("Low is fastest • Ultra is highest effort / slowest")
                .font(.caption2)
                .foregroundStyle(.secondary)
            ComputeUnitPicker()
        }
    }
}

struct EngineStatusLine: View {
    @EnvironmentObject private var engine: A15EngineStore

    var body: some View {
        Text(engine.lastStatus)
            .font(.caption2)
            .foregroundStyle(
                engine.lastStatus.localizedCaseInsensitiveContains("failed")
                    || engine.lastStatus.localizedCaseInsensitiveContains("unsupported")
                    ? Color.red
                    : Color.white.opacity(0.65)
            )
            .lineLimit(2)
    }
}

func generationDurationText(_ seconds: Double) -> String {
    seconds >= 60
        ? String(format: "%.1f min", seconds / 60)
        : String(format: "%.1f s", seconds)
}

extension View {
    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
