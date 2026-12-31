import BastionKit
import CryptoKit
import Foundation
import Security

/// An optional deployment-specific introduction. Saved Macs only ever use their own pinned connection.
struct PhoneHomeIssuer: Sendable {
    enum Failure: Error { case refused, invalid }
    var invite: @Sendable () async throws -> PairLink
    var confirm: @Sendable (_ host: String, _ deviceID: String) async throws -> Void

    static var configured: Self? {
        guard let config = Bundle.main.object(forInfoDictionaryKey: "BastionHome") as? [String: String],
              let endpoint = config["Endpoint"], let target = PairingAddress.split(endpoint),
              let hash = config["CertificateSHA256"], let pin = KeyProofs.bytes(hex: hash),
              pin.count == SHA256.byteCount else { return nil }
        return Self(invite: {
            guard let ip = await PairingAddress.resolve(target.host, allowLoopback: false, ipv4Only: true) else {
                throw URLError(.cannotFindHost)
            }
            try Task.checkCancellation()
            let data = try await request(ip, port: target.port, pin: pin, deviceID: nil)
            return try invitation(data, from: ip)
        }, confirm: { ip, deviceID in
            guard KeyProofs.isValidID(deviceID) else { throw Failure.invalid }
            _ = try await request(ip, port: target.port, pin: pin, deviceID: deviceID)
        })
    }

    static func invitation(_ data: Data, from address: String) throws -> PairLink {
        guard data.count <= Limits.pairLinkMaxBytes, let text = String(data: data, encoding: .utf8),
              let url = URL(string: text, encodingInvalidCharacters: false),
              case .link(let link) = PairLink.parse(url, allowLoopback: false),
              link.host == address, link.port == Limits.portStable else { throw Failure.invalid }
        return link
    }

    static func request(_ ip: String, port: Int, pin: Data, deviceID: String?) async throws -> Data {
        guard let address = TailnetCheck.address(ip), address.count == 4, TailnetCheck.isTailnet(address),
              TailnetCheck.canonical(address) == ip, TailnetCheck.hasTailnetAddress(),
              let url = URL(string: "https://\(ip):\(port)/v1/\(deviceID == nil ? "invite" : "confirm")") else {
            throw URLError(.notConnectedToInternet)
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = Limits.handshakeTimeout
        let session = URLSession(configuration: config, delegate: HomeCertificate(pin: pin), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-bastion-device", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((deviceID ?? "iPhone").utf8)
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw Failure.invalid }
        guard http.statusCode == 200 else {
            if http.statusCode == 403 { throw Failure.refused }
            throw URLError(.cannotConnectToHost)
        }
        var body = Data()
        for try await byte in bytes {
            guard body.count < Limits.pairLinkMaxBytes else { throw Failure.invalid }
            body.append(byte)
        }
        return body
    }
}

private final class HomeCertificate: NSObject, URLSessionTaskDelegate {
    let pin: Data
    init(pin: Data) { self.pin = pin }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)) == pin,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else { return (.cancelAuthenticationChallenge, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
