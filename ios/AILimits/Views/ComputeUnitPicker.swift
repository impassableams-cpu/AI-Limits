import CoreML
import SwiftUI

enum ComputeChoice: String, CaseIterable, Identifiable {
    case auto, cpu, gpu, npu

    var id: Self { self }

    var title: String {
        switch self {
        case .auto: "Auto"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .npu: "NPU"
        }
    }

    var label: String {
        switch self {
        case .auto: "CPU + GPU + NE"
        case .cpu: "CPU only"
        case .gpu: "CPU + GPU"
        case .npu: "CPU + Neural Engine"
        }
    }

    var units: MLComputeUnits {
        switch self {
        case .auto: .all
        case .cpu: .cpuOnly
        case .gpu: .cpuAndGPU
        case .npu: .cpuAndNeuralEngine
        }
    }
}

struct ComputeUnitPicker: View {
    @EnvironmentObject private var engine: A15EngineStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Processor")
                .font(.caption.weight(.semibold))
            Picker("Processor", selection: Binding(
                get: { engine.computeChoice },
                set: { engine.setComputeChoice($0) }
            )) {
                ForEach(ComputeChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .disabled(engine.isGenerating)
            Text(engine.computeChoice.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
