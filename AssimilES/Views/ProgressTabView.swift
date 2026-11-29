import SwiftUI
import SwiftData

/// L'onglet Progrès, en attendant l'étape 6 de la refonte (graphique, chiffres,
/// piliers) : la semaine et le vocabulaire connu, qui étaient sur l'accueil.
struct ProgressTabView: View {
    @EnvironmentObject private var clock: DayClock
    @Query private var sessions: [DailySession]
    @Query private var studySessions: [StudySession]
    @Query private var lexemes: [LexemeState]
    @Query(sort: \PlacementResult.takenAt, order: .reverse) private var placements: [PlacementResult]

    /// Les mêmes jours que la série de l'accueil.
    private var validatedDates: [Date] {
        sessions.compactMap(\.completedAt) + studySessions.compactMap(\.completedAt)
    }

    /// Le cercle d'un jour suit la taille du texte, dans la limite de ce que sept
    /// colonnes laissent sur un iPhone.
    @ScaledMetric(relativeTo: .caption) private var dayCircle: CGFloat = 28

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    TabHeader(title: "Progrès", subtitle: "Ta semaine et ce que tu sais déjà.")
                    VStack(alignment: .leading, spacing: 12) {
                        SectionCaption("Cette semaine")
                        weeklyActivity
                    }
                    frontier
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

    private var weeklyActivity: some View {
        let validated = Streak.days(validatedOn: validatedDates)
        return HStack(spacing: 0) {
            ForEach(weekDays, id: \.self) { date in
                let studied = validated.contains(Calendar.current.startOfDay(for: date))
                let today = Calendar.current.isDate(date, inSameDayAs: clock.today)
                VStack(spacing: 6) {
                    Text(date, format: .dateTime.weekday(.narrow))
                        .font(.sans(.caption2, today ? .bold : .regular))
                        .foregroundStyle(StudyStyle.secondary)
                    ZStack {
                        Circle().fill(studied ? StudyStyle.sage : .clear)
                        Circle().strokeBorder(today ? StudyStyle.accent : StudyStyle.hairline,
                                              lineWidth: today ? 1.5 : 1)
                        if studied {
                            Image(systemName: "checkmark").font(.sans(.caption2, .bold)).foregroundStyle(.white)
                        } else {
                            Text(date, format: .dateTime.day())
                                .font(.mono(.caption2, today ? .semibold : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .padding(2)
                                .foregroundStyle(today ? StudyStyle.accent : StudyStyle.secondary)
                        }
                    }
                    .frame(width: min(dayCircle, 46), height: min(dayCircle, 46))
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month()))
                .accessibilityValue(studied ? "Séance effectuée" : (today ? "Aujourd’hui" : "Pas de séance"))
            }
        }
    }

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .weekOfYear, for: clock.today)?.start ?? clock.today
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// La frontière lexicale (étape 5c) : les lemmes connus sur 5 000, et la part de
    /// l'espagnol courant qu'ils couvrent. Une fois le placement validé.
    @ViewBuilder
    private var frontier: some View {
        if let pack = CurriculumStore.spanish,
           let placement = placements.first(where: { $0.isCompleted && $0.language == pack.language }) {
            let frontier = LexicalFrontier.measure(
                pack: pack, known: KnownVocabulary.lemmas(pack: pack, estimate: placement.lexiconEstimate,
                                                          states: lexemes))
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    SectionCaption("Vocabulaire")
                    Spacer()
                    Text(frontier.wordsLabel)
                        .font(.mono(.footnote, .semibold))
                        .accessibilityIdentifier("frontier-words")
                }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(StudyStyle.hairline)
                        Capsule().fill(StudyStyle.sage)
                            .frame(width: geometry.size.width
                                * min(1, Double(frontier.known) / Double(max(1, frontier.size))))
                    }
                }
                .frame(height: 6)
                if let coverage = frontier.coverageLabel {
                    Text(coverage)
                        .font(.sans(.footnote))
                        .foregroundStyle(StudyStyle.secondary)
                        .accessibilityIdentifier("frontier-coverage")
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// L'onglet Parcours, en attendant la frise de l'étape 5 de la refonte : l'objectif en
/// cours et le compte des objectifs acquis, par niveau.
struct ParcoursView: View {
    @Query private var objectives: [ObjectiveProgress]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    TabHeader(title: "Parcours", subtitle: "Les objectifs du référentiel, niveau par niveau.")
                    if let pack = CurriculumStore.spanish {
                        levels(pack)
                    }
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

    private func levels(_ pack: CurriculumPack) -> some View {
        let status = Dictionary(objectives.filter { $0.language == pack.language }.map { ($0.objectiveID, $0.status) },
                                uniquingKeysWith: { first, _ in first })
        let byLevel = Dictionary(grouping: pack.objectives, by: \.level)
        let order = byLevel.keys.sorted()
        return VStack(alignment: .leading, spacing: 0) {
            SectionCaption("Niveaux")
                .padding(.bottom, 4)
            ForEach(order, id: \.self) { level in
                let items = byLevel[level] ?? []
                let acquired = items.filter { status[$0.id] == ObjectiveProgress.Status.acquired }.count
                let active = items.first { status[$0.id] == ObjectiveProgress.Status.active }
                LineRow(symbol: acquired == items.count ? "checkmark.circle" : active != nil ? "circle.inset.filled" : "circle",
                        title: "Niveau \(level)",
                        detail: active.map { "En cours : \($0.title)" } ?? "\(items.count) objectifs",
                        trailing: "\(acquired) / \(items.count)", chevron: false)
                if level != order.last { Hairline() }
            }
        }
    }
}

/// L'en-tête d'un onglet sans bandeau : un titre en Fraunces et une ligne d'explication.
struct TabHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.serif(.title2))
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.sans(.subheadline))
                .foregroundStyle(StudyStyle.secondary)
        }
    }
}
