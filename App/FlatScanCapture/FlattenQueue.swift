// Flattening, one capture at a time. Main thread only.
//
// The flattener gives each job a time limit that starts when the job is
// handed over, so a job is handed over only when the one before has ended;
// a page scanned behind three others does not run out of time waiting.

import Foundation

final class FlattenQueue {
    private struct Job {
        let folder: URL
        let started: () -> Void
        let progress: (String) -> Void
        let completion: (Result<FlattenReport, Error>) -> Void
    }

    #if DEBUG
    /// Takes the flattener's place in the unit tests, which then say when a page is
    /// made, or that it is not. Never set by the app.
    static var pretendFlattener: ((_ captureFolder: URL, _ progress: @escaping (String) -> Void,
                                   _ completion: @escaping (Result<FlattenReport, Error>) -> Void) -> Void)?
    #endif

    private var waiting: [Job] = []
    private var running = false

    /// How many captures are waiting or being flattened.
    var count: Int { waiting.count + (running ? 1 : 0) }

    /// Adds a capture. `started` runs when its turn comes; all three run on
    /// the main queue, `completion` exactly once.
    func add(captureFolder: URL,
             started: @escaping () -> Void,
             progress: @escaping (String) -> Void,
             completion: @escaping (Result<FlattenReport, Error>) -> Void) {
        waiting.append(Job(folder: captureFolder, started: started, progress: progress, completion: completion))
        next()
    }

    private func next() {
        guard !running, !waiting.isEmpty else { return }
        let job = waiting.removeFirst()
        running = true
        job.started()
        let ended: (Result<FlattenReport, Error>) -> Void = { [weak self] result in
            job.completion(result)
            self?.running = false
            self?.next()
        }
        #if DEBUG
        if let pretend = Self.pretendFlattener {
            pretend(job.folder, job.progress, ended)
            return
        }
        #endif
        Flattener.run(captureFolder: job.folder, progress: job.progress, completion: ended)
    }
}
