import Foundation
import Observation

/// Ce que renvoie le lanceur du PC (`server/lanceur/lanceur.py`).
struct LauncherState: Decodable, Equatable {
    /// `lance` ou `arrete`.
    let serveur: String
    /// La fin du journal d'un serveur qui s'est arrêté seul.
    let erreur: String?

    var isRunning: Bool { serveur == "lance" }
}

/// Allumer le serveur à la demande (#123). Le serveur ne démarre jamais tout seul :
/// le PC sert aussi à autre chose.
///
/// - Le **réveil**, sur le NAS (`server/reveil`), envoie le paquet Wake-on-LAN. L'iPhone
///   ne peut pas : le paquet ne traverse pas Tailscale, et iOS bloque la diffusion.
/// - Le **lanceur**, sur le PC (`server/lanceur`), tourne dès que Windows démarre, sans
///   rien charger. `tailscale serve` le sert sous `/lanceur`, à l'adresse du serveur.
enum ServerPower {

    static let defaultNASPort = 8765

    static func launcherURL(base: URL) -> URL {
        base.appending(path: "lanceur")
    }

    /// L'adresse du réveil. Le NAS se joint par son adresse Tailscale, en HTTP simple
    /// (`NSAllowsLocalNetworking`) : `100.64.0.2` devient `http://100.64.0.2:8765`.
    static func nasURL(from input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }
        if components.port == nil && scheme == "http" { components.port = defaultNASPort }
        return components.url
    }
}

/// Les étapes de « Allumer le serveur », pour les Réglages.
@Observable
@MainActor
final class ServerStarter {

    enum Phase: Equatable {
        case idle
        case contacting
        case waking
        case waitingForPC
        case starting
        case waitingForServer
        case stopping
        case failed(String)

        var label: String? {
            switch self {
            case .idle, .failed: nil
            case .contacting: "Contact du PC…"
            case .waking: "Réveil du PC…"
            case .waitingForPC: "Démarrage du PC…"
            case .starting: "Lancement du serveur…"
            case .waitingForServer: "Chargement des modèles…"
            case .stopping: "Arrêt du serveur…"
            }
        }
    }

    private(set) var phase: Phase = .idle
    private let session: URLSession
    private let pollInterval: Duration
    private let pcTimeout: Duration
    private let serverTimeout: Duration

    /// Windows démarre en une minute ou deux ; le serveur charge ses modèles en vingt
    /// secondes, plus au premier lancement.
    init(session: URLSession = .shared, pollInterval: Duration = .seconds(3),
         pcTimeout: Duration = .seconds(240), serverTimeout: Duration = .seconds(240)) {
        self.session = session
        self.pollInterval = pollInterval
        self.pcTimeout = pcTimeout
        self.serverTimeout = serverTimeout
    }

    var isBusy: Bool {
        switch phase {
        case .idle, .failed: false
        default: true
        }
    }

    /// Ce que dit le lanceur, ou pourquoi il ne dit rien.
    private enum Reach {
        case launcher(LauncherState)
        /// `tailscale serve` répond 502 : Windows est là, le lanceur pas (encore).
        case pcWithoutLauncher
        case unreachable
    }

    func start(serverAddress: String, nasAddress: String, status: ServerStatus) async {
        guard !isBusy else { return }
        guard let base = HomeServer.baseURL(from: serverAddress) else {
            return phase = .failed("Adresse du serveur invalide")
        }
        let launcher = ServerPower.launcherURL(base: base)
        phase = .contacting
        var state: LauncherState
        switch await reach(launcher) {
        case .launcher(let found):
            state = found
        case .pcWithoutLauncher:
            phase = .waitingForPC
            guard let found = await waitForLauncher(launcher, wakeAgain: nil) else {
                return phase = .failed("Le PC est allumé, mais le lanceur ne répond pas : la tâche planifiée tourne-t-elle ?")
            }
            state = found
        case .unreachable:
            guard let nas = ServerPower.nasURL(from: nasAddress) else {
                return phase = .failed("Le PC ne répond pas, et aucun NAS n'est réglé pour le réveiller")
            }
            phase = .waking
            if let error = await wake(nas) { return phase = .failed(error) }
            phase = .waitingForPC
            guard let found = await waitForLauncher(launcher, wakeAgain: nas) else {
                return phase = .failed("Le PC ne s'est pas réveillé : le Wake-on-LAN est-il activé ?")
            }
            state = found
        }
        if !state.isRunning {
            phase = .starting
            do {
                state = try await HomeServer.post("demarrer", base: launcher, body: Data(), contentType: "application/json",
                                                  timeout: 10, session: session, as: LauncherState.self)
            } catch {
                return phase = .failed(error.localizedDescription)
            }
            guard state.isRunning else {
                return phase = .failed(state.erreur ?? "Le serveur n'a pas démarré")
            }
        }
        phase = .waitingForServer
        let clock = ContinuousClock()
        let deadline = clock.now + serverTimeout
        var round = 0
        while clock.now < deadline {
            await status.check(address: serverAddress)
            if status.isOnline { return phase = .idle }
            round += 1
            // Un serveur qui tombe au chargement (clé manquante, CUDA) : inutile d'attendre.
            if round.isMultiple(of: 3), case .launcher(let current) = await reach(launcher), !current.isRunning {
                return phase = .failed(current.erreur ?? "Le serveur s'est arrêté")
            }
            guard (try? await Task.sleep(for: pollInterval)) != nil else { return phase = .idle }
        }
        phase = .failed("Le serveur ne répond toujours pas après quatre minutes")
    }

    func stop(serverAddress: String, status: ServerStatus) async {
        guard !isBusy, let base = HomeServer.baseURL(from: serverAddress) else { return }
        phase = .stopping
        do {
            _ = try await HomeServer.post("arreter", base: ServerPower.launcherURL(base: base), body: Data(),
                                          contentType: "application/json", timeout: 30, session: session,
                                          as: LauncherState.self)
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
        await status.check(address: serverAddress)
    }

    private func reach(_ launcher: URL) async -> Reach {
        let request = URLRequest(url: launcher.appending(path: "etat"), timeoutInterval: 5)
        guard let (data, response) = try? await session.data(for: request) else { return .unreachable }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 200, let state = try? JSONDecoder().decode(LauncherState.self, from: data) {
            return .launcher(state)
        }
        return code == 502 ? .pcWithoutLauncher : .unreachable
    }

    /// Nil si tout va bien, sinon ce qu'il faut afficher.
    private func wake(_ nas: URL) async -> String? {
        struct Sent: Decodable { let envoye: Bool }
        do {
            _ = try await HomeServer.post("reveiller", base: nas, body: Data(), contentType: "application/json",
                                          timeout: 8, session: session, as: Sent.self)
            return nil
        } catch ServerError.network(let reason) {
            return "NAS injoignable : \(reason)"
        } catch {
            return error.localizedDescription
        }
    }

    /// Attend que le lanceur réponde. Le paquet magique est de l'UDP : il est renvoyé
    /// une fois par minute tant que le PC dort.
    private func waitForLauncher(_ launcher: URL, wakeAgain nas: URL?) async -> LauncherState? {
        let clock = ContinuousClock()
        let start = clock.now
        var lastWake = start
        while clock.now - start < pcTimeout {
            guard (try? await Task.sleep(for: pollInterval)) != nil else { return nil }
            switch await reach(launcher) {
            case .launcher(let state):
                return state
            case .pcWithoutLauncher:
                continue
            case .unreachable:
                if let nas, clock.now - lastWake >= .seconds(60) {
                    lastWake = clock.now
                    _ = await wake(nas)
                }
            }
        }
        return nil
    }
}
