import Foundation

private final class ParqLensCoreBundleToken {}

public enum ParqLensCoreInfo {
    public static var version: String {
        Bundle(for: ParqLensCoreBundleToken.self)
            .infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "0.0.0-dev"
    }
}
