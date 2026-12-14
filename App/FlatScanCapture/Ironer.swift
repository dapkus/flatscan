// Runs the UVDoc model (Models/UVDoc_fp16.mlpackage, MIT, see LICENSE-UVDoc.txt
// beside it). It is given a small picture of a page and answers with a coarse
// grid saying where each part of a flat page is in that picture. FlattenKit
// makes the picture and reads the grid (Ironing.swift); this file only talks
// to Core ML, so it does not import FlattenKit.

import Foundation
import CoreML

enum IronerError: Error, LocalizedError {
    case noModel
    case badInput(String)
    case badOutput(String)

    var errorDescription: String? {
        switch self {
        case .noModel: return "the model is not in the app"
        case .badInput(let why): return why
        case .badOutput(let why): return why
        }
    }
}

enum Ironer {
    static let modelName = "UVDoc_fp16"
    static let inputName = "image"
    static let outputName = "grid"

    /// Loaded on first use and kept. Only ever touched on the flattener's queue.
    private static var loaded: MLModel?

    private static func model() throws -> MLModel {
        if let loaded { return loaded }
        let configuration = MLModelConfiguration()
        // All units: in 16-bit numbers the CPU alone is 2 pixels off, the rest are not.
        configuration.computeUnits = .all
        var url = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc")
        if url == nil, let package = Bundle.main.url(forResource: modelName, withExtension: "mlpackage") {
            // The package was copied in as it is: compile it here, once per launch.
            url = try MLModel.compileModel(at: package)
        }
        guard let url else { throw IronerError.noModel }
        let made = try MLModel(contentsOf: url, configuration: configuration)
        loaded = made
        return made
    }

    /// `floats` is the picture, colour planes one after another, in `inputShape`
    /// ([1, 3, rows, columns]). Answers the grid as [x plane, y plane], row by row,
    /// in `gridShape` ([2, rows, columns]), and the model's run time in seconds
    /// (loading the model is not counted).
    static func grid(for floats: [Float], inputShape: [Int], gridShape: [Int]) throws -> (grid: [Float], seconds: Double) {
        guard gridShape.count == 3, inputShape.reduce(1, *) == floats.count else {
            throw IronerError.badInput("the picture for the model has the wrong size")
        }
        let model = try model()

        // The model says which kind of number it wants; 32-bit as converted.
        let wanted = model.modelDescription.inputDescriptionsByName[inputName]?.multiArrayConstraint?.dataType ?? .float32
        let array = try MLMultiArray(shape: inputShape.map { NSNumber(value: $0) }, dataType: wanted)
        if wanted == .float32 {
            array.withUnsafeMutableBytes { raw, _ in
                floats.withUnsafeBytes { source in
                    raw.copyMemory(from: UnsafeRawBufferPointer(rebasing: source[0..<min(source.count, raw.count)]))
                }
            }
        } else {
            for i in 0..<floats.count { array[i] = NSNumber(value: floats[i]) }
        }
        let input = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: array)])

        let started = ProcessInfo.processInfo.systemUptime
        let output = try model.prediction(from: input)
        let seconds = ProcessInfo.processInfo.systemUptime - started

        guard let answer = output.featureValue(for: outputName)?.multiArrayValue else {
            throw IronerError.badOutput("the model gave no grid")
        }
        let shape = answer.shape.map { $0.intValue }
        guard shape.count >= 3, Array(shape.suffix(3)) == gridShape,
              shape.dropLast(3).allSatisfy({ $0 == 1 }) else {
            throw IronerError.badOutput("the model's grid has an unexpected shape \(shape)")
        }
        let lead = [NSNumber](repeating: 0, count: shape.count - 3)
        var grid = [Float](repeating: 0, count: gridShape.reduce(1, *))
        var k = 0
        for c in 0..<gridShape[0] {
            for j in 0..<gridShape[1] {
                for i in 0..<gridShape[2] {
                    let value = answer[lead + [NSNumber(value: c), NSNumber(value: j), NSNumber(value: i)]].floatValue
                    guard value.isFinite else { throw IronerError.badOutput("the model's grid has a number that is not finite") }
                    grid[k] = value
                    k += 1
                }
            }
        }
        return (grid, seconds)
    }
}
