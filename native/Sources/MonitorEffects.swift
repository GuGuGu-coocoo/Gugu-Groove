import Foundation

/// Owned by the serial capture consumer, separate from analysis and recording.
final class MonitorEffects {
    private let handle = gg_effects_create()
    private(set) var configurationJSON = "{\"bypass\":false,\"nodes\":[]}"
    deinit { gg_effects_destroy(handle) }

    func configure(_ message: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: message)
        guard let json = String(data: data, encoding: .utf8) else {
            throw LabError.message("Invalid effects configuration.")
        }
        var error = [CChar](repeating: 0, count: 256)
        let ok = json.withCString { gg_effects_configure_json(handle, $0, &error, error.count) }
        guard ok != 0 else { throw LabError.message(String(cString: error)) }
        configurationJSON = json
    }

    func prepare(rate: Double) throws {
        guard gg_effects_prepare(handle, rate) != 0 else {
            throw LabError.message("Unable to prepare monitor effects.")
        }
    }

    func process(_ input: UnsafePointer<Float>, into output: UnsafeMutablePointer<Float>, count: Int) {
        gg_effects_process(handle, input, output, count)
    }
}
