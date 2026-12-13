import MWDATCore

/// Bridges an SDK announcer into an AsyncStream. Keep the token alive while reading.
func stream<T: Sendable>(_ announcer: any Announcer<T>) -> (AsyncStream<T>, any AnyListenerToken) {
  let (stream, cont) = AsyncStream.makeStream(of: T.self, bufferingPolicy: .bufferingNewest(16))
  let token = announcer.listen { cont.yield($0) }
  return (stream, token)
}

struct WaitTimeout: Error, CustomStringConvertible {
  let what: String
  var description: String { "Timed out waiting for \(what)." }
}

/// Waits until `stream` yields a value matching `done`; throws if `failure` maps a value
/// to an error first, or if `timeout` passes.
func waitFor<T: Sendable>(
  _ stream: AsyncStream<T>,
  timeout: Duration,
  what: String,
  failure: @escaping @Sendable (T) -> (any Error)? = { _ in nil },
  done: @escaping @Sendable (T) -> Bool
) async throws {
  try await withThrowingTaskGroup(of: Void.self) { group in
    group.addTask {
      for await value in stream {
        if let error = failure(value) { throw error }
        if done(value) { return }
      }
      throw WaitTimeout(what: what)
    }
    group.addTask {
      try await Task.sleep(for: timeout)
      throw WaitTimeout(what: what)
    }
    try await group.next()
    group.cancelAll()
  }
}
