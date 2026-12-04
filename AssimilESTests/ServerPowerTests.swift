import Foundation
import Testing
@testable import AssimilES

@Suite("Allumer le serveur : les adresses")
struct ServerPowerAddressTests {

    @Test("UpSnap : http et le port 8090 par défaut")
    func upSnapDefaults() {
        #expect(ServerPower.upSnapURL(from: " 100.64.0.2/ ")?.absoluteString == "http://100.64.0.2:8090")
        #expect(ServerPower.upSnapURL(from: "100.64.0.2:5000")?.absoluteString == "http://100.64.0.2:5000")
        #expect(ServerPower.upSnapURL(from: "https://nas.reseau.ts.net")?.absoluteString == "https://nas.reseau.ts.net")
        #expect(ServerPower.upSnapURL(from: "  ") == nil)
        #expect(ServerPower.upSnapURL(from: "ftp://nas") == nil)
    }

    @Test("Le lanceur vit sous /lanceur, à l'adresse du serveur")
    func launcherPath() {
        let base = HomeServer.baseURL(from: "pc.ts.net")!
        #expect(ServerPower.launcherURL(base: base).appending(path: "etat").absoluteString
                == "https://pc.ts.net/lanceur/etat")
    }
}

/// Un PC imaginaire : éteint, réveillable, avec son lanceur et son serveur.
private final class FakeHome: @unchecked Sendable {
    private let lock = NSLock()
    private var _awake: Bool
    private var _running = false
    private var _wakes = 0
    private var _starts = 0
    private var _stops = 0
    /// Ce que dit le lanceur après « démarrer » : nil, le serveur tourne.
    var startError: String?
    /// Le serveur tombe au chargement : le lanceur le constate.
    var crashesWhileLoading = false
    /// `tailscale serve` répond, mais le lanceur ne tourne pas.
    var launcherMissing = false
    /// Lancé à la main pendant l'attente : le serveur répond sans le lanceur.
    var manualServerAfter: Int?
    private var launcherPolls = 0
    /// Le serveur répond à /health après ce nombre d'interrogations.
    var healthAfter = 1
    private var healthPolls = 0

    init(awake: Bool) { _awake = awake }

    var wakes: Int { lock.withLock { _wakes } }
    var starts: Int { lock.withLock { _starts } }
    var stops: Int { lock.withLock { _stops } }

    /// Les appareils que le compte UpSnap voit.
    var devices = [("pc1", "PC fixe")]
    /// Seul l'administrateur se connecte (collection `_superusers`).
    var superuserOnly = false
    var canWake = true

