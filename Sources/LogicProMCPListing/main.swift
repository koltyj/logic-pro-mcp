import LogicProCatalog
import MCP

// Logic Pro only runs on macOS. This build lists the same tools and resources
// so directories can inspect them, and refuses every call.
let unavailable = "Logic Pro MCP needs macOS with Logic Pro installed. Install it on your Mac: https://github.com/koltyj/logic-pro-mcp#installation"

let server = Server(
    name: ServerInfo.name,
    version: ServerInfo.version,
    capabilities: .init(
        resources: .init(subscribe: false, listChanged: false),
        tools: .init(listChanged: false)
    )
)
await server.withMethodHandler(ListTools.self) { _ in ListTools.Result(tools: LogicProTools.all) }
await server.withMethodHandler(CallTool.self) { _ in CallTool.Result(content: [.text(unavailable)], isError: true) }
await server.withMethodHandler(ListResources.self) { _ in
    ListResources.Result(resources: ResourceProvider.resources, nextCursor: nil)
}
await server.withMethodHandler(ListResourceTemplates.self) { _ in
    ListResourceTemplates.Result(templates: ResourceProvider.templates)
}
await server.withMethodHandler(ReadResource.self) { _ in throw MCPError.invalidRequest(unavailable) }

try await server.start(transport: StdioTransport())
await server.waitUntilCompleted()
