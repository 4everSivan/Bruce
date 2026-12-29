import AppKit
import ObjectiveC
import QuartzCore
import XCTest
@testable import BruceApp
@testable import BruceAppCore
@testable import BruceOnboardingCore

/// 用真实鼠标与键盘事件驱动屏幕外的看板, 锁定两处长按排序与短点收放的行为 (C318)。
///
/// 坐标取自 `dashboard-stack` 与 `dashboard-tab-subscription` 基线画面, 左上角为原点。
final class ReorderInteractionTests: XCTestCase {
    private typealias Sections = [SubscriptionProviderID]

    @MainActor
    func testStackCards() throws {
        BaselineEnvironment.pinSystemPreferences()
        try run { make in
            // 标题行短点收起, 再点展开。
            var board = try make(.stack, false)
            board.click(CGPoint(x: 200, y: 60))
            XCTAssertEqual(board.model.collapsedCards, [.usage])
            board.click(CGPoint(x: 200, y: 60))
            XCTAssertEqual(board.model.collapsedCards, [])

            // 展开卡的正文短点也会收起; 卡内按钮不会。
            board.click(CGPoint(x: 170, y: 205))
            XCTAssertEqual(board.model.collapsedCards, [.usage])

            board = try make(.stack, false)
            board.click(CGPoint(x: 331, y: 334))
            XCTAssertEqual(board.model.collapsedCards, [], "点按卡内按钮不应收起卡片")

            // 长按后不移动就松手: 不改序, 也不当作短点。
            board.press(CGPoint(x: 200, y: 490))
            board.release()
            XCTAssertEqual(board.model.cardOrder, [.usage, .subscription, .hourly])
            XCTAssertEqual(board.model.collapsedCards, [])

            // 蓄力未满就移开: 取消, 之后回到原处松手也不算短点。
            board.send(.leftMouseDown, at: CGPoint(x: 200, y: 490))
            board.drag(to: CGPoint(x: 200, y: 520))
            board.drag(to: CGPoint(x: 200, y: 490))
            board.release()
            XCTAssertEqual(board.model.cardOrder, [.usage, .subscription, .hourly])
            XCTAssertEqual(board.model.collapsedCards, [])

            // 拖动中按 Esc: 回到原位。
            board.press(CGPoint(x: 200, y: 490))
            board.drag(to: CGPoint(x: 200, y: 60))
            board.escape()
            board.release()
            XCTAssertEqual(board.model.cardOrder, [.usage, .subscription, .hourly])

            // 长按标题行拖到最上方。
            board.press(CGPoint(x: 200, y: 490))
            board.drag(to: CGPoint(x: 200, y: 60))
            board.release()
            XCTAssertEqual(board.model.cardOrder, [.subscription, .usage, .hourly])
            XCTAssertEqual(board.model.collapsedCards, [])

            // 展开卡的正文长按不触发卡片拖动。
            board = try make(.stack, false)
            board.press(CGPoint(x: 170, y: 205))
            board.drag(to: CGPoint(x: 170, y: 800))
            board.release()
            XCTAssertEqual(board.model.cardOrder, [.usage, .subscription, .hourly])

            // 收起后整张卡都能拖。
            board = try make(.stack, true)
            let last = board.height - 60 - 30
            XCTAssertTrue(board.highlights(CGPoint(x: 200, y: last)))
            board.press(CGPoint(x: 200, y: last))
            board.drag(to: CGPoint(x: 200, y: 50))
            board.release()
            XCTAssertEqual(board.model.cardOrder, [.hourly, .usage, .subscription])
            XCTAssertEqual(board.model.collapsedCards, [.usage, .subscription, .hourly])
        }
    }

    @MainActor
    func testSubscriptionSections() throws {
        BaselineEnvironment.pinSystemPreferences()
        try run { make in
            // 级联展开态: 段落正文短点收起订阅卡, 段内按钮不会。
            var board = try make(.stack, false)
            let order = board.sections
            XCTAssertEqual(order.prefix(3), [.claude, .kimi, .zhipu])
            board.click(CGPoint(x: 250, y: 600))
            XCTAssertEqual(board.model.collapsedCards, [.subscription])

            board = try make(.stack, false)
            board.click(CGPoint(x: 313, y: 531))
            XCTAssertEqual(board.model.collapsedCards, [], "点按去设置不应收起订阅卡")

            // 段落长按拖动只改服务顺序, 不动卡片。
            board.press(CGPoint(x: 250, y: 600))
            board.drag(to: CGPoint(x: 250, y: 505))
            board.release()
            XCTAssertEqual(board.sections.prefix(3), [.kimi, .claude, .zhipu])
            XCTAssertEqual(board.sections.dropFirst(3), order.dropFirst(3))
            XCTAssertEqual(board.model.cardOrder, [.usage, .subscription, .hourly])

            // 拖得太远松手: 取消。
            let current = board.sections
            board.press(CGPoint(x: 250, y: 600))
            board.drag(to: CGPoint(x: 900, y: 505))
            board.release()
            XCTAssertEqual(board.sections, current)

            // 单卡模式: 同样能拖, 但短点不收起。
            board = try make(.tabbed, false)
            XCTAssertTrue(board.highlights(CGPoint(x: 250, y: 160)))
            board.click(CGPoint(x: 250, y: 160))
            XCTAssertEqual(board.model.collapsedCards, [])
            board.press(CGPoint(x: 250, y: 160))
            board.drag(to: CGPoint(x: 250, y: 440))
            board.release()
            XCTAssertEqual(board.sections.first, .claude)
            XCTAssertEqual(board.sections.dropFirst().first, .zhipu)
            XCTAssertEqual(
                board.sections.filter { order.prefix(5).contains($0) }.last, .kimi, "应拖到最后一段之后"
            )
        }
    }

