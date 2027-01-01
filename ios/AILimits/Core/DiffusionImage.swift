import CoreML
import StableDiffusion
import UIKit

enum DiffusionImage {
    static func generate(prompt: String, folder: URL, units: MLComputeUnits) throws -> UIImage {
        let modelConfig = MLModelConfiguration()
        modelConfig.computeUnits = units

        let pipeline = try StableDiffusionPipeline(
            resourcesAt: folder,
            controlNet: [],
            configuration: modelConfig,
            disableSafety: false,
            reduceMemory: true
        )
        try pipeline.loadResources()
        defer { pipeline.unloadResources() }

        var config = StableDiffusionPipeline.Configuration(prompt: prompt)
        config.stepCount = 20
        config.seed = UInt32.random(in: 0...UInt32.max)
        config.schedulerType = .dpmSolverMultistepScheduler

        let images = try pipeline.generateImages(configuration: config) { _ in true }
        guard let image = images.compactMap({ $0 }).first else {
            throw LocalInferenceError.invalidOutput("No image was produced.")
        }
        return UIImage(cgImage: image)
    }
}
