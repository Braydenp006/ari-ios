import Foundation
import ios_system
import Python

/// python3 and pip. There's one Python for the whole app, so one tab at a time has it. What it runs is App/ShellHelp/ari_shell.py.
enum Snake {
    private static let turn = NSLock()
    private static let state = NSLock()
    nonisolated(unsafe) private static var running = false

    static var isRunning: Bool { state.withLock { running } }

    /// Packages from pip. In Library, so they aren't between your own files.
    static let packages = URL.libraryDirectory.appending(path: "python-packages").path

    private static let ready: Bool = {
        guard let bundle = Bundle.main.resourcePath else { return false }
        for (name, value) in ["PYTHONHOME": bundle + "/python", "PYTHONPATH": bundle, "PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1", "PYTHON_COLORS": "0"] { setenv(name, value, 1) }
        Py_InitializeEx(0)
        guard Py_IsInitialized() != 0 else { return false }
        PyEval_SaveThread()   // so any thread can take it
        return true
    }()

    private static func say(_ text: String, _ to: Int32) { _ = Array(text.utf8).withUnsafeBytes { write(to, $0.baseAddress, $0.count) } }

    static func run(_ words: [String], input: Int32, output: Int32, wrong: Int32, tty: Bool) -> Int32 {
        guard turn.try() else {
            say("Python is already running in another tab.\n", wrong)
            return 1
        }
        defer { turn.unlock() }
        guard ready, let job = try? JSONSerialization.data(withJSONObject: ["words": words, "in": input, "out": output, "err": wrong, "tty": tty, "cwd": FileManager.default.currentDirectoryPath, "site": packages] as [String: Any]) else {
            say("Python didn't start.\n", wrong)
            return 1
        }
        state.withLock { running = true }
        defer { state.withLock { running = false } }
        let hold = PyGILState_Ensure()
        defer { PyGILState_Release(hold) }
        guard PyRun_SimpleStringFlags("import ari_shell; ari_shell.main('\(job.base64EncodedString())')", nil) == 0, let module = PyImport_ImportModule("ari_shell") else { return 1 }
        defer { Py_DecRef(module) }
        guard let status = PyObject_GetAttrString(module, "status") else { return 1 }
        defer { Py_DecRef(status) }
        return Int32(truncatingIfNeeded: PyLong_AsLong(status))
    }

    /// Ctrl-C. Waits for Python's lock, so not on the main thread.
    static func stop() {
        guard isRunning else { return }
        Thread.detachNewThread {
            let hold = PyGILState_Ensure()
            PyRun_SimpleStringFlags("import ari_shell; ari_shell.stop()", nil)
            PyGILState_Release(hold)
        }
    }
}

/// ios_system calls this by its name, for python3 and pip (PhoneShell.swift).
@_cdecl("ari_python")
public func ariPython(argc: Int32, argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 {
    let words = (0 ..< Int(argc)).compactMap { argv?[$0].map { String(cString: $0) } }
    guard let input = ios_stdin(), let output = ios_stdout(), let wrong = ios_stderr() else { return 1 }
    fflush(output)
    return Snake.run(words, input: fileno(input), output: fileno(output), wrong: fileno(wrong), tty: ios_isatty(fileno(input)) != 0)
}