    @MainActor
    private func run(
        _ body: (_ make: (DashboardLayoutMode, _ collapsed: Bool) throws -> PointerBoard) throws -> Void
    ) throws {
        try XCTSkipIf(NSScreen.main == nil, "没有屏幕, 无法驱动拖动动画")
        try BaselineEnvironment.withStandIns { directory, artifacts in
            PointerBoard.exchange()
            var open: [PointerBoard] = []
            defer {
                open.forEach { $0.renderer.close() }
                PointerBoard.exchange()
            }
            try body { layout, collapsed in
                let board = PointerBoard(renderer: BaselineRenderer(
                    scene: BaselineScene(
                        name: "reorder", kind: .dashboard(layout, card: .subscription, collapsed: collapsed)
                    ),
                    sample: try BaselineSample(
                        directory: directory.appendingPathComponent(UUID().uuidString),
                        artifacts: artifacts, style: .nothing, appearance: .light
                    )
                ))
                BaselineRenderer.spin(0.6)
                open.append(board)
                return board
            }
        }
    }
}

/// 一块接收指针事件的看板。系统鼠标位置改为最近一次发送的位置, 不移动用户的鼠标;
/// 屏幕外的窗口没有帧时钟, 拖动动画改用主屏幕的。
@MainActor
private final class PointerBoard {
    nonisolated(unsafe) fileprivate static var screenLocation = CGPoint.zero
    nonisolated(unsafe) fileprivate static var pressedButtons = 0

    let renderer: BaselineRenderer
    private var last = CGPoint.zero

    init(renderer: BaselineRenderer) { self.renderer = renderer }

    var model: AppModel { renderer.sample.model }
    var sections: [SubscriptionProviderID] { renderer.sample.coordinator.subscriptionProviderOrder }
    var height: CGFloat { renderer.window.contentView!.bounds.height }

    func send(_ type: NSEvent.EventType, at point: CGPoint) {
        last = point
        let window = renderer.window
        let location = NSPoint(x: point.x, y: height - point.y)
        Self.screenLocation = window.convertPoint(toScreen: location)
        Self.pressedButtons = type == .leftMouseUp || type == .mouseMoved ? 0 : 1
        NSApp.sendEvent(NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!)
        BaselineRenderer.spin(0.04)
    }

    /// 指针移到该处时出现悬停反馈, 移开后恢复原样。
    func highlights(_ point: CGPoint) -> Bool {
        let away = CGPoint(x: 200, y: 10)
        let images = [away, point, away].map { target in
            send(.mouseMoved, at: target)
            BaselineRenderer.spin(0.5)
            return renderer.capture()
        }
        return images[0] != images[1] && images[0] == images[2]
    }

    func click(_ point: CGPoint) {
        send(.mouseMoved, at: point)
        send(.leftMouseDown, at: point)
        send(.leftMouseUp, at: point)
        BaselineRenderer.spin(0.7)
    }

    /// 按住直到卡片浮起。
    func press(_ point: CGPoint) {
        send(.mouseMoved, at: point)
        send(.leftMouseDown, at: point)
        BaselineRenderer.spin(0.65)
    }

    func drag(to point: CGPoint) {
        let start = last
        for step in 1...4 {
            let part = CGFloat(step) / 4
            send(.leftMouseDragged, at: CGPoint(
                x: start.x + (point.x - start.x) * part, y: start.y + (point.y - start.y) * part
            ))
        }
        BaselineRenderer.spin(0.2)
    }

    func release() {
        send(.leftMouseUp, at: last)
        BaselineRenderer.spin(0.9)
    }

    func escape() {
        NSApp.sendEvent(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: renderer.window.windowNumber, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        )!)
        BaselineRenderer.spin(0.05)
    }

    static func exchange() {
        for (original, stand) in [
            (#selector(getter: NSEvent.mouseLocation), #selector(NSEvent.boardMouseLocation)),
            (#selector(getter: NSEvent.pressedMouseButtons), #selector(NSEvent.boardPressedButtons)),
        ] {
            method_exchangeImplementations(
                class_getClassMethod(NSEvent.self, original)!, class_getClassMethod(NSEvent.self, stand)!
            )
        }
        method_exchangeImplementations(
            class_getInstanceMethod(NSWindow.self, #selector(NSWindow.displayLink(target:selector:)))!,
            class_getInstanceMethod(NSWindow.self, #selector(NSWindow.boardDisplayLink(target:selector:)))!
        )
    }
}

private extension NSWindow {
    @objc func boardDisplayLink(target: Any, selector: Selector) -> CADisplayLink {
        NSScreen.main!.displayLink(target: target, selector: selector)
    }
}

private extension NSEvent {
    @objc class func boardMouseLocation() -> NSPoint { PointerBoard.screenLocation }
    @objc class func boardPressedButtons() -> Int { PointerBoard.pressedButtons }
}
