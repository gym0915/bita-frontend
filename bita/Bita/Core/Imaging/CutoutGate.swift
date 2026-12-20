/**
 * [INPUT]: 依赖 Foundation。
 * [OUTPUT]: 提供 CutoutGate 并发闸门，限制同时进入 Vision 抠图的任务上限并支持排队期间立即取消。
 * [POS]: 供 MealMultiCaptureViewModel 调控连拍后台抠图并行度，让 Vision 与 CPU 贴纸渲染流水线重叠。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

/// 并发闸门：同一时刻最多放 `limit` 个任务进入受保护区域，其余排队。
///
/// 排队中的任务若被取消，会立即从等待队列移除并抛出 CancellationError，
/// 避免继续挂起占用图片内存。
actor CutoutGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private let limit: Int
    private var running = 0
    private var waiters: [Waiter] = []

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    nonisolated func run<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        do {
            let result = try await body()
            await release()
            return result
        } catch {
            await release()
            throw error
        }
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if running < limit {
            running += 1
            return
        }
        let token = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append(Waiter(id: token, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: token) }
        }
    }

    private func cancelWaiter(id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func release() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            // 名额直接交给下一个仍在等待的排队者，running 数不变
            next.continuation.resume()
            return
        }
        running = max(0, running - 1)
    }
}
