import CoreGraphics
import CoreML
import StableDiffusion
import UIKit

enum DiffusionImage {
    static func generate(
        prompt: String,
        folder: URL,
        imageCount: Int = 1,
        stepCount: Int = 20
    ) throws -> [CGImage] {
        let modelConfig = MLModelConfiguration()
        modelConfig.computeUnits = .cpuAndNeuralEngine

        let pipeline = try StableDiffusionPipeline(
            resourcesAt: folder,
            controlNet: [],
            configuration: modelConfig,
            reduceMemory: true
        )
        try pipeline.loadResources()
        defer { pipeline.unloadResources() }

        var config = StableDiffusionPipeline.Configuration(prompt: prompt)
        config.imageCount = imageCount
        config.stepCount = stepCount
        config.seed = UInt32.random(in: 0...UInt32.max)
        config.schedulerType = .dpmSolverMultistepScheduler

        let images = try pipeline.generateImages(configuration: config) { _ in true }
        let generatedImages = images.compactMap { $0 }
        guard generatedImages.count == imageCount else {
            throw LocalInferenceError.invalidOutput(
                "Stable Diffusion produced \(generatedImages.count) of \(imageCount) requested images."
            )
        }
        return generatedImages
    }
}
