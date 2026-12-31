import BastionKit
import CoreGraphics
import Foundation
import Network
import Observation

/// Opening the sheet does no network work. Each tap on Connect owns a fresh
/// socket, and no callback from it can take over a later visit.
@MainActor @Observable
final class PhoneScreenSession {
    private(set) var image: CGImage?
    private(set) var problem: String?
    private var socket: NWConnection?
    private var reader: Task<Void, Never>?
    private var timeout: Task<Void, Never>?

    var started: Bool { socket != nil }

    func connect(to address: String, password: String) {
        guard !started, VNC.accepts(password) else { return }
        // Bind to the phone's tailnet address. A cellular interface can have
        // an address in the very same range when the VPN goes away.
        guard let ip = TailnetCheck.address(address), TailnetCheck.isTailnet(ip),
              let local = TailnetCheck.interfaces().first(where: {
                  $0.address.count == ip.count && TailnetCheck.hasTailnetAddress(in: [$0])
              }), let source = TailnetCheck.canonical(local.address) else {
            problem = "Connect this iPhone to Tailscale and try again."
            return
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.requiredLocalEndpoint = .hostPort(host: .init(source), port: .any)
        let connection = NWConnection(host: .init(address), port: 5900, using: parameters)
        let stream = VNCStream(connection: connection)
        socket = connection
        problem = nil
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            switch state {
            case .failed(let error), .waiting(let error):
                Task { @MainActor in
                    if let connection { self?.failed(connection, error) }
                }
            default: break
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        waitForImage(from: connection)
        reader = Task { [weak self] in
            do {
                let display = try await stream.open(password: password)
                self?.watch(stream, display: display)
            } catch {
                self?.failed(connection, error)
            }
        }
    }

    private func waitForImage(from connection: NWConnection) {
        guard socket === connection else { return }
        // Old coordinates are invalid as soon as the Mac changes resolution.
        image = nil
        guard timeout == nil else { return }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Limits.handshakeTimeout)) }
            catch { return }
            guard !Task.isCancelled, let self, socket === connection, image == nil else { return }
            stop()
            problem = "The Mac didn’t answer. Check Tailscale and Screen Sharing, then try again."
        }
    }

    private func watch(_ stream: VNCStream, display: VNCDisplay) {
        guard socket === stream.connection else { return }
        reader = Task { [weak self] in
            do {
                try await stream.watch(display, onResize: { [weak self] in
                    await self?.waitForImage(from: stream.connection)
                }) { [weak self] image in
                    await self?.show(image, from: stream.connection)
                }
            } catch {
                self?.failed(stream.connection, error)
            }
        }
    }

    private func show(_ image: CGImage, from connection: NWConnection) {
        guard socket === connection else { return }
        if timeout != nil {
            timeout?.cancel()
            timeout = nil
        }
        self.image = image
    }

    func input(_ data: Data) {
        guard let connection = socket, image != nil, !data.isEmpty else { return }
        connection.send(content: data, completion: .contentProcessed { [weak self, weak connection] error in
            if let error {
                Task { @MainActor in
                    if let connection { self?.failed(connection, error) }
                }
            }
        })
    }

    private func failed(_ connection: NWConnection, _ error: Error) {
        guard socket === connection else { return }
        stop()
        if error is VNC.Failure {
            problem = error.localizedDescription
        } else {
            problem = "Check Tailscale and Screen Sharing on the Mac. \(error.localizedDescription)"
        }
    }

    func stop() {
        timeout?.cancel()
        timeout = nil
        reader?.cancel()
        reader = nil
        socket?.cancel()
        socket = nil
        image = nil
    }
}
