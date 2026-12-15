import Foundation

@objc public protocol SightlineHelperXPC {
    func helperVersion(withReply reply: @escaping (String) -> Void)
    func wake(macAddress: String, reply: @escaping (Bool, String?) -> Void)
    func unlock(challenge: Data, signature: Data, reply: @escaping (Bool, String?) -> Void)
    func enterCredential(_ credential: Data, reply: @escaping (Bool, String?) -> Void)
    func approveUnlock(ttlSeconds: Double, reply: @escaping (Bool, String?) -> Void)
    func lock(reply: @escaping (Bool) -> Void)
}
