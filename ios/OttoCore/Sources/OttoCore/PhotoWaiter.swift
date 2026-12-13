import Foundation

public enum PhotoWaitError: Error, Equatable {
  case busy
  case timeout
  case cancelled
  case failed(String)
}

/// Pairs one photo request with the next photo that arrives. The SDK's photo
/// publisher has no request id and also carries photos the wearer takes with the
/// glasses' shutter button, so: one request at a time, and anything that arrives
/// while nobody is waiting is dropped (never kept). A photo taken before the
/// request started (a slow transfer from an earlier, timed-out request) is
/// dropped too.
public actor PhotoWaiter {
  private var pending: CheckedContinuation<Data, any Error>?
  private var ticket: UInt64 = 0
  private var notBefore: Date?

  /// Allowance for the glasses' clock being a little behind the phone's.
  public static let clockSlack: TimeInterval = 2

  public init() {}

  public var isWaiting: Bool { pending != nil }

  /// Registers the waiter, then calls `trigger` to start the capture.
  public func wait(timeout: Duration, notBefore: Date? = nil, trigger: @Sendable () -> Void) async throws -> Data {
    guard pending == nil else { throw PhotoWaitError.busy }
    self.notBefore = notBefore
    ticket &+= 1
    let mine = ticket
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, any Error>) in
        pending = cont
        Task { [weak self] in
          try? await Task.sleep(for: timeout)
          await self?.finish(ticket: mine, with: .failure(PhotoWaitError.timeout))
        }
        trigger()
      }
    } onCancel: {
      Task { await self.finish(ticket: mine, with: .failure(PhotoWaitError.cancelled)) }
    }
  }

  /// Returns false when nobody asked for this photo, or it's older than the
  /// request; the caller must discard it.
  @discardableResult
  public func deliver(_ data: Data, takenAt: Date? = nil) -> Bool {
    guard pending != nil else { return false }
    if let notBefore, let takenAt, takenAt < notBefore.addingTimeInterval(-Self.clockSlack) { return false }
    finish(ticket: ticket, with: .success(data))
    return true
  }

  public func fail(_ message: String) {
    finish(ticket: ticket, with: .failure(PhotoWaitError.failed(message)))
  }

  private func finish(ticket t: UInt64, with result: Result<Data, any Error>) {
    guard t == ticket, let cont = pending else { return }
    pending = nil
    cont.resume(with: result)
  }
}

/// Runs `body`, retrying up to `retries` more times when `shouldRetry` says so.
/// Standalone Photo startup fails intermittently and the next try usually works.
public func withRetry<T: Sendable>(
  retries: Int = 1,
  shouldRetry: @Sendable (any Error) -> Bool = { _ in true },
  _ body: @Sendable () async throws -> T
) async throws -> T {
  var attempt = 0
  while true {
    do { return try await body() } catch {
      if attempt >= retries || !shouldRetry(error) || Task.isCancelled { throw error }
      attempt += 1
    }
  }
}
