import Foundation

/// Device support follows upstream [YangJiiii/3105](https://github.com/YangJiiii/3105) behavior,
/// with KOENIGSEGG-KNS extensions: every iOS **26.x** and **27.x** release is enabled (not only
/// 26.0–26.6.1 or listed 27.0 beta builds). iOS **17.x** and **18.x** full lines are enabled too.
enum ExploitSupportPolicy {
    static let verifiedIOS17Range = "17.x"
    static let verifiedIOS18Range = "18.x"
    static let verifiedIOS26Range = "26.x"
    static let verifiedIOS27Range = "27.x"

    private static let supportedMajors: Set<Int> = [17, 18, 26, 27]
    private static let exclusiveUpperBoundMajor = 28

    /// Reference builds from upstream 3105 (informational; all 27.x minors are supported).
    static let verifiedIOS27Builds: [(beta: Int, publicBeta: Int?, build: String)] = [
        (1, nil, "24A5355q"),
        (2, nil, "24A5370h"),
        (3, 1, "24A5380h"),
        (4, 2, "24A5390f")
    ]

    static func iOS27BetaNumber(for build: String) -> Int? {
        verifiedIOS27Builds.first { $0.build == build }?.beta
    }

    static func iOS27PublicBetaNumber(for build: String) -> Int? {
        verifiedIOS27Builds.first { $0.build == build }?.publicBeta
    }

    /// Upstream 3105 kernel-exploit note (iOS 17–18); app flow still matches upstream auto-run.
    static func supportsKernelExploit(major: Int, minor: Int, patch: Int) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }
        if major == 17 { return minor <= 7 }
        if major == 18 { return minor < 7 || (minor == 7 && patch <= 1) }
        return false
    }

    static func isSupported(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        _ = build
        guard minor >= 0, patch >= 0 else { return false }
        guard major < exclusiveUpperBoundMajor, supportedMajors.contains(major) else { return false }
        return true
    }
}