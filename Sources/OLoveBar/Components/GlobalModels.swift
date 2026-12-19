@MainActor
class GlobalModels {
    static let shared = GlobalModels()
    
    lazy var appleLogoModel = AppleLogoModel()
    lazy var aerospaceModel = AerospaceModel()
    lazy var wifiModel = WiFiModel()
    lazy var batteryModel = BatteryModel.shared
    lazy var languageModel = LanguageModel()
    lazy var volumeModel = VolumeModel.shared
    lazy var activeAppModel = ActiveAppModel()
    lazy var notesModel: NotesModel = {
        let model = NotesModel()
        let config = Config.shared
        if config.notionEnabled {
            model.configureNotion(token: try? NotionCredentials.load(), dataSourceID: config.notionDataSourceID)
        }
        NotionCommentsWindowController.shared.startBackgroundSync(notesModel: model)
        return model
    }()
    lazy var calendarModel = CalendarModel()
    lazy var displayBrightnessModel = DisplayBrightnessModel.shared
    lazy var keyboardBrightnessModel = KeyboardBrightnessModel()
    lazy var playerModel = PlayerModel.shared
    
    private init() {}
}
