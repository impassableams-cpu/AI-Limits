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
        guard (1...24).contains(imageCount) else {
            throw LocalInferenceError.invalidOutput("Stable Diffusion supports 1–24 images per generation.")
        }
        let modelConfig = MLModelConfiguration()
        modelConfig.computeUnits = .cpuAndNeuralEngine

        let pipeline = try StableDiffusionPipeline(
            resourcesAt: folder,
            controlNet: [],
            configuration: modelConfig,
            reduceMemory: true
        )

        var generatedImages: [CGImage] = []
        generatedImages.reserveCapacity(imageCount)
        for _ in 0..<imageCount {
            try pipeline.loadResources()
            var config = StableDiffusionPipeline.Configuration(prompt: prompt)
            config.imageCount = 1
            config.stepCount = stepCount
            config.seed = UInt32.random(in: 0...UInt32.max)
            config.schedulerType = .dpmSolverMultistepScheduler

            let images: [CGImage?]
            do {
                images = try pipeline.generateImages(configuration: config) { _ in true }
            } catch {
                pipeline.unloadResources()
                throw error
            }
            pipeline.unloadResources()

            guard let image = images.compactMap({ $0 }).first else {
                throw LocalInferenceError.invalidOutput("Stable Diffusion did not produce every requested image.")
            }
            generatedImages.append(image)
        }
        return generatedImages
    }
}
