@preconcurrency import Foundation
import SwiftUI
import MacroAPI
import Carbon
import os

@MainActor
@LogFunctions(.Widgets([.languageModel]))
final class LanguageModel: ObservableObject {
    @Published var current: String = "EN"
    
    private struct SendableObserver: @unchecked Sendable {
        let observer: NSObjectProtocol
    }
    
    private let _observer = OSAllocatedUnfairLock<SendableObserver?>(initialState: nil)

    init() {
        update()
        let obs = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleSelectedInputSourcesChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // Double check to avoid rapid clicking bug due to async context
                guard let self else { return }
                self.update()
                do {
                    try await Task.sleep(nanoseconds: 100_000_000)
                } catch {
                    return
                }
                self.update()
                self.info("Language: \(self.current)")
            }
        }
        _observer.withLock { $0 = SendableObserver(observer: obs) }
    }

    deinit {
        let boxedObs = _observer.withLock { $0 }
        if let observer = boxedObs?.observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    private func update() {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let languages = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else {
            current = "EN"
            return
        }
        let rawLangs = Unmanaged<CFArray>.fromOpaque(languages).takeUnretainedValue()
        let langs = (rawLangs as? [String]) ?? []
        let langCode = langs.first ?? "en"
        let newLang = langCode.uppercased()
        if current != newLang {
            current = newLang
        }
    }

    func toggle() {
        guard let currentSource = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        
        guard let sourceList = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else { return }
        
        let enabledSources = sourceList.filter { source in
            guard let isEnabled = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled),
                  Unmanaged<CFBoolean>.fromOpaque(isEnabled).takeUnretainedValue() == kCFBooleanTrue,
                  let category = TISGetInputSourceProperty(source, kTISPropertyInputSourceCategory) else {
                return false
            }
            let cat = (Unmanaged<CFString>.fromOpaque(category).takeUnretainedValue() as String?) ?? ""
            return cat == kTISCategoryKeyboardInputSource as String
        }
        
        guard enabledSources.count > 1,
              let currentIndex = enabledSources.firstIndex(where: { $0 == currentSource }) else { return }
        
        let nextIndex = (currentIndex + 1) % enabledSources.count
        TISSelectInputSource(enabledSources[nextIndex])
    }
}
