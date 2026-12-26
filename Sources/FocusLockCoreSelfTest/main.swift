import Foundation
import CoreGraphics
import Carbon.HIToolbox
import FocusLockCore

var passed = 0
var failed = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: \(message)\n", stderr)
    }
}

print("=== FocusLockCoreSelfTest ===")

// 1. Coordinate conversion (AppKit <-> Quartz, single & multi-display)
do {
    let primaryH: CGFloat = 900
    let appKitTopLeft = CGRect(x: 100, y: 800, width: 200, height: 50) // top edge at 850 -> Quartz y=50
    let quartz = FocusGeometry.appKitToQuartz(rect: appKitTopLeft, primaryScreenHeight: primaryH)
    expect(quartz == CGRect(x: 100, y: 50, width: 200, height: 50), "AppKit to Quartz rect conversion")

    let roundTrip = FocusGeometry.quartzToAppKit(rect: quartz, primaryScreenHeight: primaryH)
    expect(roundTrip == appKitTopLeft, "Quartz back to AppKit round-trip")

    let ptQ = CGPoint(x: 320, y: 120)
    let ptA = FocusGeometry.quartzPointToAppKit(point: ptQ, primaryScreenHeight: primaryH)
    expect(ptA == CGPoint(x: 320, y: 780), "Quartz point to AppKit")
    expect(FocusGeometry.appKitPointToQuartz(point: ptA, primaryScreenHeight: primaryH) == ptQ, "AppKit point to Quartz round-trip")

    // Secondary screen stacked above primary (AppKit y = 900..1980 -> Quartz y = -1080..0)
    let upperDisplay = CGRect(x: 0, y: 900, width: 1920, height: 1080)
    let upperQ = FocusGeometry.appKitToQuartz(rect: upperDisplay, primaryScreenHeight: primaryH)
    expect(upperQ == CGRect(x: 0, y: -1080, width: 1920, height: 1080), "Multi-monitor upper display Quartz rect")

    let screens = [
        ScreenMetrics(
            frameAppKit: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrameAppKit: CGRect(x: 0, y: 60, width: 1440, height: 802) // 38pt notch menu bar
        )
    ]
    expect(FocusGeometry.isPointInMenuBar(quartzPoint: CGPoint(x: 500, y: 18), screens: screens, primaryScreenHeight: 900), "Point at y=18 is inside menu bar")
    expect(!FocusGeometry.isPointInMenuBar(quartzPoint: CGPoint(x: 500, y: 60), screens: screens, primaryScreenHeight: 900), "Point at y=60 is below menu bar")

    let clamped = FocusGeometry.clampedOrigin(
        origin: CGPoint(x: -50, y: 999),
        size: CGSize(width: 400, height: 44),
        within: CGRect(x: 0, y: 60, width: 1440, height: 802),
        margin: 8
    )
    expect(clamped.x == 8 && clamped.y == 810, "Clamped HUD origin stays inside visible frame")
}

// 2. HUD Hit-Testing Snapshot
do {
    var hud = HUDGeometrySnapshot()
    hud.capsuleFrameQuartz = CGRect(x: 400, y: 40, width: 500, height: 44)
    hud.hitZones = [
        HUDHitZone(rectQuartz: CGRect(x: 840, y: 47, width: 54, height: 30), action: .unlock),
        HUDHitZone(rectQuartz: CGRect(x: 740, y: 47, width: 34, height: 30), action: .toggleChineseBridge)
    ]
    expect(hud.contains(CGPoint(x: 420, y: 60)), "HUD contains drag area")
    expect(!hud.contains(CGPoint(x: 100, y: 200)), "HUD rejects outside point")
    expect(hud.hitAction(at: CGPoint(x: 860, y: 60)) == .unlock, "HUD hit-tests unlock button")
    expect(hud.hitAction(at: CGPoint(x: 755, y: 60)) == .toggleChineseBridge, "HUD hit-tests Chinese bridge toggle")
    expect(hud.hitAction(at: CGPoint(x: 420, y: 60)) == nil, "HUD drag area has no button action")
}

