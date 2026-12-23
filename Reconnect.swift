import Foundation

/// A session-only match. IP addresses, debugging ports and model names can be
/// reused. Only resume after the authorized transport returns the same device ID.
struct ResumeTarget: Sendable {
    let property: String
    let value: String
    let service: String?
    let endpoint: Endpoint?

    static func read(_ property: String, from phone: Phone, using bridge: Bridge) async -> String? {
        let reply = await bridge.command(["-s", phone.id, "shell", "getprop", property], timeout: 3)
        let value = reply.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard reply.success, (4...160).contains(value.count),
              !["unknown", "null", "none", "0123456789abcdef"].contains(value.lowercased()),
              value.contains(where: { $0 != "0" }),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) })
        else { return nil }
        return value
    }

    static func identify(_ phone: Phone, services: [Service], using bridge: Bridge) async -> Self? {
        let endpoint = phone.endpoint(in: services)
        let service = Endpoint(phone.id) == nil ? phone.service :
            services.first { !$0.pairing && $0.target == endpoint }?.name
        for property in ["ro.serialno", "persist.adb.wifi.guid"] {
            if let value = await read(property, from:phone, using:bridge) {
                return Self(property:property, value:value, service:service, endpoint:endpoint)
            }
        }
        return nil
    }

    private func matches(_ name: String) -> Bool {
        name == service || name == value || name == "adb-" + value || name.hasPrefix("adb-" + value + "-")
    }

    func verifiedPhone(using bridge: Bridge, services: [Service]) async -> Phone? {
        let reply = await bridge.command(["devices", "-l"], timeout: 3)
        guard reply.success, !Task.isCancelled else { return nil }
        let phones = Phone.parse(reply.output, services:services)
        for phone in phones {
            let address = phone.endpoint(in:services)
            let knownEndpoint = address != nil && (address == endpoint || services.contains {
                !$0.pairing && $0.target == address && matches($0.name)
            })
            guard matches(phone.service) || knownEndpoint else { continue }
            guard !Task.isCancelled else { return nil }
            if await Self.read(property, from:phone, using:bridge) == value { return phone }
        }
        return nil
    }

    func attempt(using bridge: Bridge, nearby: [Service], attempt: Int) async -> Phone? {
        let discovery = await bridge.command(["mdns", "services"], timeout: 3)
        guard !Task.isCancelled else { return nil }
        let services = nearby + Service.parse(discovery.output)
        if let phone = await verifiedPhone(using:bridge, services:services) { return phone }
        var addresses: [Endpoint] = []
        for item in services where !item.pairing && matches(item.name) && !addresses.contains(item.target) {
            addresses.append(item.target)
        }
        // Discovery can be blocked on some networks. Only retry the original
        // endpoint if it's not currently advertised for a different device.
        if addresses.isEmpty, let endpoint, !services.contains(where: { $0.target == endpoint }) {
            addresses = [endpoint]
        }
        guard !addresses.isEmpty, !Task.isCancelled else { return nil }
        let address = addresses[attempt % addresses.count]
        let reply = await bridge.command(["connect", address.address], timeout: 5)
        guard reply.connected, !Task.isCancelled else { return nil }
        return await verifiedPhone(using:bridge, services:services)
    }
}

extension Recording {
    /// A new part never inherits the first save panel's permission to replace a file.
    static func nextPart(of first: URL, startingAt number: Int) throws -> (Recording, Int) {
        let base = first.deletingPathExtension()
        for index in number..<(number + 10000) {
            let name = base.lastPathComponent + String(format:" - Part %02d.mp4", index)
            let url = base.deletingLastPathComponent().appendingPathComponent(name)
            if FileManager.default.fileExists(atPath:url.path) { continue }
            let plan = try Recording(destination:url, allowReplacement:false)
            return (plan,index)
        }
        throw Failure.changedDestination
    }
}
