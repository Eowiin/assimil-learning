import SwiftUI
import SwiftData

/// L'accueil de la maquette « Cadence » : le bandeau terracotta de la séance du jour,
/// puis « Au programme », la liste ouverte des quatre blocs, séparés par des filets.
/// La leçon Assimil, la conversation libre et la prononciation suivent sous « En plus ».
struct TodayView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var clock: DayClock
    @Environment(ServerStatus.self) private var server
    @Environment(AbsorptionPreparer.self) private var absorption
    @Environment(VoicePreparer.self) private var voices
    @Environment(\.modelContext) private var context
    @Environment(\.manifest) private var manifest
    @Query private var sessions: [DailySession]
    @Query private var anchors: [CourseAnchor]
    @Query(sort: \PlacementResult.takenAt, order: .reverse) private var placements: [PlacementResult]
    @Query(sort: \StudySession.day, order: .reverse) private var studySessions: [StudySession]
    @State private var openedSession: DailySession?
    @State private var openedBlock: OpenedBlock?
    @State private var showPlacement = false
    @State private var showSettings = false

    /// Un bloc ouvert depuis l'accueil, avec sa séance.
    struct OpenedBlock: Identifiable, Hashable {
        let block: StudyBlock
        let session: StudySession
        var id: String { session.key + "/" + block.rawValue }
    }

    private var store: DailyCourseStore { DailyCourseStore(context: context, manifest: manifest) }
    private var pack: CurriculumPack? { CurriculumStore.spanish }

    /// Recalculé à chaque changement de jour publié par l'horloge, même app ouverte.
    private var status: DayStatus {
        DailyCourse.status(anchorUnit: anchors.first?.unit ?? min(max(1, settings.currentLesson), manifest.lessonCount),
                           anchorSetAt: anchors.first?.setAt ?? .distantPast,
                           sessions: sessions,
                           now: clock.today, manifest: manifest)
    }

    private var vocabLessons: Set<Int> {
        VocabStudy.availableLessons(sessions: sessions, anchorUnit: anchors.first?.unit,
                                    manifest: manifest, now: clock.today)
    }

    /// Le dernier cycle du jour de la séance adaptative.
    private var todaySession: StudySession? {
        guard let pack else { return nil }
        return studySessions
            .filter { $0.language == pack.language && Calendar.current.isDate($0.day, inSameDayAs: clock.today) }
            .max { $0.cycle < $1.cycle }
    }

    private var placementDone: Bool {
        guard let pack else { return false }
        return placements.contains { $0.language == pack.language && $0.isCompleted }
    }

    /// Un jour compte dans la série si la leçon Assimil y a été validée ou si un cycle de
    /// la séance adaptative y a été fini.
    private var validatedDates: [Date] {
        sessions.compactMap(\.completedAt) + studySessions.compactMap(\.completedAt)
    }
    private var streak: Int { Streak.current(validatedOn: validatedDates, today: clock.today) }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        hero(topInset: geometry.safeAreaInsets.top)
                        VStack(alignment: .leading, spacing: 32) {
                            program
                            extras
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .padding(.bottom, 32)
                        .frame(maxWidth: 600)
                        .frame(maxWidth: .infinity)
                    }
                }
                .ignoresSafeArea(edges: .top)
                .scrollEdgeEffectHidden(true, for: .top)
            }
            .background(StudyStyle.canvas)
            .sensoryFeedback(.success, trigger: validatedDates.count)
            // La barre reste, transparente et sans titre : c'est elle qui passe la barre
            // d'état en clair sur le bandeau terracotta.
            .navigationTitle("")
            .toolbarBackground(Color.clear, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Réglages", systemImage: "gearshape") { showSettings = true }
                        .accessibilityIdentifier("open-settings")
                }
            }
            .navigationDestination(item: $openedSession) { session in
                DailySessionView(session: session)
            }
            .navigationDestination(item: $openedBlock) { opened in
                if let pack {
                    StudyBlockView(block: opened.block, session: opened.session, pack: pack)
                        .toolbar(.hidden, for: .tabBar)
                }
            }
            .navigationDestination(isPresented: $showPlacement) {
                if let pack { PlacementView(pack: pack) }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            // La séance adaptative du jour se prépare une fois par jour, dès l'accueil, et
            // dès qu'un placement est validé (sinon elle attendrait le lendemain).
            .task(id: "\(clock.today.timeIntervalSince1970)-\(placements.filter(\.isCompleted).count)") {
                guard let pack else { return }
                _ = try? DailyPlanner.today(pack: pack, now: DayClock.systemNow(), in: context)
            }
        }
    }

    // MARK: - Bandeau

    private func hero(topInset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Text(clock.today.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalizedFirst)
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.heroInk.opacity(0.8))
                Spacer(minLength: 0)
                Text("Série \(streak) j")
                    .font(.mono(.caption, .medium))
                    .foregroundStyle(StudyStyle.heroInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .overlay(Capsule().strokeBorder(StudyStyle.heroInk.opacity(0.35), lineWidth: 1))
                    .accessibilityLabel("Série")
                    .accessibilityValue("\(streak) \(streak > 1 ? "jours" : "jour") de suite")
                    .accessibilityIdentifier("streak")
            }
            heroBody
                .padding(.top, 16)
        }
        .padding(.horizontal, 24)
        .padding(.top, topInset)
        .padding(.bottom, 52)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                LinearGradient(colors: [StudyStyle.heroStart, StudyStyle.heroEnd],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                HeroWaves()
                    .stroke(StudyStyle.heroInk.opacity(0.16), lineWidth: 1)
            }
            .clipShape(HeroShape())
        }
    }

    @ViewBuilder
    private var heroBody: some View {
        if pack == nil {
            heroTitle("Aujourd'hui", subtitle: nil)
        } else if !placementDone {
            heroTitle("Test de niveau", subtitle: placementDetail)
            let title = placementInProgress ? "Reprendre le test" : "Commencer le test"
            heroButton(title, id: "start-placement", accessibility: title + ", " + placementDetail) {
                showPlacement = true
            }
        } else if let session = todaySession, let pack {
            let blocks = session.blocks
            if blocks.isDone {
                heroTitle("Séance faite",
                          subtitle: "\(Int(blocks.totalSeconds / 60)) min aujourd'hui. Un autre cycle si tu as le temps.")
                    .accessibilityIdentifier("adaptive-done")
                heroButton("Lancer un nouveau cycle", id: "new-cycle") {
                    _ = try? DailyPlanner.newCycle(pack: pack, now: DayClock.systemNow(), in: context)
                }
            } else {
                let started = blocks.next != StudyBlock.allCases.first || blocks.totalSeconds > 0
                heroTitle(session.cycle > 1 ? "Cycle \(session.cycle)" : "Séance du jour",
                          subtitle: session.objectiveID.flatMap(pack.objective)?.title ?? "Tous les objectifs sont acquis")
                heroButton(started ? "Reprendre la séance" : "Commencer la séance", id: "start-adaptive",
                           accessibility: (started ? "Reprendre la séance, " : "Commencer la séance, ")
                               + Self.adaptiveProgress(blocks)) {
                    if let next = blocks.next { open(next, in: session) }
                }
            }
        } else {
            heroTitle("Séance du jour", subtitle: "En préparation…")
        }
    }

    private func heroTitle(_ title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.serif())
                .foregroundStyle(StudyStyle.heroInk)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.sans(.subheadline))
                    .foregroundStyle(StudyStyle.heroInk.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func heroButton(_ title: String, id: String, accessibility: String? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: "arrow.right")
            }
            .font(.sans(.subheadline, .semibold))
            .foregroundStyle(StudyStyle.heroPillInk)
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
            .background(StudyStyle.heroPill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 20)
        .accessibilityLabel(accessibility ?? title)
        .accessibilityIdentifier(id)
    }

    private var placementInProgress: Bool {
        guard let pack else { return false }
        return placements.contains { $0.language == pack.language && !$0.isCompleted }
    }

    private var placementDetail: String {
        guard let pack, let vocabulary = placements.first(where: { $0.language == pack.language && !$0.isCompleted })?
            .placementDetails.vocabulary
        else { return "Ton vocabulaire, pour situer ton niveau" }
        return "Vocabulaire : environ \(VocabularyTest.rounded(vocabulary.estimate).formatted()) mots (\(vocabulary.level))"
    }

    private func open(_ block: StudyBlock, in session: StudySession) {
        if let pack {
            AdaptivePreparation.start(session, pack: pack, server: server, absorption: absorption,
                                      voices: voices, in: context)
        }
        openedBlock = OpenedBlock(block: block, session: session)
    }

    // MARK: - Au programme

    @ViewBuilder
    private var program: some View {
        if let session = todaySession, let pack, placementDone {
            let blocks = session.blocks
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    SectionCaption("Au programme"
                                   + (session.objectiveID.flatMap(pack.objective).map { " · \($0.level)" } ?? ""))
                    Spacer()
                    Text("\(StudyBlock.allCases.count) blocs")
                        .font(.mono(.caption))
                        .foregroundStyle(StudyStyle.secondary)
                }
                .padding(.bottom, 4)
                ForEach(StudyBlock.allCases) { block in
                    blockRow(block, blocks: blocks, session: session)
                    if block != StudyBlock.allCases.last { Hairline() }
                }
                rhythm(blocks)
                    .padding(.top, 20)
            }
        }
    }

    private func blockRow(_ block: StudyBlock, blocks: StudyBlockProgress, session: StudySession) -> some View {
        let isNext = blocks.next == block
        let minutes = Int((blocks.seconds[block] ?? 0) / 60)
        return Button {
            open(block, in: session)
        } label: {
            HStack(spacing: 14) {
                Circle()
                    .fill(Self.dotColor(block, blocks: blocks))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 3) {
                    Text(block.title)
                        .font(.sans(.callout, .semibold))
                        .foregroundStyle(StudyStyle.ink)
                    Text(Self.blockDetail(block, blocks: blocks))
                        .font(.sans(.footnote))
                        .foregroundStyle(StudyStyle.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                // Un bloc réglé dit déjà son temps dans le détail.
                if !blocks.isSettled(block) {
                    Text("\(max(minutes, DailyPlanner.minutesPerBlock)) min")
                        .font(.mono(.caption))
                        .foregroundStyle(StudyStyle.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.sans(.caption, .semibold))
                    .foregroundStyle(StudyStyle.secondary)
                    .opacity(isNext ? 1 : 0)
            }
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // L'ordre est fixe : seul le prochain bloc s'ouvre. Un bloc réglé ne se rouvre
        // pas, mais il n'est pas grisé : il dit ce qui a été fait.
        .allowsHitTesting(isNext)
        .disabled(!isNext && !blocks.isSettled(block))
        .accessibilityIdentifier("block-\(block.rawValue)")
    }

    /// Fait en sauge, le prochain en terracotta, passé ou à venir en filet.
    static func dotColor(_ block: StudyBlock, blocks: StudyBlockProgress) -> Color {
        if blocks.completed[block] != nil { return StudyStyle.sage }
        if blocks.next == block { return StudyStyle.accent }
        if blocks.skipped[block] != nil { return StudyStyle.secondary }
        return StudyStyle.hairline
    }

    /// « Fait · 14 min », « Passé », ou ce que le bloc contient.
    static func blockDetail(_ block: StudyBlock, blocks: StudyBlockProgress) -> String {
        let minutes = Int((blocks.seconds[block] ?? 0) / 60)
        if blocks.completed[block] != nil { return "Fait · \(minutes) min" }
        if blocks.skipped[block] != nil { return minutes > 0 ? "Passé · \(minutes) min" : "Passé" }
        return block.summary
    }

    /// Le temps du jour sur le temps visé, sans chronomètre qui coupe.
    private func rhythm(_ blocks: StudyBlockProgress) -> some View {
        let target = DailyPlanner.minutesPerBlock * StudyBlock.allCases.count
        let spent = Int(blocks.totalSeconds / 60)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Rythme du jour")
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
                Spacer()
                Text("\(spent) / \(target) min")
                    .font(.mono(.footnote, .semibold))
                    .foregroundStyle(StudyStyle.ink)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(StudyStyle.hairline)
                    Capsule().fill(StudyStyle.heroStart)
                        .frame(width: geometry.size.width * min(1, Double(spent) / Double(max(1, target))))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rythme du jour")
        .accessibilityValue("\(spent) minutes sur \(target)")
    }

    /// « Bloc 2 sur 4 · Absorption », ou « Faite ».
    static func adaptiveProgress(_ blocks: StudyBlockProgress) -> String {
        guard let next = blocks.next, let index = StudyBlock.allCases.firstIndex(of: next) else { return "Faite" }
        return "Bloc \(index + 1) sur \(StudyBlock.allCases.count) · \(next.title)"
    }

    /// « 14 à revoir · 20 nouveaux »
    static func vocabDetail(due: Int, new: Int) -> String {
        var parts: [String] = []
        if due > 0 { parts.append("\(due) à revoir") }
        if new > 0 { parts.append("\(new) nouveau\(new > 1 ? "x" : "")") }
        return parts.joined(separator: " · ")
    }

    // MARK: - En plus

    private var extras: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionCaption("En plus")
                .padding(.bottom, 4)
            assimilRow
            if let service = server.conversation {
                Hairline()
                NavigationLink {
                    ConversationView(service: service)
                } label: {
                    LineRow(symbol: "bubble.left.and.text.bubble.right", title: "Conversation",
                            detail: "Parler en espagnol avec l'IA")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("start-conversation")
            }
            if let service = server.pronunciation {
                Hairline()
                NavigationLink {
                    PronunciationEntry(service: service, lessons: PronunciationDrill.lessons(available: vocabLessons))
                } label: {
                    LineRow(symbol: "mouth", title: "Prononciation", detail: "Cinq phrases, tes sons corrigés")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("start-pronunciation")
            }
        }
    }

    /// La leçon Assimil du jour, en une ligne, tant que le parcours n'est pas fini.
    @ViewBuilder
    private var assimilRow: some View {
        switch status {
        case .ready(let plan):
            assimilButton(plan, action: "Commencer", progress: nil)
        case .inProgress(let session, let plan):
            assimilButton(plan, action: "Reprendre : \(session.progress.current.title.lowercased())",
                          progress: session.progress)
        case .doneToday(let session, let plan, let tomorrow):
            HStack(spacing: 14) {
                LineIcon(symbol: "checkmark")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Leçon du jour validée")
                        .font(.sans(.callout, .semibold))
                        .accessibilityIdentifier("today-done")
                    Text(tomorrow.map { TomorrowText.describe($0, after: plan) }
                         ?? "C’était la dernière séance du parcours.")
                        .font(.sans(.footnote))
                        .foregroundStyle(StudyStyle.secondary)
                        .accessibilityIdentifier("tomorrow")
                }
                Spacer(minLength: 8)
                Menu {
                    Button("Revoir la séance", systemImage: "arrow.counterclockwise") { openedSession = session }
                    Toggle("Retravailler cette leçon demain", isOn: Binding(
                        get: { session.repeatTomorrow },
                        set: { store.setRepeatTomorrow(session, $0) }))
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.sans(.callout, .semibold))
                        .foregroundStyle(StudyStyle.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Options de la leçon")
            }
            .frame(minHeight: 60)
        case .courseComplete:
            LineRow(symbol: "checkmark.seal", title: "Parcours Assimil terminé",
                    detail: "Les \(manifest.lessonCount) leçons et leur deuxième vague sont faites.", chevron: false)
        }
    }

    private func assimilButton(_ plan: DailyPlan, action: String, progress: DailyProgress?) -> some View {
        let number = plan.headlineLesson
        let title = LessonTextStore.text(for: number)?.titleES ?? "Leçon \(number)"
        return Button {
            openedSession = store.startOrResume(now: clock.now(), legacyLesson: settings.currentLesson)
        } label: {
            LineRow(symbol: "book", title: title, detail: assimilCaption(plan) + " · " + action)
        }
        .buttonStyle(.plain)
        .accessibilityValue(Self.stageLabel(plan, progress: progress))
        .accessibilityIdentifier("start-session")
    }

    /// « Étape 2 sur 5 · Répétition » : dit à VoiceOver où en est la leçon.
    static func stageLabel(_ plan: DailyPlan, progress: DailyProgress?) -> String {
        let stages = plan.stages.filter { $0 != .finish }
        let current = progress?.current ?? stages.first
        return current.flatMap { stages.firstIndex(of: $0) }
            .map { "Étape \($0 + 1) sur \(stages.count) · \(stages[$0].title)" }
            ?? "Toutes les étapes sont faites · reste à valider"
    }

    private func assimilCaption(_ plan: DailyPlan) -> String {
        guard let number = plan.newLesson else {
            return "Deuxième vague · leçon \(plan.headlineLesson)"
        }
        let count = manifest.lesson(number)?.dialogue.count ?? 0
        return "Leçon \(number) · \(count) phrases" + (plan.isWeeklyReview ? " · révision" : "")
    }
}

// MARK: - Pièces communes

/// Une ligne de liste ouverte : pictogramme, titre, détail, chevron. Au moins 60 pt.
struct LineRow: View {
    let symbol: String
    let title: String
    let detail: String
    var trailing: String?
    var chevron = true

    var body: some View {
        HStack(spacing: 14) {
            LineIcon(symbol: symbol)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.sans(.callout, .semibold))
                    .foregroundStyle(StudyStyle.ink)
                Text(detail)
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.mono(.caption, .medium))
                    .foregroundStyle(StudyStyle.secondary)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.sans(.caption, .semibold))
                    .foregroundStyle(StudyStyle.secondary)
            }
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

/// Le pictogramme d'une ligne, en terracotta, sans pastille.
struct LineIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.sans(.body, .medium))
            .foregroundStyle(StudyStyle.accent)
            .frame(width: 24)
            .accessibilityHidden(true)
    }
}

/// Le filet de 1 px entre deux lignes.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(StudyStyle.hairline).frame(height: 1)
    }
}

/// Le bas du bandeau, fermé par une courbe douce.
struct HeroShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 30))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - 12),
                          control: CGPoint(x: rect.midX, y: rect.maxY + 12))
        path.closeSubpath()
        return path
    }
}

/// Les ondes acoustiques discrètes du bandeau : quelques sinusoïdes amorties.
struct HeroWaves: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let lines: [(y: Double, amplitude: Double, period: Double, phase: Double)] = [
            (0.30, 10, 1.6, 0.0), (0.42, 16, 1.2, 1.1), (0.55, 12, 1.9, 2.3), (0.68, 8, 1.4, 0.6),
        ]
        for line in lines {
            let baseline = rect.minY + rect.height * line.y
            path.move(to: CGPoint(x: rect.minX, y: baseline))
            for step in stride(from: 0.0, through: 1.0, by: 0.01) {
                let x = rect.minX + rect.width * step
                // Plus ample à droite, presque plat à gauche, sous le texte.
                let envelope = pow(step, 1.5)
                let y = baseline + sin(step * .pi * 2 * line.period + line.phase) * line.amplitude * envelope
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}
