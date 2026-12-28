#!/usr/bin/env swift
// CI smoke: must match ThreeOneOSFive/helpers/SupportPolicy.swift isSupported behavior.
import Foundation

enum ExploitSupportPolicy {
    static let verifiedIOS27Builds: [(beta: Int, publicBeta: Int?, build: String)] = [
        (1, nil, "24A5355q"),
        (2, nil, "24A5370h"),
        (3, 1, "24A5380h"),
        (4, 2, "24A5390f")
    ]

    static let verifiedIOS27ReleaseBuilds: [(semver: String, build: String)] = [
        ("27.3.1", "24C101")
    ]

    static func iOS27BetaNumber(for build: String) -> Int? {
        verifiedIOS27Builds.first { $0.build == build }?.beta
    }

    static func supportsKernelExploit(major: Int, minor: Int, patch: Int) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }
        if major == 17 { return minor <= 7 }
        if major == 18 { return minor < 7 || (minor == 7 && patch <= 1) }
        return false
    }

    private static func supportsIOS27(minor: Int, patch: Int, build: String) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }
        if minor == 0, patch == 0 { return iOS27BetaNumber(for: build) != nil }
        if minor == 0, patch == 1 { return true }
        if minor == 3, patch == 1 {
            if let pinned = verifiedIOS27ReleaseBuilds.first(where: { $0.semver == "27.3.1" }) {
                return pinned.build == build
            }
            return true
        }
        return false
    }

    static func isSupported(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        if supportsKernelExploit(major: major, minor: minor, patch: patch) { return true }
        if major == 26 {
            guard minor >= 0, patch >= 0 else { return false }
            return minor < 6 || (minor == 6 && patch <= 2)
        }
        if major == 27 { return supportsIOS27(minor: minor, patch: patch, build: build) }
        return false
    }
}

struct Case {
    let major: Int
    let minor: Int
    let patch: Int
    let build: String
    let expect: Bool
    let name: String
}

let cases: [Case] = [
    // Verified matrix (must stay aligned with scripts/pc_device_session_sim.py MATRIX_PROFILE_IDS)
    Case(major: 26, minor: 6, patch: 2, build: "X", expect: true, name: "26.6.2"),
    Case(major: 26, minor: 6, patch: 3, build: "X", expect: false, name: "26.6.3 rejected"),
    Case(major: 27, minor: 0, patch: 1, build: "24B123", expect: true, name: "27.0.1"),
    Case(major: 27, minor: 3, patch: 1, build: "24C101", expect: true, name: "27.3.1 device build"),
    Case(major: 27, minor: 3, patch: 1, build: "24C999", expect: false, name: "27.3.1 wrong build"),
    Case(major: 27, minor: 0, patch: 0, build: "24A5390f", expect: true, name: "27.0 beta4"),
    Case(major: 27, minor: 3, patch: 0, build: "24C101", expect: false, name: "27.3.0 rejected"),
]

var failed = 0
for c in cases {
    let got = ExploitSupportPolicy.isSupported(major: c.major, minor: c.minor, patch: c.patch, build: c.build)
    if got != c.expect {
        fputs("FAIL \(c.name): expected \(c.expect) got \(got)\n", stderr)
        failed += 1
    } else {
        print("OK \(c.name)")
    }
}
if failed > 0 {
    exit(1)
}
print("verify_support_policy: all \(cases.count) cases passed")