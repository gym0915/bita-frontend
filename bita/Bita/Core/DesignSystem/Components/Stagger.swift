/**
 * [INPUT]: 依赖 SwiftUI 和 QiShiMotion。
 * [OUTPUT]: 提供 交错入场配置和视图扩展。
 * [POS]: 协调列表元素的入场动画。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

private struct QiShiStaggerEntranceTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.visualEffect { content, geometry in
            content
                .offset(y: phase.isIdentity ? 0 : geometry.size.height)
                .opacity(phase.isIdentity ? 1 : 0)
        }
    }
}

struct QiShiStaggerConfiguration {
    var interval = QiShiMotion.StaggerEntrance.interval
    var animation = QiShiMotion.StaggerEntrance.animation(reduceMotion: false)
}

private struct StaggerItem: Equatable {
    let id: AnyHashable
    let order: Int
    let frame: CGRect
}

private struct StaggerFrames: PreferenceKey {
    static var defaultValue: [StaggerItem] { [] }
    static func reduce(value: inout [StaggerItem], nextValue: () -> [StaggerItem]) {
        value.append(contentsOf: nextValue())
    }
}

private struct StaggerPlayback: Equatable {
    var session = UUID()
    var waiting = false
    var delays: [AnyHashable: Double] = [:]
}

@Observable
private final class StaggerRevealedItems {
    var sessions: [AnyHashable: UUID] = [:]
}

private struct StaggerRevealedKey: EnvironmentKey {
    static var defaultValue: StaggerRevealedItems? { nil }
}

private struct StaggerPlaybackKey: EnvironmentKey {
    static var defaultValue: StaggerPlayback { StaggerPlayback() }
}

private struct StaggerAnimationKey: EnvironmentKey {
    static var defaultValue: Animation? { nil }
}

private extension EnvironmentValues {
    var staggerRevealed: StaggerRevealedItems? {
        get { self[StaggerRevealedKey.self] }
        set { self[StaggerRevealedKey.self] = newValue }
    }

    var staggerPlayback: StaggerPlayback {
        get { self[StaggerPlaybackKey.self] }
        set { self[StaggerPlaybackKey.self] = newValue }
    }
    var staggerAnimation: Animation? {
        get { self[StaggerAnimationKey.self] }
        set { self[StaggerAnimationKey.self] = newValue }
    }
}

extension View {
    func qiShiStagger<ID: Hashable>(id: ID, order: Int) -> some View {
        qiShiStagger(id: id, order: order, transition: QiShiStaggerEntranceTransition())
    }

    func qiShiStagger<ID: Hashable, T: Transition>(id: ID, order: Int, transition: T) -> some View {
        modifier(QiShiStaggerElement(id: AnyHashable(id), order: order, transition: transition))
    }

    /// Apply to the viewport, not the full scroll content.
    func qiShiStaggerContainer(
        active: Bool,
        interrupted: Bool = false,
        replay: Int = 0,
        configuration: QiShiStaggerConfiguration = .init()
    ) -> some View {
        modifier(QiShiStaggerContainer(active: active, interrupted: interrupted, replay: replay, configuration: configuration))
    }
}

private struct QiShiStaggerContainer: ViewModifier {
    let active: Bool
    let interrupted: Bool
    let replay: Int
    let configuration: QiShiStaggerConfiguration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playback = StaggerPlayback(waiting: true)
    @State private var items: [StaggerItem] = []
    @State private var revealed = StaggerRevealedItems()
    @State private var viewport = CGRect.zero

    private var enabled: Bool { active && !interrupted && !reduceMotion }

    func body(content: Content) -> some View {
        content
            .environment(\.staggerRevealed, revealed)
            .environment(\.staggerPlayback, enabled ? playback : StaggerPlayback(session: playback.session))
            .environment(\.staggerAnimation, enabled ? configuration.animation : nil)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                viewport = $0
                schedule()
            }
            .onPreferenceChange(StaggerFrames.self) {
                items = $0
                schedule()
            }
            .onDisappear { finish() }
            .onChange(of: active) { _, active in
                playback = StaggerPlayback(waiting: active)
                schedule()
            }
            .onChange(of: replay) { _, _ in
                playback = StaggerPlayback(waiting: active)
                schedule()
            }
            .onChange(of: interrupted) { _, value in
                if value { finish() }
            }
            .onChange(of: reduceMotion) { _, value in
                if value { finish() }
            }
    }

    private func schedule() {
        guard enabled, playback.waiting, viewport.height > 0 else { return }
        // Compare vertical bounds so horizontal page movement does not affect selection.
        let visible = items.filter {
            $0.frame.maxY > viewport.minY && $0.frame.minY < viewport.maxY
        }.sorted {
            $0.frame.minY == $1.frame.minY ? $0.order < $1.order : $0.frame.minY < $1.frame.minY
        }
        guard !visible.isEmpty else { return }
        playback.delays = Dictionary(visible.enumerated().map {
            ($0.element.id, Double($0.offset) * configuration.interval)
        }, uniquingKeysWith: { first, _ in first })
        playback.waiting = false
    }

    private func finish() {
        playback = StaggerPlayback()
    }
}

private struct QiShiStaggerElement<T: Transition>: ViewModifier {
    let id: AnyHashable
    let order: Int
    let transition: T
    @Environment(\.staggerPlayback) private var playback
    @Environment(\.staggerAnimation) private var animation
    @Environment(\.staggerRevealed) private var revealed

    private var visible: Bool {
        !playback.waiting && (playback.delays[id] == nil || revealed?.sessions[id] == playback.session)
    }

    func body(content: Content) -> some View {
        transition
            .apply(content: content, phase: visible ? .identity : .willAppear)
            .animation(visible && playback.delays[id] != nil ? animation : nil, value: visible)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: StaggerFrames.self, value: [
                        StaggerItem(id: id, order: order, frame: geometry.frame(in: .global))
                    ])
                }
            }
            .task(id: playback) {
                guard !playback.waiting, let delay = playback.delays[id] else { return }
                do {
                    try await Task.sleep(for: .seconds(delay))
                    try Task.checkCancellation()
                    revealed?.sessions[id] = playback.session
                } catch { }
            }
    }
}
