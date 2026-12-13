import Foundation
import Testing
@testable import OttoCore

@Suite struct PhotoWaiterTests {
  @Test func deliversTheRequestedPhoto() async throws {
    let waiter = PhotoWaiter()
    let data = try await waiter.wait(timeout: .seconds(2)) {
      Task { await waiter.deliver(Data([1, 2, 3])) }
    }
    #expect(data == Data([1, 2, 3]))
    #expect(await !waiter.isWaiting)
  }

  @Test func dropsPhotosNobodyAskedFor() async {
    let waiter = PhotoWaiter()
    #expect(await waiter.deliver(Data([9])) == false)
  }

  @Test func timesOut() async {
    let waiter = PhotoWaiter()
    await #expect(throws: PhotoWaitError.timeout) {
      try await waiter.wait(timeout: .milliseconds(50)) {}
    }
    #expect(await !waiter.isWaiting)
  }

  @Test func secondRequestIsBusy() async throws {
    let waiter = PhotoWaiter()
    let first = Task { try await waiter.wait(timeout: .seconds(2)) {} }
    while await !waiter.isWaiting { await Task.yield() }
    await #expect(throws: PhotoWaitError.busy) { try await waiter.wait(timeout: .seconds(1)) {} }
    await waiter.deliver(Data([7]))
    #expect(try await first.value == Data([7]))
  }

  @Test func lateTimeoutDoesNotHitTheNextRequest() async throws {
    let waiter = PhotoWaiter()
    _ = try await waiter.wait(timeout: .milliseconds(80)) { Task { await waiter.deliver(Data([1])) } }
    // The first request's timer fires during the second wait; it must not fail it.
    let second = try await waiter.wait(timeout: .seconds(2)) {
      Task {
        try? await Task.sleep(for: .milliseconds(150))
        await waiter.deliver(Data([2]))
      }
    }
    #expect(second == Data([2]))
  }

  @Test func failureIsReported() async {
    let waiter = PhotoWaiter()
    await #expect(throws: PhotoWaitError.failed("busy")) {
      try await waiter.wait(timeout: .seconds(2)) { Task { await waiter.fail("busy") } }
    }
  }

  @Test func cancellationEndsTheWait() async {
    let waiter = PhotoWaiter()
    let task = Task { try await waiter.wait(timeout: .seconds(5)) {} }
    while await !waiter.isWaiting { await Task.yield() }
    task.cancel()
    await #expect(throws: PhotoWaitError.cancelled) { try await task.value }
  }

  @Test func retryRunsOnceMoreThenGivesUp() async throws {
    let counter = Counter()
    let value = try await withRetry(retries: 1) {
      if await counter.next() == 1 { throw PhotoWaitError.timeout }
      return "ok"
    }
    #expect(value == "ok")
    let always = Counter()
    await #expect(throws: PhotoWaitError.timeout) {
      try await withRetry(retries: 1) { _ = await always.next(); throw PhotoWaitError.timeout }
    }
    #expect(await always.count == 2)
  }

  @Test func retrySkipsErrorsItShouldNotRetry() async {
    let counter = Counter()
    await #expect(throws: CaptureBlocked.self) {
      try await withRetry(retries: 3, shouldRetry: { !($0 is CaptureBlocked) }) {
        _ = await counter.next(); throw CaptureBlocked()
      }
    }
    #expect(await counter.count == 1)
  }
}

actor Counter {
  var count = 0
  func next() -> Int { count += 1; return count }
}

@Suite struct StalePhotoTests {
  @Test func dropsAPhotoTakenBeforeTheRequest() async throws {
    let waiter = PhotoWaiter()
    let start = Date()
    let old = start.addingTimeInterval(-30)
    let data = try await waiter.wait(timeout: .seconds(2), notBefore: start) {
      Task {
        #expect(await waiter.deliver(Data([1]), takenAt: old) == false)
        #expect(await waiter.deliver(Data([2]), takenAt: start.addingTimeInterval(1)))
      }
    }
    #expect(data == Data([2]))
  }

  @Test func allowsSmallClockSkew() async throws {
    let waiter = PhotoWaiter()
    let start = Date()
    let data = try await waiter.wait(timeout: .seconds(2), notBefore: start) {
      Task { await waiter.deliver(Data([3]), takenAt: start.addingTimeInterval(-1)) }
    }
    #expect(data == Data([3]))
  }

  @Test func acceptsPhotosWithoutATimestamp() async throws {
    let waiter = PhotoWaiter()
    let data = try await waiter.wait(timeout: .seconds(2), notBefore: Date()) {
      Task { await waiter.deliver(Data([4])) }
    }
    #expect(data == Data([4]))
  }
}