// 3. Shortcut Classifier & Focus-Steal Blocker
do {
    let policy = LockPolicy()
    // Emergency Unlock: Ctrl+Opt+Cmd+L
    let unlockFlags: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
    expect(
        ShortcutClassifier.classify(keyCode: UInt16(kVK_ANSI_L), flags: unlockFlags, target: .lockedApp, policy: policy) == .emergencyUnlock,
        "Ctrl+Opt+Cmd+L triggers emergency unlock on lockedApp"
    )
    expect(
        ShortcutClassifier.classify(keyCode: UInt16(kVK_ANSI_L), flags: unlockFlags, target: .backgroundApp(pid: 99, name: "Notes", windowID: 1), policy: policy) == .emergencyUnlock,
        "Ctrl+Opt+Cmd+L triggers emergency unlock on backgroundApp"
    )

    // Cycle BG window: Ctrl+Opt+Tab
    expect(
        ShortcutClassifier.classify(keyCode: UInt16(kVK_Tab), flags: [.maskControl, .maskAlternate], target: .lockedApp, policy: policy) == .cycleBackgroundWindow,
        "Ctrl+Opt+Tab triggers cycleBackgroundWindow"
    )

    // Toggle Chinese bridge: Ctrl+Opt+Space
    expect(
        ShortcutClassifier.classify(keyCode: UInt16(kVK_Space), flags: [.maskControl, .maskAlternate], target: .backgroundApp(pid: 99, name: "Notes", windowID: 1), policy: policy) == .toggleChineseBridge,
        "Ctrl+Opt+Space triggers toggleChineseBridge"
    )

    // Block Cmd+Tab
    if case .blockFocusSteal = ShortcutClassifier.classify(keyCode: UInt16(kVK_Tab), flags: .maskCommand, target: .lockedApp, policy: policy) {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: Cmd+Tab should be blocked\n", stderr)
    }

    // Block Cmd+Space (Spotlight)
    if case .blockFocusSteal = ShortcutClassifier.classify(keyCode: UInt16(kVK_Space), flags: .maskCommand, target: .lockedApp, policy: policy) {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: Cmd+Space should be blocked\n", stderr)
    }

    // Block Cmd+H and Cmd+Q when targeting lockedApp, but ALLOW Cmd+C / Cmd+V on backgroundApp
    if case .blockFocusSteal = ShortcutClassifier.classify(keyCode: UInt16(kVK_ANSI_H), flags: .maskCommand, target: .lockedApp, policy: policy) {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: Cmd+H on lockedApp should be blocked\n", stderr)
    }
    if case .blockFocusSteal = ShortcutClassifier.classify(keyCode: UInt16(kVK_ANSI_Q), flags: .maskCommand, target: .lockedApp, policy: policy) {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: Cmd+Q on lockedApp should be blocked\n", stderr)
    }

    expect(
        ShortcutClassifier.classify(keyCode: UInt16(kVK_ANSI_C), flags: .maskCommand, target: .backgroundApp(pid: 99, name: "Notes", windowID: 1), policy: policy) == .passOrRoute,
        "Cmd+C on backgroundApp should passOrRoute to background PID"
    )
    expect(
        ShortcutClassifier.classify(keyCode: UInt16(kVK_ANSI_H), flags: .maskCommand, target: .backgroundApp(pid: 99, name: "Notes", windowID: 1), policy: policy) == .passOrRoute,
        "Cmd+H on backgroundApp is routed to backgroundApp, not blocked as lockedApp hide"
    )
}

