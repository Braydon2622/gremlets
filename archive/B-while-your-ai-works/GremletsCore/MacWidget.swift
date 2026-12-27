import Foundation

/// What the Mac app and its desktop widget (macwidget/) agree on. The app writes the latest `WidgetSnapshot` as
/// JSON into the App Group folder (~/Library/Group Containers/<group>/); the widget, which is sandboxed, reads it
/// from there. The group carries the Developer ID team prefix, which on macOS needs no provisioning profile.
public enum MacWidget {
    public static let group = "3X47URKK6N.com.braydonhart.gremlets"
    /// The widget's kind, for WidgetCenter reloads.
    public static let kind = "GremletsMacWidget"
    public static let file = "widget-snapshot.json"
    /// The desktop widget's "show me this session" tap: `{"session": "s3", "at": <unix seconds>}`.
    public static let showFile = "show-session.json"
}
