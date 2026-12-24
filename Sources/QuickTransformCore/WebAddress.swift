import Foundation

/// What `{{url}}` may send. Apps also report file paths and internal addresses
/// (`file:`, `vscode-file:`, `about:`), which can hold private details and aren't pages.
public enum WebAddress {
    /// The address if it is http or https, or nil.
    public static func only(_ address: String?) -> String? {
        guard let address, let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host()?.isEmpty == false else { return nil }
        return address
    }
}
