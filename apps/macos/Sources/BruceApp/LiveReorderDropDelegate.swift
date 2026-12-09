import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - D3 实时让位拖动

/// D3 实时让位排序 (定稿 settings-layout-demo.html): 仅手柄可发起拖拽;
/// 悬停经过目标行时立即带着动画交换位置, 其他行实时滑动让位, 松手即落定.
/// dragged id 经 item provider 异步解析 (同进程约一帧), 连续 hover 由
/// `dragged != target` 去重; move 回调内部完成持久化.
struct LiveReorderDropDelegate<ID: RawRepresentable & Equatable & Sendable>: DropDelegate
    where ID.RawValue == String
{
    let target: ID
    let motionSuppressed: Bool
    let move: (ID, ID) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) {
        guard let provider = info.itemProviders(for: [.text]).first else { return }
        let target = self.target
        _ = provider.loadObject(ofClass: String.self) { raw, _ in
            guard let raw else { return }
            Task { @MainActor in
                guard let dragged = ID(rawValue: raw), dragged != target else { return }
                withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.15)) {
                    move(dragged, target)
                }
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool { true }
}
