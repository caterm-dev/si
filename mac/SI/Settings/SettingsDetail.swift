import SwiftUI

struct SettingsDetail: View {
    let page: SettingsPage
    let settings: LanguageSettings
    let updater: AppUpdater
    let applicationMemory: ApplicationMemorySettings
    let sentenceLearning: SentenceLearningSettings

    var body: some View {
        switch page {
        case .notes:
            Button(L10n.text("Open Secure Notes")) { NotesWindow.shared.open() }
        case .quickCommands:
            QuickCommandsSettingsPage(settings: settings)
        case .wordEditing:
            WordEditingSettingsPage(settings: settings)
        case .typing:
            TypingSettingsPage(settings: settings)
        case .phrases:
            UserDictionarySection(dictionary: sentenceLearning)
        case .learning:
            ApplicationMemorySection(settings: applicationMemory)
        case .appLearning:
            AppLearningSettingsPage()
        case .interface:
            UISettingsPage(settings: .shared)
        case .punctuation:
            PunctuationSettingsPage(settings: settings)
        case .permissions:
            ExperimentPermissionsSection()
        case .about:
            AboutSettingsPage(updater: updater)
        }
    }
}
