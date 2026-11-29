import SwiftUI
import SwiftData

struct RootView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.modelContext) private var context
    @Environment(PackStore.self) private var packs
    @State private var selectedTab = 0

    var body: some View {
        if let pack = packs.assimil {
            tabs(manifest: pack.manifest)
                .environment(\.manifest, pack.manifest)
        } else {
            ContentUnavailableView {
                Label("Aucun contenu", systemImage: "shippingbox")
            } description: {
                Text("Le paquet Assimil Espagnol est introuvable, ni dans l'app ni dans ses données. "
                     + "Ta progression est conservée : elle reviendra avec le contenu.")
            }
            .accessibilityIdentifier("no-content")
        }
    }

    /// Les quatre onglets de la maquette (`docs/refonte-cadence.md`). Les réglages
    /// s'ouvrent depuis Aujourd'hui.
    private func tabs(manifest: Manifest) -> some View {
        TabView(selection: $selectedTab) {
            TodayView()
                .tabItem { Label("Aujourd'hui", systemImage: "calendar") }
                .tag(0)
            ParcoursView(openToday: { selectedTab = 0 })
                .tabItem { Label("Parcours", systemImage: "list.bullet.indent") }
                .tag(1)
            RevisionView()
                .tabItem { Label("Révision", systemImage: "arrow.left.arrow.right") }
                .tag(2)
            ProgressTabView()
                .tabItem { Label("Progrès", systemImage: "chart.bar") }
                .tag(3)
        }
        .tint(StudyStyle.accent)
        .task {
            // Migration : le parcours part de l'ancienne leçon réglée à la main.
            DailyCourseStore(context: context, manifest: manifest).ensureAnchor(legacyLesson: settings.currentLesson)
        }
    }
}

/// Replacer le parcours sur une leçon. Rien ne change tant qu'on ne valide pas.
struct CoursePositionSheet: View {
    let onApply: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.manifest) private var manifest
    @State private var lesson: Int
    private let initialLesson: Int

    init(lesson: Int, onApply: @escaping (Int) -> Void) {
        self.onApply = onApply
        self.initialLesson = lesson
        _lesson = State(initialValue: lesson)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $lesson, in: 1...max(1, manifest.lessonCount)) {
                        Text("Leçon \(lesson) sur \(manifest.lessonCount)")
                    }
                    Text(LessonTextStore.text(for: lesson)?.titleES ?? "")
                        .font(.serif(.title3))
                } footer: {
                    Text("La séance du jour repartira de cette leçon. Une séance commencée et non validée "
                         + "sera abandonnée ; les séances déjà validées restent acquises.")
                }
            }
            .navigationTitle("Leçon en cours")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Valider") {
                        onApply(lesson)
                        dismiss()
                    }
                    .disabled(lesson == initialLesson)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
