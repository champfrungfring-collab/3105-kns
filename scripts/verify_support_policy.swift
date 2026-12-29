#!/usr/bin/env swift
// CI smoke: must match ThreeOneOSFive/helpers/SupportPolicy.swift isSupported behavior.
import Foundation

enum ExploitSupportPolicy {
    static let verifiedIOS27Builds = ["24C5037i"]

    static func supportsKernelExploit(major: Int, minor: Int, patch: Int) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }
        if major == 17 { return minor <= 7 }
        if major == 18 { return minor < 7 || (minor == 7 && patch <= 1) }
        return false
    }

    static func supportsBadQuery(major: Int, minor: Int, patch: Int) -> Bool {
        guard major == 26, minor >= 0, patch >= 0 else { return false }
        return minor < 6 || (minor == 6 && patch <= 1)
    }

    static func supportsWorseQuery(major: Int, minor: Int, patch: Int, build: String? = nil) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }
        if major == 26 {
            return (minor == 6 && patch >= 2) || (minor == 7 && patch <= 2)
        }
        if major == 27 {
            if minor == 3 {
                if patch == 0, let build {
                    return verifiedIOS27Builds.contains(build)
                }
                if patch >= 1 { return true }
                return false
            }
            return minor < 2 || (minor == 2 && patch <= 1)
        }
        return false
    }

    static func supportsAirLift(major: Int, minor: Int, patch: Int) -> Bool {
        major == 18 && minor == 7 && (2...10).contains(patch)
    }

    static func supportsAirLiftFallback(major: Int, minor: Int, patch: Int) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }
        if major == 18 { return minor > 7 || (minor == 7 && patch > 10) }
        if major == 26 { return minor > 7 || (minor == 7 && patch >= 3) }
        return false
    }

    static func supportsLegacyContainer(major: Int, minor: Int, patch: Int) -> Bool {
        guard (major == 15 || major == 16), minor >= 0, patch >= 0 else { return false }
        return minor <= 7
    }

    static func isExperimental(major: Int, minor: Int) -> Bool { false }

    static func isSupported(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        if supportsLegacyContainer(major: major, minor: minor, patch: patch) { return true }
        if supportsKernelExploit(major: major, minor: minor, patch: patch) { return true }
        if supportsAirLift(major: major, minor: minor, patch: patch) { return true }
        if supportsBadQuery(major: major, minor: minor, patch: patch) { return true }
        if supportsWorseQuery(major: major, minor: minor, patch: patch, build: build) { return true }
        if supportsAirLiftFallback(major: major, minor: minor, patch: patch) { return true }
        return isExperimental(major: major, minor: minor)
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
    Case(major: 16, minor: 0, patch: 0, build: "X", expect: true, name: "16.0 legacy container"),
    Case(major: 17, minor: 7, patch: 0, build: "X", expect: true, name: "17.7 kernel"),
    Case(major: 18, minor: 7, patch: 1, build: "X", expect: true, name: "18.7.1 kernel"),
    Case(major: 18, minor: 7, patch: 5, build: "X", expect: true, name: "18.7.5 AirLift"),
    Case(major: 26, minor: 6, patch: 1, build: "X", expect: true, name: "26.6.1 bad_query"),
    Case(major: 26, minor: 6, patch: 2, build: "X", expect: true, name: "26.6.2 worse_query"),
    Case(major: 26, minor: 7, patch: 3, build: "X", expect: true, name: "26.7.3 AirLift fallback"),
    Case(major: 27, minor: 0, patch: 1, build: "24B123", expect: true, name: "27.0.1 worse_query"),
    Case(major: 27, minor: 3, patch: 1, build: "24C101", expect: true, name: "27.3.1 worse_query"),
    Case(major: 27, minor: 3, patch: 0, build: "24C101", expect: false, name: "27.3.0 wrong build"),
    Case(major: 27, minor: 3, patch: 0, build: "24C5037i", expect: true, name: "27.3.0 beta gated build"),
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
if failed > 0 { exit(1) }
print("verify_support_policy: all \(cases.count) cases passed")