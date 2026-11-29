import Foundation

extension Array where Element == String {
    /// 中文用顿号、英文用逗号连接名称
    var localizedList: String {
        joined(separator: String(localized: "、", comment: "名称列表之间的分隔符"))
    }
}
