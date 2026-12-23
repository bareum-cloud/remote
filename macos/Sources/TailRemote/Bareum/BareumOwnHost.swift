import Darwin
import Foundation
import SystemConfiguration

// 다른 이름이 이 Mac 의 IP 를 가리키게 만든 웹 페이지가 LAN 입구를 쓰지 못하게 한다.
enum BareumOwnHost {
    static func matches(_ authority: String, tailnetURL: String?,
                        addresses: () -> Set<String> = { interfaceAddresses() },
                        names: () -> [String] = { localNames() }) -> Bool {
        let host = normalized(DirectNetwork.stripPort(authority))
        guard !host.isEmpty else { return false }
        if addresses().contains(host) { return true }
        var own = Set(names().map(normalized))
        if let tailnet = tailnetURL.flatMap({ URL(string: $0)?.host }).map(normalized) {
            own.insert(tailnet)
            own.insert(tailnet.components(separatedBy: ".")[0])
        }
        return own.contains(host)
    }

    private static func normalized(_ name: String) -> String {
        var host = DirectNetwork.normalizeMappedIPv4(name).lowercased()
        if let zone = host.firstIndex(of: "%") { host = String(host[..<zone]) }
        if host.hasSuffix(".") { host.removeLast() }
        return host
    }

    static func interfaceAddresses() -> Set<String> {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0 else { return [] }
        defer { freeifaddrs(pointer) }
        var result = Set<String>()
        var cursor = pointer
        while let current = cursor {
            cursor = current.pointee.ifa_next
            guard let address = current.pointee.ifa_addr,
                  [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            result.insert(normalized(String(cString: buffer)))
        }
        return result
    }

    static func localNames() -> [String] {
        var names = ["localhost"]
        if let name = SCDynamicStoreCopyLocalHostName(nil) as String? { names += [name, name + ".local"] }
        var buffer = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        if gethostname(&buffer, buffer.count - 1) == 0 { names.append(String(cString: buffer)) }
        return names.filter { !$0.isEmpty }
    }
}
