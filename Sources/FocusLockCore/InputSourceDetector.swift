import Foundation
import Carbon

public struct SystemInputSourceInfo: Equatable, Sendable {
    public let sourceID: String
    public let languages: [String]
    public let isChineseIME: Bool
    public let isShuangpin: Bool
    public let detectedShuangpinScheme: PinyinScheme

    public init(
        sourceID: String,
        languages: [String],
        isChineseIME: Bool,
        isShuangpin: Bool,
        detectedShuangpinScheme: PinyinScheme
    ) {
        self.sourceID = sourceID
        self.languages = languages
        self.isChineseIME = isChineseIME
        self.isShuangpin = isShuangpin
        self.detectedShuangpinScheme = detectedShuangpinScheme
    }

    public var resolvedAutoScheme: PinyinScheme {
        isShuangpin ? detectedShuangpinScheme : .quanpin
    }
}

/// Inspects and monitors the active macOS keyboard input source via Carbon TIS
/// (always called on Main Thread per HIToolbox threading requirements).
public final class InputSourceDetector: @unchecked Sendable {
    private var observer: NSObjectProtocol?

    public init() {}

    deinit {
        stopMonitoring()
    }

    @MainActor
    public static func current() -> SystemInputSourceInfo {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return SystemInputSourceInfo(
                sourceID: "",
                languages: [],
                isChineseIME: false,
                isShuangpin: false,
                detectedShuangpinScheme: .xiaohe
            )
        }

        let sourceID: String = {
            guard let ptr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return "" }
            return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
        }()

        let modeID: String = {
            guard let ptr = TISGetInputSourceProperty(src, kTISPropertyInputModeID) else { return "" }
            return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
        }()

        let languages: [String] = {
            guard let ptr = TISGetInputSourceProperty(src, kTISPropertyInputSourceLanguages) else { return [] }
            return (Unmanaged<CFArray>.fromOpaque(ptr).takeUnretainedValue() as? [String]) ?? []
        }()

        let combinedID = (sourceID + " " + modeID).lowercased()
        let isASCIIExplicit = combinedID.contains("keylayout.abc")
            || combinedID.contains("keylayout.us")
            || combinedID.contains("keylayout.british")
            || combinedID.contains("english")

        let hasZhLang = languages.contains { $0.lowercased().hasPrefix("zh") }
        let hasChineseID = combinedID.contains("scim")
            || combinedID.contains("tcim")
            || combinedID.contains("pinyin")
            || combinedID.contains("shuangpin")
            || combinedID.contains("sogou")
            || combinedID.contains("baidu")
            || combinedID.contains("rime")
            || combinedID.contains("squirrel")
            || combinedID.contains("wetype")
            || combinedID.contains("qqinput")

        let isChinese = !isASCIIExplicit && (hasZhLang || hasChineseID)
        let isShuangpin = combinedID.contains("shuangpin")
        let scheme = detectMacOSShuangpinLayout()

        return SystemInputSourceInfo(
            sourceID: sourceID,
            languages: languages,
            isChineseIME: isChinese,
            isShuangpin: isShuangpin,
            detectedShuangpinScheme: scheme
        )
    }

    /// Reads macOS standard CoreChineseEngineFramework shuangpinLayout preference when available.
    public static func detectMacOSShuangpinLayout() -> PinyinScheme {
        guard let suite = UserDefaults(suiteName: "com.apple.inputmethod.CoreChineseEngineFramework"),
              let rawObj = suite.object(forKey: "shuangpinLayout") as? Int else {
            return .xiaohe
        }
        switch rawObj {
        case 0: return .sogou
        case 1: return .microsoft
        case 3: return .smartABC
        case 4: return .xiaohe
        case 5: return .ziranma
        case 6: return .ziguang
        default: return .xiaohe
        }
    }

    @MainActor
    public func startMonitoring(onChange: @escaping (SystemInputSourceInfo) -> Void) {
        stopMonitoring()
        let notifName = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observer = DistributedNotificationCenter.default().addObserver(
            forName: notifName,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                onChange(InputSourceDetector.current())
            }
        }
    }

    public func stopMonitoring() {
        if let obs = observer {
            DistributedNotificationCenter.default().removeObserver(obs)
            observer = nil
        }
    }
}
