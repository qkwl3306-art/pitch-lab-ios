import Foundation

enum VocalRegisterZone: String, Equatable, CaseIterable {
    case chest, speechMix, passaggio, headMix

    var label: String {
        switch self {
        case .chest: AppLanguageStore.localized("胸声支撑区")
        case .speechMix: AppLanguageStore.localized("中声咬字区")
        case .passaggio: AppLanguageStore.localized("换声衔接区")
        case .headMix: AppLanguageStore.localized("高位共鸣区")
        }
    }

    var placementTip: String {
        switch self {
        case .chest: AppLanguageStore.localized("从轻声说话的感觉起音。放松下巴，保持下肋舒展，尝试感受自然的胸口振动。")
        case .speechMix: AppLanguageStore.localized("先用轻柔的 m 找到嘴唇附近的振动，再松开下巴带出元音，气流保持均匀。")
        case .passaggio: AppLanguageStore.localized("提前轻抬软腭，把元音稍微收圆，松开下巴，用均匀气流滑过换声区。")
        case .headMix: AppLanguageStore.localized("轻抬软腭，像小声哼唱一样起音。保持下巴平稳，让声音轻轻向上延伸。")
        }
    }
}

struct PlacementAnchorCue: Equatable {
    let zone: VocalRegisterZone
    let targetNoteName: String
    let targetLyric: String?
    let zoneLabel: String
    let placementTip: String
    let intervalJumpTip: String?
}

enum PlacementSeverity: Equatable {
    case locked, adjust, warning
}

struct LivePlacementFeedback: Equatable {
    let headline: String
    let detail: String
    let severity: PlacementSeverity
}

enum VocalPlacementCoach {
    static func classifyRegister(midi: Int, vocalRange: VocalRange?) -> VocalRegisterZone {
        if let vocalRange {
            let span = Double(vocalRange.high) - Double(vocalRange.low)
            if span >= 8 {
                let position = (Double(midi) - Double(vocalRange.low)) / span
                if position < 0.35 { return .chest }
                if position < 0.68 { return .speechMix }
                if position <= 0.85 { return .passaggio }
                return .headMix
            }
        }
        switch midi {
        case ..<57: return .chest
        case 57...63: return .speechMix
        case 64...68: return .passaggio
        default: return .headMix
        }
    }

    static func anchorCue(targetMIDI: Int, previousMIDI: Int?, lyric: String?, vocalRange: VocalRange?) -> PlacementAnchorCue {
        let zone = classifyRegister(midi: targetMIDI, vocalRange: vocalRange)
        let lyric = lyric?.trimmingCharacters(in: .whitespacesAndNewlines)
        let leap = previousMIDI.map { targetMIDI - $0 } ?? 0
        let jumpTip: String?
        if leap >= 5 {
            jumpTip = AppLanguageStore.localized("上跳前稳住下肋，提前轻抬软腭。下巴保持平稳，避免用喉头把声音往上推。")
        } else if leap <= -5 {
            jumpTip = AppLanguageStore.localized("下跳时保留上一个音的轻盈共鸣，放松下巴，让音高下降时喉咙仍有空间。")
        } else {
            jumpTip = nil
        }
        return PlacementAnchorCue(zone: zone, targetNoteName: NoteMath.name(midi: targetMIDI),
                                  targetLyric: lyric?.isEmpty == false ? lyric : nil, zoneLabel: zone.label,
                                  placementTip: zone.placementTip, intervalJumpTip: jumpTip)
    }

    static func diagnoseLive(cents: Double?, closure: ClosureMetrics?, hnrDB: Double?,
                             zone: VocalRegisterZone) -> LivePlacementFeedback {
        guard let cents, cents.isFinite else {
            return LivePlacementFeedback(headline: AppLanguageStore.localized("轻轻起音"), detail: zone.placementTip, severity: .adjust)
        }
        let pressed = closure?.state == .pressed
        let breathy = closure?.state == .breathy || (hnrDB ?? closure?.hnrDB ?? .infinity) < 10
        let soften = AppLanguageStore.localized("松一下下巴和舌根，用较轻的音量保持气流。")
        let hum = AppLanguageStore.localized("先用轻柔的 m 找到嘴唇振动，再带着这份振动打开元音。")
        if abs(cents) <= 28 {
            if pressed {
                return LivePlacementFeedback(headline: AppLanguageStore.localized("音准已到 · 放松喉部"), detail: soften, severity: .adjust)
            }
            if breathy {
                return LivePlacementFeedback(headline: AppLanguageStore.localized("音准已到 · 稳住气流"), detail: hum, severity: .adjust)
            }
            return LivePlacementFeedback(headline: AppLanguageStore.localized("音准锁定"), detail: AppLanguageStore.localized("记住此刻的共鸣感，保持下巴放松、气流均匀。"), severity: .locked)
        }
        let flat = cents < 0
        if abs(cents) <= 50 {
            let headline = flat ? AppLanguageStore.localized("再往上一点") : AppLanguageStore.localized("再往下一点")
            return LivePlacementFeedback(headline: headline, detail: pressed ? soften : breathy ? hum : zone.placementTip,
                                         severity: .adjust)
        }
        if flat {
            let detail = pressed ? AppLanguageStore.localized("先松开下巴和舌根，再用轻声滑高，避免抬下巴或挤喉。")
                : AppLanguageStore.localized("稳住下肋，用轻柔的 m 向上滑到目标音，再打开元音。")
            return LivePlacementFeedback(headline: AppLanguageStore.localized("音偏低"), detail: detail, severity: .warning)
        }
        let detail = pressed ? AppLanguageStore.localized("减轻音量，松开咬紧的下巴，让音高随均匀的气流落回目标。")
            : AppLanguageStore.localized("放慢呼气，保留轻盈的哼声，缓缓滑低到目标音。")
        return LivePlacementFeedback(headline: AppLanguageStore.localized("音偏高"), detail: detail, severity: .warning)
    }
}
