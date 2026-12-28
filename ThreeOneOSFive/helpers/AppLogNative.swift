import Foundation

/// Native Terminus / kexploit hooks call this so lines land in the in-app log.
enum AppLogNative {
    static func register() {
        // Registration marker for debugging; callback is @_cdecl below.
    }
}

@_cdecl("kns_app_log_cstring")
func kns_app_log_cstring(_ ptr: UnsafePointer<CChar>?) {
    guard let ptr else { return }
    let text = String(cString: ptr).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    log(text)
}