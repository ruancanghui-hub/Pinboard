import AppKit

@main
struct PinboardApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        let host = AppHost()
        application.delegate = host
        withExtendedLifetime(host) { application.run() }
    }
}
