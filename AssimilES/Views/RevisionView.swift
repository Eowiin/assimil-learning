import SwiftUI
import SwiftData

/// L'onglet Révision : le seul bloc teinté de l'app (le compte du jour et « Lancer la
/// révision »), puis les familles de cartes en liste ouverte, avec leur rétention.
struct RevisionView: View {
    @EnvironmentObject private var clock: DayClock
    @Environment(ServerStatus.self) private var server
    @Environment(\.manifest) private var manifest
    /// Toutes les cartes, inactives comprises : un mot retiré ne doit pas revenir
    /// parmi les nouveaux.
    @Query private var cards: [Card]
    /// Les mots du texte du bloc 2 ont leurs cartes dans la même file.
    @Query private var lexemes: [LexemeState]
    @Query private var sessions: [DailySession]
    @Query private var anchors: [CourseAnchor]
    @Query private var objectives: [ObjectiveProgress]
    @Query(sort: \ReviewLog.reviewedAt, order: .reverse) private var logs: [ReviewLog]

    private var vocabulary: Vocabulary? { VocabularyStore.current }

    /// Les leçons dont les mots sont proposés : validées avant aujourd'hui.
    private var vocabLessons: Set<Int> {
        VocabStudy.availableLessons(sessions: sessions, anchorUnit: anchors.first?.unit,
                                    manifest: manifest, now: clock.today)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Révision")
                            .font(.serif(.title2))
                            .accessibilityAddTraits(.isHeader)
                        Text("Tes cartes de mots, à la date que leur mémoire demande.")
                            .font(.sans(.subheadline))
                            .foregroundStyle(StudyStyle.secondary)
                    }
                    if let vocabulary {
                        let counts = Self.counts(cards: cards, vocabulary: vocabulary, lessons: vocabLessons,
                                                 lexicon: LexiconWords(states: lexemes), today: clock.today)
                        todayBlock(counts, vocabulary: vocabulary)
                        families(vocabulary)
                    }
                    practice
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background(StudyStyle.canvas)
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
    }

    /// Dues et nouvelles du moment. `today` les fait recalculer au changement de jour ;
    /// l'heure, elle, vient de l'horloge du système (décalée en Debug).
    static func counts(cards: [Card], vocabulary: Vocabulary, lessons: Set<Int>, lexicon: LexiconWords,
                       today: Date) -> (due: Int, new: Int) {
        let now = DayClock.systemNow()
        let new = VocabStudy.newCards(vocabulary: vocabulary, lessons: lessons, cards: cards,
                                      limit: VocabStudy.newRemaining(cards, now: now), lexicon: lexicon).count
        return (VocabStudy.due(cards, in: vocabulary, lexicon: lexicon, now: now).count, new)
    }

    // MARK: Le bloc du jour

    private func todayBlock(_ counts: (due: Int, new: Int), vocabulary: Vocabulary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCaption("Aujourd'hui")
            if counts.due + counts.new == 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Vocabulaire à jour")
                        .font(.serif(.title3))
                    Text("Les mots d'une leçon validée ou d'un texte lu arrivent ici le lendemain.")
                        .font(.sans(.subheadline))
                        .foregroundStyle(StudyStyle.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("vocab-up-to-date")
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(counts.due + counts.new)")
                        .font(.serif(.largeTitle))
                    Text(counts.due + counts.new > 1 ? "cartes" : "carte")
                        .font(.sans(.headline))
                        .foregroundStyle(StudyStyle.secondary)
                }
                Text(TodayView.vocabDetail(due: counts.due, new: counts.new))
                    .font(.sans(.subheadline))
                    .foregroundStyle(StudyStyle.secondary)
                NavigationLink {
                    VocabReviewView(vocabulary: vocabulary, lessons: vocabLessons)
                        .toolbar(.hidden, for: .tabBar)
                } label: {
                    Text("Lancer la révision")
                }
                .buttonStyle(StudyPrimaryButtonStyle())
                .padding(.top, 4)
                .accessibilityLabel("Lancer la révision, " + TodayView.vocabDetail(due: counts.due, new: counts.new))
                .accessibilityIdentifier("start-vocab")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: Les familles

    private func families(_ vocabulary: Vocabulary) -> some View {
        let lexicon = LexiconWords(states: lexemes)
        let due = VocabStudy.due(cards, in: vocabulary, lexicon: lexicon, now: DayClock.systemNow())
        let retention = Self.retention(logs: logs, cards: cards, since: clock.today.addingTimeInterval(-30 * 86_400))
        let reinject = objectives.filter { $0.status == ObjectiveProgress.Status.toReinject }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                SectionCaption("Familles")
                Spacer()
                Text("rétention 30 j")
                    .font(.mono(.caption))
                    .foregroundStyle(StudyStyle.secondary)
            }
            .padding(.bottom, 4)
            ForEach(Family.allCases, id: \.self) { family in
                let total = cards.filter { $0.isActive && $0.scheduler == Card.Scheduler.fsrs && Family(card: $0) == family }.count
                let dueCount = due.filter { Family(card: $0) == family }.count
                LineRow(symbol: family.symbol, title: family.title,
                        detail: Self.familyDetail(total: total, due: dueCount),
                        trailing: retention[family].map { "\(Int(($0 * 100).rounded())) %" } ?? "—",
                        chevron: false)
                Hairline()
            }
            LineRow(symbol: "arrow.uturn.backward", title: "Objectifs à réinjecter",
                    detail: reinject == 0 ? "Aucun pour l'instant"
                        : "\(reinject) objectif\(reinject > 1 ? "s" : ""), repris dans la séance",
                    chevron: false)
        }
    }

    /// L'entraînement libre, hors séance, quand le PC de la maison l'offre. Sinon rien :
    /// pas de ligne grisée pour une fonction qu'on ne peut pas utiliser.
    @ViewBuilder
    private var practice: some View {
        if server.pronunciation != nil || server.conversation != nil {
            VStack(alignment: .leading, spacing: 0) {
                SectionCaption("S'entraîner")
                    .padding(.bottom, 4)
                if let service = server.pronunciation {
                    NavigationLink {
                        PronunciationEntry(service: service, lessons: PronunciationDrill.lessons(available: vocabLessons))
                            .toolbar(.hidden, for: .tabBar)
                    } label: {
                        LineRow(symbol: "waveform", title: "Prononciation", detail: "Cinq phrases, tes sons corrigés")
                    }
                    .buttonStyle(ProgramRowStyle())
                    .accessibilityIdentifier("start-pronunciation")
                }
                if let service = server.conversation {
                    if server.pronunciation != nil { Hairline() }
                    NavigationLink {
                        ConversationView(service: service)
                            .toolbar(.hidden, for: .tabBar)
                    } label: {
                        LineRow(symbol: "bubble.left.and.text.bubble.right", title: "Conversation libre",
                                detail: "Parler en espagnol avec l'IA")
                    }
                    .buttonStyle(ProgramRowStyle())
                    .accessibilityIdentifier("start-conversation")
                }
            }
        }
    }

    static func familyDetail(total: Int, due: Int) -> String {
        guard total > 0 else { return "Aucune carte pour l'instant" }
        let cards = "\(total) carte\(total > 1 ? "s" : "")"
        return due > 0 ? "\(cards) · \(due) à revoir" : cards
    }

    /// La part des révisions notées réussies (« Difficile » ou mieux) depuis `since`, par famille.
    static func retention(logs: [ReviewLog], cards: [Card], since: Date) -> [Family: Double] {
        var familyOfKey: [String: Family] = [:]
        for card in cards { if let family = Family(card: card) { familyOfKey[card.key] = family } }
        var tally: [Family: (passed: Int, total: Int)] = [:]
        for log in logs where log.reviewedAt >= since && log.context == ReviewLog.Context.graded {
            guard let rating = log.rating, let family = familyOfKey[log.cardKey] else { continue }
            var entry = tally[family] ?? (0, 0)
            entry.total += 1
            if rating > FSRS.Rating.again.rawValue { entry.passed += 1 }
            tally[family] = entry
        }
        return tally.compactMapValues { $0.total > 0 ? Double($0.passed) / Double($0.total) : nil }
    }

    /// Les mots d'Assimil et ceux du lexique adaptatif (textes du bloc 2, mots cherchés).
    enum Family: CaseIterable {
        case lessons, lexicon

        init?(card: Card) {
            guard let id = ItemID(card.itemID), VocabItem(id) != nil else { return nil }
            switch id.pack {
            case PackStore.assimilSpanishID: self = .lessons
            case VocabStudy.lexiconPack: self = .lexicon
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .lessons: "Mots des leçons"
            case .lexicon: "Mots des textes"
            }
        }

        var symbol: String {
            switch self {
            case .lessons: "book"
            case .lexicon: "text.alignleft"
            }
        }
    }
}
