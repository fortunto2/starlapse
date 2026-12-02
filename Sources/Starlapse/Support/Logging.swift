import os

extension Logger {
    /// The app's log, one category per subsystem of the pipeline. Filter in Console with
    /// `subsystem:co.superduperai.starlapse`.
    static func starlapse(_ category: String) -> Logger {
        Logger(subsystem: "co.superduperai.starlapse", category: category)
    }
}
