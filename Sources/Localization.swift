import Foundation

/// Localize system-authored text before passing it to SwiftUI, notifications or errors.
/// Arguments are strings so filenames, counts and user-authored text stay literal.
func L(_ key: String, _ values: String...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !values.isEmpty else { return format }
    return String(format: format, locale: Locale.current,
                  arguments: values.map { $0 as CVarArg })
}

/// English needs a distinct singular. Both Chinese variants use the same measure word at every count.
func localizedCount(_ count: Int, one: String, other: String) -> String {
    count == 1 ? L(one) : L(other, String(count))
}