// 4. Offline Pinyin Lexicon & Syllable Segmentation Engine
do {
    let lexiconURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Resources/pinyin_lexicon.tsv")
    let engine = PinyinEngine(lexiconURL: lexiconURL, persistBoost: false)
    expect(engine.loadedEntryCount > 20000, "Loaded full offline Pinyin lexicon (\(engine.loadedEntryCount) entries)")

    let seg1 = engine.segmentSyllables("jiaodiansuoding")
    expect(seg1 == ["jiao", "dian", "suo", "ding"], "DP segments jiaodiansuoding -> \(seg1)")

    let (disp1, cands1) = engine.query("jiaodiansuoding")
    expect(disp1 == "jiao'dian'suo'ding", "Formatted segmented display matches")
    expect(cands1.first?.text == "焦点锁定", "Top candidate for jiaodiansuoding is 焦点锁定 (got \(cands1.first?.text ?? "nil"))")

    let (_, cands2) = engine.query("nihao")
    expect(cands2.first?.text == "你好", "Top candidate for nihao is 你好 (got \(cands2.first?.text ?? "nil"))")

    // Initial-consonant 简拼 test
    let (_, candsAbbr) = engine.query("jdsd")
    expect(candsAbbr.contains(where: { $0.text == "焦点锁定" }), "Abbreviation jdsd finds 焦点锁定")

    let (_, candsNH) = engine.query("nh")
    expect(candsNH.contains(where: { $0.text == "你好" }), "Abbreviation nh finds 你好")

    // Composed multi-syllable phrase not in exact table
    let (disp3, cands3) = engine.query("woyaoceshi")
    expect(disp3 == "wo'yao'ce'shi", "DP segments woyaoceshi -> \(disp3)")
    expect(!cands3.isEmpty, "Multi-syllable unknown phrase still produces composed candidates")

    // Punctuation mapping
    expect(PinyinEngine.chinesePunctuation(for: ",") == "，", "Comma maps to Chinese comma")
    expect(PinyinEngine.chinesePunctuation(for: ".") == "。", "Period maps to Chinese period")
    expect(PinyinEngine.chinesePunctuation(for: "?") == "？", "Question mark maps to Chinese question mark")

    // 5. Shuangpin (双拼) decoding tests (Xiaohe, Ziranma, Microsoft/Sogou)
    let (_, spWo) = engine.query("wo", scheme: .xiaohe)
    expect(spWo.first?.text == "我" && spWo.first?.matchedLength == 2, "Xiaohe 'wo' -> 我 (len=2)")

    let (dispNH, spNH) = engine.query("nihc", scheme: .xiaohe)
    expect(dispNH == "ni'hao", "Xiaohe 'nihc' displays ni'hao (got \(dispNH))")
    expect(spNH.first?.text == "你好" && spNH.first?.matchedLength == 4, "Xiaohe 'nihc' -> 你好 (len=4)")

    let (dispZW, spZW) = engine.query("vswf", scheme: .xiaohe)
    expect(dispZW == "zhong'wen", "Xiaohe 'vswf' displays zhong'wen (got \(dispZW))")
    expect(spZW.first?.text == "中文", "Xiaohe 'vswf' -> 中文 (got \(spZW.first?.text ?? "nil"))")

    let (dispJD, spJD) = engine.query("jndmsodk", scheme: .xiaohe)
    expect(dispJD == "jiao'dian'suo'ding", "Xiaohe 'jndmsodk' displays jiao'dian'suo'ding (got \(dispJD))")
    expect(spJD.first?.text == "焦点锁定" && spJD.first?.matchedLength == 8, "Xiaohe 'jndmsodk' -> 焦点锁定")

    let (_, spZrm) = engine.query("nihk", scheme: .ziranma)
    expect(spZrm.first?.text == "你好", "Ziranma 'nihk' -> 你好 (got \(spZrm.first?.text ?? "nil"))")

    let (_, spZero) = engine.query("ai", scheme: .xiaohe)
    expect(spZero.contains(where: { $0.text == "爱" }), "Xiaohe zero-initial 'ai' finds 爱")
}

print("Passed: \(passed), Failed: \(failed)")
if failed > 0 {
    exit(1)
}
