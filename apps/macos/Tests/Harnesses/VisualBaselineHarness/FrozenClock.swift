import Foundation

/// 冻结本测试包内的 `Date()`: 视图与映射层直接读取当前时间, 不冻结就无法与入库基线比较。
///
/// 链接器优先采用包内定义, 因此这里提供 `Date.init()` 与 `Date.now` 的同名符号;
/// 只影响本测试包 (每个测试 target 单独链接), 正式应用与其他测试不受影响。
/// 未冻结时返回真实时间。
enum FrozenClock {
    nonisolated(unsafe) static var instant: Double?
}

@_silgen_name("$s10Foundation4DateVACycfC")
public func frozenDateInit() -> Date {
    Date(timeIntervalSinceReferenceDate: FrozenClock.instant ?? CFAbsoluteTimeGetCurrent())
}

@_silgen_name("$s10Foundation4DateV3nowACvgZ")
public func frozenDateNow() -> Date {
    frozenDateInit()
}
