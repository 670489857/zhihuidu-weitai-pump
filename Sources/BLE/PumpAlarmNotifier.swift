import Foundation
import AudioToolbox
import UIKit

/// 泵端报警的本地提示：只负责声音/震动，不自动停泵、不替用户做医疗决定。
enum PumpAlarmNotifier {
    static func play(style: AlarmStyle) {
        guard style != .silent else { return }
        DispatchQueue.main.async {
            switch style {
            case .silent:
                break
            case .sound:
                AudioServicesPlaySystemSound(1005)
            case .vibrate:
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            case .soundAndVibrate:
                AudioServicesPlayAlertSound(1005)
            }
        }
    }
}
