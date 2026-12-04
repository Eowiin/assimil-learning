import SwiftUI
import SwiftData

/// Le test de niveau du moteur adaptatif (`docs/moteur-adaptatif.md`, étape 3) : le
/// vocabulaire, sur l'iPhone, puis les défis, jugés par le serveur, une courte
/// conversation de calibrage, quelques phrases lues pour les sons, et le résultat à
/// valider. Chaque partie est gardée dans le passage non validé (`PlacementResult`) :
/// le test reprend où il s'était arrêté.
struct PlacementView: View {
    let pack: CurriculumPack

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ServerStatus.self) private var server
    @State private var stage: Stage = .intro

    private enum Stage {
        case intro
        case vocabulary(VocabularyTestRun)
        case vocabularyDone(VocabularyTest.Outcome)
        case challenges(ChallengeSession)
        /// Les défis ont trouvé ce niveau ; la conversation peut le vérifier à l'oral.
        case calibrationIntro(PlacementResult, workingLevel: String)
        case calibration(PlacementResult, workingLevel: String, any ConversationService)
        /// Le niveau est trouvé ; restent les sons, qui ne le changent pas.
        case soundsIntro(PlacementResult, workingLevel: String)
        case sounds(PlacementResult, workingLevel: String, SoundCheck)
        case result(PlacementResult, workingLevel: String)
        case completed(level: String, start: CurriculumPack.Objective?)
    }

    var body: some View {
        Group {
            switch stage {
            case .intro:
                intro
            case .vocabulary(let run):
                VocabularyTestView(run: run) { finish($0) }
            case .vocabularyDone(let outcome):
                VocabularyResultView(outcome: outcome, serverReady: server.placement != nil,
                                     redo: startVocabulary, next: startChallenges)
            case .challenges(let session):
                ChallengeView(session: session) { afterChallenges(session.result, working: $0) }
            case .calibrationIntro(let result, let working):
                calibrationIntro(result, working: working)
            case .calibration(let result, let working, let service):
                ConversationView(service: service, setup: calibration(result, working: working))
            case .soundsIntro(let result, let working):
                soundsIntro(result, working: working)
            case .sounds(let result, let working, let check):
                SoundCheckView(check: check) { save(check.outcome(), in: result, working: working) }
            case .result(let result, let working):
                PlacementResultView(result: result, pack: pack, proposed: working) { validate(result, level: $0) }
            case .completed(let level, let start):
                completed(level: level, start: start)
            }
        }
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyStyle.paper)
        .sessionChrome("Test de niveau", step: step.map { ($0, 4) })
        .onAppear(perform: resume)
    }

    /// La partie en cours, sur quatre : vocabulaire, défis, conversation, sons. Rien
    /// au résultat.
    private var step: Int? {
        switch stage {
        case .intro, .vocabulary, .vocabularyDone: 1
        case .challenges: 2
        case .calibrationIntro, .calibration: 3
        case .soundsIntro, .sounds: 4
        case .result, .completed: nil
        }
    }

    /// Un passage en cours reprend où il en était : après les défis s'ils sont finis
    /// (sans besoin du PC pour le résultat), aux défis s'ils sont commencés, sinon au
    /// résultat du vocabulaire.
    private func resume() {
        guard case .intro = stage, let draft = PlacementStore.draft(language: pack.language, in: context),
              let outcome = draft.placementDetails.vocabulary
        else { return }
        let details = draft.placementDetails
        let start = ChallengeWalk.startLevel(vocabulary: outcome.level, challenges: pack.challenges)
        if !details.challenges.isEmpty,
           case .done(let working) = ChallengeWalk.next(records: details.challenges, start: start,
                                                        challenges: pack.challenges) {
            afterChallenges(draft, working: working)
        } else if !details.challenges.isEmpty, let service = server.placement {
            stage = .challenges(ChallengeSession(result: draft, pack: pack, service: service, context: context))
        } else {
            stage = .vocabularyDone(outcome)
        }
    }

    /// Les défis finis : la conversation de calibrage si elle reste à faire et que le PC
    /// la porte, sinon le résultat, au niveau qu'elle a proposé.
    private func afterChallenges(_ result: PlacementResult, working: String) {
        if let calibration = result.placementDetails.calibration {
            afterCalibration(result, working: calibration.proposedLevel)
        } else if server.conversation != nil {
            withAnimation { stage = .calibrationIntro(result, workingLevel: working) }
        } else {
            afterCalibration(result, working: working)
        }
    }

    /// Le niveau trouvé : les sons s'ils restent à faire et que le PC les juge, sinon
    /// le résultat.
    private func afterCalibration(_ result: PlacementResult, working: String) {
        let next: Stage = result.placementDetails.sounds == nil && server.pronunciation != nil
            && !pack.soundSentences.isEmpty
            ? .soundsIntro(result, workingLevel: working)
            : .result(result, workingLevel: working)
        withAnimation { stage = next }
    }

    private func soundsIntro(_ result: PlacementResult, working: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionCaption("Partie 4 · Sons")
                Text("Tes sons")
                    .font(.serif(.title))
                Text("Lis \(pack.soundSentences.count) phrases à voix haute, une fois chacune, sans t'appliquer "
                     + "plus que d'habitude. Le PC repère les sons qu'un francophone rate : le th anglais, "
                     + "la jota, le r espagnol, le v dit comme un b.")
                Text("Ça ne change pas ton niveau : les séances travailleront tes sons faibles.")
                    .foregroundStyle(StudyStyle.secondary)
                Button("Commencer") {
                    guard let service = server.pronunciation else {
                        return save(.skippedOutcome, in: result, working: working)
                    }
                    let check = SoundCheck(sentences: pack.soundSentences, service: service, sound: Self.sound()) {
                        number, text, judged in
                        context.insert(PronunciationRecord(judgedAt: .now, lesson: PronunciationRecord.placementLesson,
                                                           sentence: number, text: text, attempt: 1, result: judged))
                        try? context.save()
                    }
                    withAnimation { stage = .sounds(result, workingLevel: working, check) }
                }
                .buttonStyle(StudyPrimaryButtonStyle())
                .accessibilityIdentifier("sounds-start")
                Button("Passer") { save(.skippedOutcome, in: result, working: working) }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("sounds-skip")
            }
            .padding(20)
        }
    }

    private static func sound() -> any PronunciationSound {
        #if DEBUG
        if AppEnvironment.fakeServer { return SilentPronunciationSound() }
        #endif
        return PronunciationAudio()
    }

    private func save(_ sounds: SoundsOutcome, in result: PlacementResult, working: String) {
        var details = result.placementDetails
        details.sounds = sounds
        result.placementDetails = details
        try? context.save()
        withAnimation { stage = .result(result, workingLevel: working) }
    }

    private func calibrationIntro(_ result: PlacementResult, working: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionCaption("Partie 3 · Conversation")
                Text("Une courte conversation")
                    .font(.serif(.title))
                Text("Les défis te placent en \(working). Pour le vérifier à l'oral, l'IA te parle à ce niveau "
                     + "et tu réponds \(CalibrationOutcome.turns) fois, sans préparer.")
                Text("Si plus de la moitié de tes phrases sont à corriger, le test te proposera le niveau "
                     + "d'en dessous. C'est toi qui valides.")
                    .foregroundStyle(StudyStyle.secondary)
                Button("Commencer la conversation") {
                    guard let service = server.conversation else { return skipCalibration(result, working: working) }
                    withAnimation { stage = .calibration(result, workingLevel: working, service) }
                }
                .buttonStyle(StudyPrimaryButtonStyle())
                .accessibilityIdentifier("calibration-start")
                Button("Passer") { skipCalibration(result, working: working) }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("calibration-skip")
            }
            .padding(20)
        }
    }

    /// Le profil de la conversation : le niveau trouvé, l'objectif de départ qu'il
    /// donnerait, et les lemmes connus, qui font simplifier les répliques trop dures.
    private func calibration(_ result: PlacementResult, working: String) -> ConversationSetup {
        let objective = PlacementCompletion.previewStart(workingLevel: working,
                                                         records: result.placementDetails.challenges, pack: pack)
        let states = (try? context.fetch(FetchDescriptor<LexemeState>())) ?? []
        let profile = ConversationProfile(
            level: working, objective: objective.map(ConversationObjective.init),
            allowedLemmas: KnownVocabulary.lemmas(pack: pack, estimate: result.lexiconEstimate, states: states))
        let intro = "Réponds \(CalibrationOutcome.turns) fois, comme tu parlerais. L'IA parle au niveau "
            + "\(working) ; tes fautes ajustent le niveau proposé."
        return ConversationSetup(profile: profile, turns: CalibrationOutcome.turns, intro: intro,
                                 onDone: { review, turns in
            finishCalibration(result, working: working, objectiveID: objective?.id, review: review, turns: turns)
        }, embedded: true)
    }

    private func finishCalibration(_ result: PlacementResult, working: String, objectiveID: String?,
                                   review: ConversationReview?, turns: Int) {
        guard let review, turns > 0 else { return skipCalibration(result, working: working) }
        let outcome = CalibrationOutcome.make(review: review, learnerSentences: turns, level: working,
                                              objectiveID: objectiveID)
        // Ce qu'il a dit, il l'a dit : les mots comptent, que le test soit validé ou non.
        try? KnownVocabulary.recordProduction(outcome.lemmasProduced, language: pack.language, ranks: pack.ranks,
                                              source: ObjectiveEvidence.Source.conversation, at: .now, in: context)
        save(outcome, in: result)
    }

    private func skipCalibration(_ result: PlacementResult, working: String) {
        save(.skipped(level: working), in: result)
    }

    private func save(_ outcome: CalibrationOutcome, in result: PlacementResult) {
        var details = result.placementDetails
        details.calibration = outcome
        result.placementDetails = details
        try? context.save()
        afterCalibration(result, working: outcome.proposedLevel)
    }

    private var intro: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionCaption("Partie 1 · Vocabulaire")
                Text("Ton vocabulaire")
                    .font(.serif(.title))
                Text("Des mots espagnols s'affichent un par un, des plus courants aux plus rares. "
                     + "Réponds « Je connais » seulement si tu sais ce que le mot veut dire.")
                Text("Certains mots sont inventés. Dire oui à un mot inventé fait baisser le score : "
                     + "dans le doute, réponds non.")
                Text("Environ 80 mots, 4 minutes. Le test s'arrête plus tôt si les mots deviennent trop rares. "
                     + "Viennent ensuite des phrases à compléter ou à traduire, corrigées par le PC.")
                    .foregroundStyle(StudyStyle.secondary)
                Button("Commencer", action: startVocabulary)
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .padding(.top, 8)
                    .accessibilityIdentifier("placement-start")
            }
            .padding(20)
        }
    }

    private func completed(level: String, start: CurriculumPack.Objective?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Niveau \(level)")
                    .font(.serif(.largeTitle))
                    .accessibilityIdentifier("placement-completed")
                if let start {
                    Text("Ton premier objectif : \(start.title)")
                        .font(.serif(.title3))
                } else {
                    Text("Tous les objectifs sont acquis.")
                        .font(.serif(.title3))
                }
                Text("La séance du jour partira de là. Tu pourras refaire le test dans les Réglages.")
                    .foregroundStyle(StudyStyle.secondary)
                Button("Fermer") { dismiss() }
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("placement-close")
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func startVocabulary() {
        stage = .vocabulary(VocabularyTestRun(pack: pack))
    }

    private func finish(_ outcome: VocabularyTest.Outcome) {
        PlacementStore.startWithVocabulary(outcome, language: pack.language, at: .now, in: context)
        withAnimation { stage = .vocabularyDone(outcome) }
    }

    private func startChallenges() {
        guard let service = server.placement,
              let draft = PlacementStore.draft(language: pack.language, in: context)
        else { return }
        let session = ChallengeSession(result: draft, pack: pack, service: service, context: context)
        withAnimation { stage = .challenges(session) }
    }

    private func validate(_ result: PlacementResult, level: String) {
        let start = try? PlacementCompletion.complete(result, workingLevel: level, pack: pack, at: .now, in: context)
        withAnimation { stage = .completed(level: level, start: start.flatMap(pack.objective)) }
    }
}

