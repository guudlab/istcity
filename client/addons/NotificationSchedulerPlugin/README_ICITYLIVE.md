# Notification Scheduler plugin (third party)

Local notifications for the iOS build (architecture §20.5, ROADMAP 7.6). Approved by Kaan with
the Phase 7 plan (PR 69).

- Source: https://github.com/godot-mobile-plugins/godot-notification-scheduler (formerly
  `cengiz-pz/godot-ios-notification-scheduler-plugin`), release **v6.0**,
  `NotificationSchedulerPlugin-iOS-v6.0.zip`. Built upstream against Godot 4.7.
- Licence: MIT (`LICENSE` in this folder).
- Files copied unmodified: `addons/NotificationSchedulerPlugin/` (editor export plugin and
  GDScript wrapper), `addons/GMPShared/GmpLogger.gd` and `SpmDependency.gd` (used by the export
  plugin), `ios/plugins/NotificationSchedulerPlugin.gdip` and the debug/release
  `.xcframework` static libraries. The upstream GMP menu editor plugin is left out.
- The game does not use the GDScript wrapper at runtime: `src/engagement/phone_notifications.gd`
  talks to the `NotificationSchedulerPlugin` singleton directly and does nothing without it.
  These addon folders are excluded from the export (`export_presets.cfg`).
- To update: download the new `-iOS-` release zip and replace the files above.
