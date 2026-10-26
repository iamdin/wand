import Foundation
import Security
import XPC

// This seam lets recovery tests drive failures without connecting to bluetoothd or requesting rights.
protocol HCIPacketConnection: AnyObject {
    func start(_ receive: @escaping (HCIPacketEvent) -> Void)
    func cancel()
}

enum HCIPacketEvent {
    case packet(Data)
    case failed(String)
}

/// Live HCI from bluetoothd. Start, stop and callbacks use the supplied serial queue.
/// Only reports started after data arrives; failures rebuild the connection with 1...30s backoff.
public final class HCIStream {
    public enum Event {
        case started
        case packet(Data)
        case failed(String)
    }

    private let queue: DispatchQueue
    private let handler: (Event) -> Void
    private let makeConnection: () -> HCIPacketConnection
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private var connection: HCIPacketConnection?
    private var running = false
    private var generation = 0
    private var receivedPacket = false
    private var retryDelay: TimeInterval = 1

    public convenience init(queue: DispatchQueue, handler: @escaping (Event) -> Void) {
        self.init(queue: queue, makeConnection: { XPCPacketConnection(queue: queue) },
                  schedule: { delay, work in queue.asyncAfter(deadline: .now() + delay, execute: work) },
                  handler: handler)
    }

    init(queue: DispatchQueue, makeConnection: @escaping () -> HCIPacketConnection,
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void,
         handler: @escaping (Event) -> Void) {
        self.queue = queue
        self.makeConnection = makeConnection
        self.schedule = schedule
        self.handler = handler
    }

    deinit { connection?.cancel() }

    public func start() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !running else { return }
        running = true
        retryDelay = 1
        connect()
    }

    public func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        running = false
        discardConnection()
    }

    private func discardConnection() {
        generation += 1
        let old = connection
        connection = nil
        receivedPacket = false
        old?.cancel()
    }

    private func connect() {
        generation += 1
        let attempt = generation
        let connection = makeConnection()
        self.connection = connection
        connection.start { [weak self] event in
            guard let self else { return }
            dispatchPrecondition(condition: .onQueue(self.queue))
            guard self.running, self.generation == attempt else { return }
            switch event {
            case .packet(let data):
                guard !data.isEmpty else { return }
                if !self.receivedPacket {
                    self.receivedPacket = true
                    self.retryDelay = 1
                    self.handler(.started)
                }
                guard self.running, self.generation == attempt else { return }
                self.handler(.packet(data))
            case .failed(let reason):
                self.failed(reason)
            }
        }
        // No reply, rejected auth, or a silent service must not leave startup stuck forever.
        schedule(10) { [weak self] in
            guard let self, self.running, self.generation == attempt, !self.receivedPacket else { return }
            self.failed("no HCI data within 10 seconds")
        }
    }

    private func failed(_ reason: String) {
        discardConnection()
        let attempt = generation
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, 30)
        handler(.failed(reason))
        schedule(delay) { [weak self] in
            guard let self, self.running, self.generation == attempt else { return }
            self.connect()
        }
    }
}

private final class XPCPacketConnection: HCIPacketConnection {
    private static let rightName = "com.apple.PacketLogger.HCI"
    private let queue: DispatchQueue
    private var connection: xpc_connection_t?
    private var authorization: AuthorizationRef?

    init(queue: DispatchQueue) { self.queue = queue }
    deinit { cancel() }

    func start(_ receive: @escaping (HCIPacketEvent) -> Void) {
        let connection = xpc_connection_create_mach_service(
            "com.apple.bluetooth.BTPacketLogger", queue, UInt64(XPC_CONNECTION_MACH_SERVICE_PRIVILEGED))
        self.connection = connection
        xpc_connection_set_event_handler(connection) { [weak self] message in
            guard let self, self.connection != nil else { return }
            if xpc_get_type(message) == XPC_TYPE_DICTIONARY {
                var length = 0
                if let bytes = xpc_dictionary_get_data(message, "packet", &length) {
                    guard length > 0, length <= 1_048_580 else {
                        receive(.failed("invalid HCI record size"))
                        return
                    }
                    receive(.packet(Data(bytes: bytes, count: length)))
                }
            } else {
                // Includes both interruption (needs re-subscription) and invalidation.
                receive(.failed("HCI connection interrupted or invalid"))
            }
        }
        xpc_connection_resume(connection)
        xpc_connection_send_message_with_reply(connection, xpc_dictionary_create(nil, nil, 0), queue) { [weak self] reply in
            guard let self, let connection = self.connection else { return }
            guard xpc_get_type(reply) == XPC_TYPE_DICTIONARY else {
                receive(.failed("HCI start reply failed"))
                return
            }
            if xpc_dictionary_get_bool(reply, "RequiresAuth") {
                guard let token = self.authorizationToken() else {
                    receive(.failed("authorization for \(Self.rightName) failed"))
                    return
                }
                let message = xpc_dictionary_create(nil, nil, 0)
                token.withUnsafeBytes {
                    xpc_dictionary_set_data(message, "Authentication", $0.baseAddress!, token.count)
                }
                xpc_connection_send_message(connection, message)
            }
        }
    }

    func cancel() {
        if let connection { xpc_connection_cancel(connection) }
        connection = nil
        if let authorization { AuthorizationFree(authorization, []) }
        authorization = nil
    }

    private func authorizationToken() -> Data? {
        var ref: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &ref) == errAuthorizationSuccess, let ref else { return nil }
        // Keep the authorization alive until cancellation, including the asynchronous handshake.
        authorization = ref
        var status: OSStatus = errAuthorizationDenied
        Self.rightName.withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            withUnsafeMutablePointer(to: &item) { pointer in
                var rights = AuthorizationRights(count: 1, items: pointer)
                status = AuthorizationCopyRights(ref, &rights, nil, [.extendRights, .preAuthorize], nil)
            }
        }
        guard status == errAuthorizationSuccess else { return nil }
        var external = AuthorizationExternalForm()
        guard AuthorizationMakeExternalForm(ref, &external) == errAuthorizationSuccess else { return nil }
        return withUnsafeBytes(of: &external) { Data($0) }
    }
}
