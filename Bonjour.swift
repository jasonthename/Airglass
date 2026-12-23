import Foundation
import Darwin

// adb's built-in mDNS browser may miss services that macOS can resolve.
@MainActor
final class Bonjour: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    private var browsers: [NetServiceBrowser] = []
    private var pending: [String: NetService] = [:]
    private var resolved: [String: Service] = [:]
    private var failed = Set<ObjectIdentifier>()
    var services: [Service] { Array(resolved.values) }
    var unavailable: Bool { !failed.isEmpty }

    func start() {
        guard browsers.isEmpty else { return }
        for type in ["_adb-tls-pairing._tcp.", "_adb-tls-connect._tcp."] {
            let browser = NetServiceBrowser()
            browsers.append(browser)
            browser.delegate = self
            browser.searchForServices(ofType: type, inDomain: "local.")
        }
    }
    func stop() {
        for browser in browsers { browser.stop() }
        for service in pending.values { service.delegate = nil; service.stop() }
        browsers.removeAll()
        pending.removeAll()
        resolved.removeAll()
        failed.removeAll()
    }
    private func key(_ service: NetService) -> String { service.name + "." + service.type }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String : NSNumber]) {
        failed.insert(ObjectIdentifier(browser))
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        let id = key(service)
        pending[id]?.stop()
        pending[id] = service
        resolved[id] = nil
        service.delegate = self
        service.resolve(withTimeout: 6)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        let id = key(service)
        pending.removeValue(forKey: id)?.stop()
        resolved[id] = nil
    }
    func netService(_ sender: NetService, didNotResolve errorDict: [String : NSNumber]) {
        let id = key(sender)
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { [weak self, weak sender] in
            guard let self, let sender, pending[id] === sender else { return }
            sender.resolve(withTimeout: 6)
        }
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        let id = key(sender)
        guard pending[id] === sender else { return }
        let addresses = (sender.addresses ?? []).compactMap { Self.endpoint($0, port: sender.port) }
        guard let target = addresses.first(where: { !$0.host.contains(":") }) ?? addresses.first else { return }
        resolved[id] = Service(name:sender.name, pairing:sender.type.hasPrefix("_adb-tls-pairing."), target:target)
    }
    static func endpoint(_ data: Data, port: Int) -> Endpoint? {
        guard data.count >= MemoryLayout<sockaddr>.size else { return nil }
        return data.withUnsafeBytes { bytes in
            let addr = bytes.baseAddress!.assumingMemoryBound(to:sockaddr.self)
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { return nil }
            var host = [CChar](repeating:0, count:Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(bytes.count), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            let ip = String(cString:host)
            return Endpoint(family == AF_INET6 ? "[\(ip)]:\(port)" : "\(ip):\(port)")
        }
    }
}