    /// UpSnap : connexion, liste des appareils, réveil d'un appareil.
    func upSnap(_ request: URLRequest) throws -> (Int, Data) {
        try lock.withLock {
            let path = request.url!.path()
            if path.hasSuffix("auth-with-password") {
                let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String]
                guard body?["password"] == "secret",
                      !(superuserOnly && path.contains("/users/")) else { return (400, Data()) }
                return (200, Data(#"{"token":"jwt"}"#.utf8))
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer jwt" else { return (401, Data()) }
            if path == "/api/collections/devices/records" {
                let items = devices.map { #"{"id":"\#($0.0)","name":"\#($0.1)"}"# }.joined(separator: ",")
                return (200, Data(#"{"items":[\#(items)]}"#.utf8))
            }
            if path.hasPrefix("/api/upsnap/wake/") {
                guard canWake else { return (403, Data()) }
                guard devices.contains(where: { path.hasSuffix("/" + $0.0) }) else { return (404, Data()) }
                _wakes += 1
                _awake = true
                return (200, Data("{}".utf8))
            }
            return (404, Data())
        }
    }

    func pc(_ request: URLRequest) throws -> (Int, Data) {
        try lock.withLock {
            guard _awake else { throw URLError(.timedOut) }
            let path = request.url!.path()
            if path.hasPrefix("/lanceur") && launcherMissing {
                launcherPolls += 1
                if let after = manualServerAfter, launcherPolls >= after { _running = true }
                return (502, Data())
            }
            switch path {
            case "/lanceur/etat":
                if crashesWhileLoading && _running {
                    _running = false
                    return (200, Data(#"{"serveur":"arrete","erreur":"MISTRAL_API_KEY manquante"}"#.utf8))
                }
                return (200, Data(#"{"serveur":"\#(_running ? "lance" : "arrete")","erreur":null}"#.utf8))
            case "/lanceur/demarrer":
                _starts += 1
                if let startError {
                    return (200, Data(#"{"serveur":"arrete","erreur":"\#(startError)"}"#.utf8))
                }
                _running = true
                return (200, Data(#"{"serveur":"lance","erreur":null}"#.utf8))
            case "/lanceur/eteindre":
                _running = false
                _awake = false
                return (200, Data(#"{"eteint":true}"#.utf8))
            case "/lanceur/arreter":
                _stops += 1
                _running = false
                return (200, Data(#"{"serveur":"arrete","erreur":null}"#.utf8))
            case "/health":
                guard _running && !crashesWhileLoading else { return (502, Data()) }
                healthPolls += 1
                guard healthPolls >= healthAfter else { return (502, Data()) }
                return (200, Data(#"{"status":"ok","version":"t","api":2,"gpu":null}"#.utf8))
            default:
                return (404, Data())
            }
        }
    }
}

@Suite("Allumer le serveur : le déroulé", .serialized)
@MainActor
struct ServerStarterTests {

    private func setup(_ home: FakeHome) -> (ServerStarter, ServerStatus) {
        _ = StubProtocol.session(host: "nas.test", home.upSnap)
        let session = StubProtocol.session(host: "pc-power.ts.net", home.pc)
        let starter = ServerStarter(session: session, pollInterval: .milliseconds(10),
                                    pcTimeout: .seconds(2), serverTimeout: .seconds(2))
        return (starter, ServerStatus(session: session))
    }

    private let account = UpSnapAccount(address: "nas.test", user: "lalalang", password: "secret", device: "")
    private let noAccount = UpSnapAccount(address: "", user: "", password: "", device: "")

    @Test("PC éteint : UpSnap le réveille, le lanceur démarre le serveur, le voyant passe au vert")
    func wakeThenStart() async {
        let home = FakeHome(awake: false)
        home.healthAfter = 3
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: account, status: status)
        #expect(starter.phase == .idle)
        #expect(status.isOnline)
        #expect(home.wakes == 1)
        #expect(home.starts == 1)
    }

    @Test("PC allumé : pas de réveil")
    func alreadyAwake() async {
        let home = FakeHome(awake: true)
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: account, status: status)
        #expect(status.isOnline)
        #expect(home.wakes == 0)
        #expect(home.starts == 1)
    }

    @Test("PC éteint sans UpSnap réglé : un message clair, aucune attente")
    func noUpSnap() async {
        let (starter, status) = setup(FakeHome(awake: false))
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: noAccount, status: status)
        #expect(starter.phase == .failed("Le PC ne répond pas, et UpSnap n'est pas réglé pour le réveiller"))
    }

    @Test("Mauvais mot de passe : UpSnap le dit, on n'attend pas")
    func wrongPassword() async {
        let home = FakeHome(awake: false)
        let (starter, status) = setup(home)
        var wrong = account
        wrong.password = "faux"
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: wrong, status: status)
        #expect(starter.phase == .failed("UpSnap refuse l'identifiant ou le mot de passe"))
        #expect(home.wakes == 0)
    }

    @Test("Le compte administrateur d'UpSnap marche aussi")
    func superuser() async {
        let home = FakeHome(awake: false)
        home.superuserOnly = true
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: account, status: status)
        #expect(status.isOnline)
        #expect(home.wakes == 1)
    }

    @Test("Plusieurs appareils : il faut le nom, qui choisit le bon")
    func severalDevices() async {
        let home = FakeHome(awake: false)
        home.devices = [("tv", "Télé"), ("pc1", "PC fixe")]
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: account, status: status)
        guard case .failed(let reason) = starter.phase else { Issue.record("pas d'échec"); return }
        #expect(reason.contains("Télé, PC fixe"))
        var named = account
        named.device = "pc FIXE"
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: named, status: status)
        #expect(status.isOnline)
        #expect(home.wakes == 1)
    }

    @Test("Un compte sans le droit d'allumer : le message le dit")
    func forbidden() async {
        let home = FakeHome(awake: false)
        home.canWake = false
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: account, status: status)
        #expect(starter.phase == .failed("Ce compte UpSnap n'a pas le droit d'allumer le PC"))
    }

    @Test("Le lanceur ne démarre pas le serveur : son erreur est affichée")
    func startError() async {
        let home = FakeHome(awake: true)
        home.startError = "Lancement impossible : uv introuvable"
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: noAccount, status: status)
        #expect(starter.phase == .failed("Lancement impossible : uv introuvable"))
    }

    @Test("Le serveur tombe au chargement : on n'attend pas quatre minutes")
    func crashWhileLoading() async {
        let home = FakeHome(awake: true)
        home.crashesWhileLoading = true
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: noAccount, status: status)
        #expect(starter.phase == .failed("MISTRAL_API_KEY manquante"))
    }

    @Test("Windows répond sans lanceur : on attend, puis on dit de vérifier la tâche")
    func launcherMissing() async {
        let home = FakeHome(awake: true)
        home.launcherMissing = true
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: account, status: status)
        #expect(home.wakes == 0)
        guard case .failed(let reason) = starter.phase else { Issue.record("pas d'échec"); return }
        #expect(reason.contains("tâche planifiée"))
    }

    @Test("Serveur lancé à la main pendant l'attente : on s'arrête là, sans erreur")
    func manualStartWhileWaiting() async {
        let home = FakeHome(awake: true)
        home.launcherMissing = true
        home.manualServerAfter = 3
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: account, status: status)
        #expect(starter.phase == .idle)
        #expect(status.isOnline)
        #expect(home.starts == 0)
    }

    @Test("Éteindre : le PC s'éteint, le voyant passe au rouge ; éteint, un message clair")
    func shutDown() async {
        let home = FakeHome(awake: true)
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: noAccount, status: status)
        #expect(status.isOnline)
        await starter.shutDownPC(serverAddress: "pc-power.ts.net", status: status)
        #expect(starter.phase == .idle)
        #expect(!status.isOnline)
        await starter.shutDownPC(serverAddress: "pc-power.ts.net", status: status)
        #expect(starter.phase == .failed("Le PC ne répond pas : il est peut-être déjà éteint"))
    }

    @Test("Arrêter : le lanceur arrête le serveur, le voyant passe au rouge")
    func stop() async {
        let home = FakeHome(awake: true)
        let (starter, status) = setup(home)
        await starter.start(serverAddress: "pc-power.ts.net", upSnap: noAccount, status: status)
        #expect(status.isOnline)
        await starter.stop(serverAddress: "pc-power.ts.net", status: status)
        #expect(home.stops == 1)
        #expect(starter.phase == .idle)
        #expect(!status.isOnline)
    }
}
