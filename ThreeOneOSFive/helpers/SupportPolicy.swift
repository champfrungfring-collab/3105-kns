import Foundation

/// Upstream-style fail-closed checks, extended for verified point releases (26.6.2, 27.0.1, 27.3.1).
enum ExploitSupportPolicy {
    static let verifiedIOS17Range = "17.0–17.7.x"
    static let verifiedIOS18Range = "18.0–18.7.1"
    static let verifiedIOS26Range = "26.0–26.6.2"
    static let verifiedIOS27PointReleases = "27.0.1, 27.3.1"

    static let verifiedIOS27Builds: [(beta: Int, publicBeta: Int?, build: String)] = [
        (1, nil, "24A5355q"),
        (2, nil, "24A5370h"),
        (3, 1, "24A5380h"),
        (4, 2, "24A5390f")
    ]

    static let verifiedIOS27ReleaseBuilds: [(semver: String, build: String)] = [
        ("27.3.1", "24C101")
    ]

    static let recognizedNewerReleases: [(major: Int, minor: Int, patch: Int)] = [
        (26, 6, 2),
        (27, 0, 1),
        (27, 3, 1)
    ]

    static func recognizesVersion(major: Int, minor: Int, patch: Int) -> Bool {
        guard major >= 0, minor >= 0, patch >= 0 else { return false }
        return recognizedNewerReleases.contains {
            $0.major == major && $0.minor == minor && $0.patch == patch
        }
    }

    static func iOS27BetaNumber(for build: String) -> Int? {
        verifiedIOS27Builds.first { $0.build == build }?.beta
    }

    static func iOS27PublicBetaNumber(for build: String) -> Int? {
        verifiedIOS27Builds.first { $0.build == build }?.publicBeta
    }

    static func supportsKernelExploit(major: Int, minor: Int, patch: Int) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }

        if major == 17 {
            return minor <= 7
        }

        if major == 18 {
            return minor < 7 || (minor == 7 && patch <= 1)
        }

        return false
    }

    private static func supportsIOS27(
        minor: Int,
        patch: Int,
        build: String
    ) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }

        if minor == 0, patch == 0 {
            return iOS27BetaNumber(for: build) != nil
        }

        if minor == 0, patch == 1 {
            return true
        }

        if minor == 3, patch == 1 {
            if let pinned = verifiedIOS27ReleaseBuilds.first(where: { $0.semver == "27.3.1" }) {
                return pinned.build == build
            }
            return true
        }

        return false
    }

    static func isSupported(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        if supportsKernelExploit(major: major, minor: minor, patch: patch) {
            return true
        }

        if major == 26 {
            guard minor >= 0, patch >= 0 else { return false }
            return minor < 6 || (minor == 6 && patch <= 2)
        }

        if major == 27 {
            return supportsIOS27(minor: minor, patch: patch, build: build)
        }

        return false
    }
}