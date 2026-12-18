import Foundation
import CoreServices

/// Observa pastas com FSEvents (D12): app instalado/removido dispara `onChange` sem reabrir o LaunchPad.
/// O FSEvents já junta rajadas de eventos dentro de `latency` segundos.
public final class FSWatcher: @unchecked Sendable {
    public typealias Handler = @Sendable ([String]) -> Void

    private let paths: [String]
    private let latency: TimeInterval
    private let handler: Handler
    private let queue = DispatchQueue(label: "dev.raul.launchpad.fswatcher")
    private let queueKey = DispatchSpecificKey<Void>()
    private var stream: FSEventStreamRef?

    public init(paths: [String], latency: TimeInterval = 1.0, onChange: @escaping Handler) {
        self.paths = paths
        self.latency = latency
        self.handler = onChange
        queue.setSpecific(key: queueKey, value: ())
    }

    /// Executa na fila do watcher; se já estamos nela (ex.: `stop()` chamado de dentro do handler), roda direto,
    /// porque `queue.sync` reentrante travaria (P4).
    private func onQueue(_ work: () -> Void) {
        if DispatchQueue.getSpecific(key: queueKey) != nil { work() } else { queue.sync(execute: work) }
    }

    deinit { stop() }

    /// Começa a observar. Devolve `false` se o FSEvents não conseguiu criar o stream.
    @discardableResult
    public func start() -> Bool {
        var result = false
        onQueue {
            guard stream == nil else { result = true; return }
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil, release: nil, copyDescription: nil
            )
            let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
                guard let info else { return }
                let watcher = Unmanaged<FSWatcher>.fromOpaque(info).takeUnretainedValue()
                let array = unsafeBitCast(eventPaths, to: CFArray.self) as? [String] ?? []
                watcher.handler(Array(array.prefix(count)))
            }
            let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
            guard let s = FSEventStreamCreate(
                kCFAllocatorDefault, callback, &context, paths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags
            ) else { return }
            FSEventStreamSetDispatchQueue(s, queue)
            guard FSEventStreamStart(s) else { FSEventStreamInvalidate(s); FSEventStreamRelease(s); return }
            stream = s
            result = true
        }
        return result
    }

    public func stop() {
        onQueue {
            guard let s = stream else { return }
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            stream = nil
        }
    }
}
