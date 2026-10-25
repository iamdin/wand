import Foundation
import Security
import XPC

/// Live HCI packets from bluetoothd's packet-logger service (`com.apple.bluetooth.BTPacketLogger`).
/// Protocol (from PacketLogger's PacketDecoder framework): send an empty dictionary; if the reply
/// says `RequiresAuth`, send `{"Authentication": AuthorizationExternalForm}` for the right
/// `com.apple.PacketLogger.HCI`. bluetoothd then pushes `{"packet": <one .pklg record>}` messages.
/// As root the right is granted without any prompt (the rule allows root).
final class HCIStream {
    enum Event {
        case started
        case packet(Data)
        case failed(String)
    }

    private static let serviceName = "com.apple.bluetooth.BTPacketLogger"
    private static let rightName = "com.apple.PacketLogger.HCI"

    private let queue: DispatchQueue
    private let handler: (Event) -> Void
    private var connection: xpc_connection_t?

    init(queue: DispatchQueue, handler: @escaping (Event) -> Void) {
        self.queue = queue
        self.handler = handler
    }

    func start() {
        let connection = xpc_connection_create_mach_service(Self.serviceName, queue,
                                                            UInt64(XPC_CONNECTION_MACH_SERVICE_PRIVILEGED))
        self.connection = connection
        xpc_connection_set_event_handler(connection) { [weak self] message in self?.receive(message) }
        xpc_connection_resume(connection)
        xpc_connection_send_message_with_reply(connection, xpc_dictionary_create(nil, nil, 0), queue) { [weak self] reply in
            self?.handleStartReply(reply)
        }
    }

    func stop() {
        if let connection { xpc_connection_cancel(connection) }
        connection = nil
    }

    private func handleStartReply(_ reply: xpc_object_t) {
        guard xpc_get_type(reply) == XPC_TYPE_DICTIONARY else {
            handler(.failed("start reply: " + String(cString: xpc_copy_description(reply))))
            return
        }
        if xpc_dictionary_get_bool(reply, "RequiresAuth") {
            guard let token = Self.authorizationToken() else {
                handler(.failed("authorization for \(Self.rightName) failed"))
                return
            }
            let message = xpc_dictionary_create(nil, nil, 0)
            token.withUnsafeBytes { xpc_dictionary_set_data(message, "Authentication", $0.baseAddress!, token.count) }
            if let connection { xpc_connection_send_message(connection, message) }
        }
        handler(.started)
    }

    private func receive(_ message: xpc_object_t) {
        if xpc_get_type(message) == XPC_TYPE_DICTIONARY {
            var length = 0
            if let bytes = xpc_dictionary_get_data(message, "packet", &length) {
                handler(.packet(Data(bytes: bytes, count: length)))
            }
        } else if message === XPC_ERROR_CONNECTION_INVALID || message === XPC_ERROR_CONNECTION_INTERRUPTED {
            handler(.failed(String(cString: xpc_copy_description(message))))
        }
    }

    private static func authorizationToken() -> Data? {
        var ref: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &ref) == errAuthorizationSuccess, let ref else { return nil }
        var status: OSStatus = errAuthorizationDenied
        rightName.withCString { name in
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
