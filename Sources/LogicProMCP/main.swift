import ApplicationServices
import Foundation

// Handle --check-permissions flag
if CommandLine.arguments.contains("--check-permissions") {
    let status = PermissionChecker.check()
    FileHandle.standardError.write(Data((status.summary + "\n").utf8))
    if status.allGranted {
        exit(0)
    } else {
        exit(1)
    }
}

// Handle --dump-transport flag: print the resolved transport bar's AX tree (diagnostics)
if CommandLine.arguments.contains("--dump-transport") {
    func dump(_ element: AXUIElement, _ depth: Int) {
        guard depth <= AXLogicProElements.transportSearchDepth else { return }
        let role = AXHelpers.getRole(element) ?? "?"
        let value = AXHelpers.getValue(element).map { "\($0)" } ?? "-"
        let line = String(repeating: "  ", count: depth)
            + "\(role) desc=\(AXHelpers.getDescription(element) ?? "-") title=\(AXHelpers.getTitle(element) ?? "-") id=\(AXHelpers.getIdentifier(element) ?? "-") value=\(value)"
        print(line)
        for child in AXHelpers.getChildren(element) { dump(child, depth + 1) }
    }
    if let bar = AXLogicProElements.getTransportBar() {
        dump(bar, 0)
        exit(0)
    }
    FileHandle.standardError.write(Data("Transport bar not found\n".utf8))
    exit(1)
}

// Start the MCP server
let server = LogicProServer()
do {
    try await server.start()
} catch {
    Log.error("Server failed: \(error)", subsystem: "main")
    exit(1)
}
