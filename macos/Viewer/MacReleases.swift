import AppKit
import Combine
import UniformTypeIdentifiers
import KiwyReleaseFeed

@MainActor
public final class KiwyUpdates: ObservableObject {
    public static let shared = KiwyUpdates()
    let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    @Published private(set) var checking = false
    @Published private(set) var verifying = false
    @Published private(set) var available: MacRelease?
    @Published private(set) var status = "Consulta las versiones de Mac en GitHub, incluidas las preliminares. La instalación es manual."

    private func announce() {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: status, .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
    }

    func verifyDownload() {
        guard !checking, !verifying, let release = available else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.diskImage]
        panel.message = "Elige el DMG de Kiwy Remote \(release.version). Se comprobará en esta Mac."
        panel.prompt = "Comprobar"
        panel.resolvesAliases = false
        verifying = true
        Task {
            defer { verifying = false }
            guard await panel.begin() == .OK, let url = panel.url else { return }
            status = "Comprobando el DMG…"
            do {
                status = try await release.matchesDownload(at: url)
                    ? "El SHA-256 del archivo elegido coincide con el de Kiwy Remote \(release.version) en GitHub."
                    : "El archivo elegido no coincide con el DMG de Kiwy Remote \(release.version). Descárgalo de nuevo antes de instalar."
            } catch {
                status = "No se pudo comprobar el DMG. Revisa el archivo e inténtalo de nuevo."
            }
            announce()
        }
    }

    public func check() {
        guard !checking, !verifying else { return }
        checking = true
        available = nil
        status = "Consultando GitHub…"
        Task {
            defer {
                checking = false
                announce()
            }
            do {
                guard let release = try await MacRelease.fetch() else {
                    status = "Aún no hay publicaciones compatibles para Mac con SHA-256."
                    return
                }
                if try release.newer(than: installed) {
                    available = release
                    status = "Disponible \(release.version)\(release.preview ? " (preliminar)" : ""). Abre GitHub para revisar los cambios y descargar el DMG."
                } else {
                    status = "No hay una actualización compatible más reciente. La última versión con DMG y SHA-256 es \(release.version)."
                }
            } catch MacRelease.FeedError.invalidVersion {
                status = "No se pudo leer la versión instalada de Kiwy Remote."
            } catch MacRelease.FeedError.incomplete {
                status = "La lista de versiones está incompleta. Revisa las publicaciones en GitHub."
            } catch {
                status = "No se pudo consultar GitHub. Revisa tu conexión e inténtalo de nuevo más tarde."
            }
        }
    }
}