/// Un mot à la fois, deux réponses.
struct VocabularyTestView: View {
    let run: VocabularyTestRun
    let onFinish: (VocabularyTest.Outcome) -> Void

    var body: some View {
        VStack(spacing: 24) {
            HStack {
                SectionCaption("Ton vocabulaire")
                Spacer()
                Text("\(Int((run.progress * 100).rounded())) %")
                    .font(.mono(.caption, .semibold))
                    .foregroundStyle(StudyStyle.accent)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Avancement du test")
            .accessibilityValue("\(Int((run.progress * 100).rounded())) %")
            Spacer()
            Text(run.current?.text ?? "")
                .font(.custom("Fraunces-SemiBold", size: 40, relativeTo: .largeTitle))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .accessibilityIdentifier("vocab-test-word")
                // Le mot change : VoiceOver le relit.
                .id(run.answers.count)
                .transition(.opacity)
            Spacer()
            // L'un sous l'autre, pleine largeur : côte à côte, « Je ne connais pas »
            // passait sur deux lignes et les boutons n'avaient pas la même hauteur.
            VStack(spacing: 12) {
                Button("Je connais") { answer(true) }
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("vocab-test-known")
                Button {
                    answer(false)
                } label: {
                    Text("Je ne connais pas")
                        .font(.sans(.headline))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
                .accessibilityIdentifier("vocab-test-unknown")
            }
            Button("Revenir au mot précédent", systemImage: "arrow.uturn.backward") { run.undo() }
                .font(.sans(.subheadline))
                .disabled(!run.canUndo)
                .opacity(run.canUndo ? 1 : 0)
        }
        .padding(20)
        .sensoryFeedback(.selection, trigger: run.answers.count)
    }

    private func answer(_ known: Bool) {
        withAnimation(.easeOut(duration: 0.15)) { run.answer(known: known) }
        if let outcome = run.outcome { onFinish(outcome) }
    }
}

/// Le résultat du vocabulaire. Les défis viendront ensuite.
struct VocabularyResultView: View {
    let outcome: VocabularyTest.Outcome
    /// Le PC répond et juge les défis : la suite est possible.
    let serverReady: Bool
    let redo: () -> Void
    let next: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Environ \(VocabularyTest.rounded(outcome.estimate).formatted()) mots")
                        .font(.serif(.largeTitle))
                        .accessibilityIdentifier("vocab-test-estimate")
                    Text("Vocabulaire de niveau \(outcome.level)")
                        .font(.serif(.title3))
                        .foregroundStyle(StudyStyle.secondary)
                }
                Text("C'est le nombre de mots que tu reconnais parmi les 5 000 plus courants.")
                // Un pourcentage seul (« 0 % de oui ») se lisait comme le taux de oui de
                // tout le test : on compte les mots inventés en clair.
                Text(Self.pseudowordLine(outcome) + " " + Self.pseudowordMeaning(outcome))
                    .accessibilityIdentifier("vocab-test-pseudowords")
                if !outcome.isReliable {
                    Text("Beaucoup de oui aux mots inventés : l'estimation est peu sûre. "
                     + "Refais le test en ne répondant oui qu'aux mots dont tu connais le sens.")
                        .foregroundStyle(StudyStyle.ink)
                        .marginNote()
                        .accessibilityIdentifier("vocab-test-unreliable")
                }
                if serverReady {
                    Text("La suite : des phrases à compléter ou à traduire, une quinzaine, de ton niveau "
                         + "vers le haut. Le PC les corrige par paquets.")
                        .foregroundStyle(StudyStyle.secondary)
                    Button("Continuer : les défis", action: next)
                        .buttonStyle(StudyPrimaryButtonStyle())
                        .accessibilityIdentifier("placement-challenges")
                } else {
                    Label("La suite, des phrases à compléter ou à traduire, est corrigée par le PC : "
                          + "allume-le et lance le serveur. Ce résultat est gardé d'ici là.",
                          systemImage: "desktopcomputer")
                        .foregroundStyle(StudyStyle.secondary)
                }
                Button("Refaire le test de vocabulaire", systemImage: "arrow.clockwise", action: redo)
                    .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
                    .accessibilityIdentifier("vocab-test-redo")
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// « Tu n'as dit oui à aucun des 20 mots inventés. » / « Tu as dit oui à 3 mots inventés sur 20. »
    static func pseudowordLine(_ outcome: VocabularyTest.Outcome) -> String {
        let pseudo = outcome.answers.filter(\.item.isPseudoword)
        let yes = pseudo.filter(\.known).count
        switch yes {
        case 0: return "Tu n'as dit oui à aucun des \(pseudo.count) mots inventés."
        case 1: return "Tu as dit oui à 1 mot inventé sur \(pseudo.count)."
        default: return "Tu as dit oui à \(yes) mots inventés sur \(pseudo.count)."
        }
    }

    static func pseudowordMeaning(_ outcome: VocabularyTest.Outcome) -> String {
        if outcome.falseAlarmRate == 0 {
            return "Tes « Je connais » sont fiables : l'estimation n'est pas corrigée."
        }
        return "L'estimation est corrigée en conséquence : elle retire la part de oui donnés au hasard."
    }
}
