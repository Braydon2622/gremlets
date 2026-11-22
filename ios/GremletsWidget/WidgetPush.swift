import WidgetKit
import GremletsCore

/// The Home Screen widget's push token (iOS 26): the Mac sends a "content changed" push to it right after posting a
/// new note, so the widget redraws within seconds instead of on iOS's 15-minute schedule.
struct GremletsPushHandler: WidgetPushHandler {
    init() {}

    func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {
        let hex = pushInfo.token.hexString
        Task { await PhoneSender.update(widget: hex) }
    }
}
