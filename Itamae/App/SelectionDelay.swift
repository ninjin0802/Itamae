import AppKit

/// 矢印キーを押し続けて通った行まで取得しないように、キーで選んだ行は止まってから開く
@MainActor final class SelectionDelay {
    var isKeyEvent: () -> Bool = { NSApp.currentEvent?.type == .keyDown }
    var wait: () async -> Void = { try? await Task.sleep(for: .milliseconds(300)) }
    private var task: Task<Void, Never>?

    func run(_ action: @escaping @MainActor () async -> Void) {
        cancel()
        guard isKeyEvent() else {
            Task.immediate { await action() }
            return
        }
        task = Task { [wait] in
            await wait()
            if !Task.isCancelled { await action() }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
