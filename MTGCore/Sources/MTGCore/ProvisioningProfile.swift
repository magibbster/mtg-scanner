import Foundation

/// The permission file added when an app is signed for installing outside the App Store.
public enum ProvisioningProfile {
    /// When the app stops opening. The file is a property list wrapped in a signature.
    public static func expiry(in file: Data) -> Date? {
        guard let start = file.range(of: Data("<?xml".utf8)),
              let end = file.range(of: Data("</plist>".utf8), in: start.lowerBound..<file.endIndex),
              let list = try? PropertyListSerialization.propertyList(from: Data(file[start.lowerBound..<end.upperBound]), format: nil)
        else { return nil }
        return (list as? [String: Any])?["ExpirationDate"] as? Date
    }
}
