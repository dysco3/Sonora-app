# Sonora local patch

Source: audio_service 0.18.19 from pub.dev, https://github.com/ryanheise/audio_service/tree/minor/audio_service . The original LICENSE is included.

Android AudioService.stop() now disables notification updates, explicitly removes foreground playback and releases its wake lock before deactivating the media session and requesting stopSelf(). A bound MediaBrowser can keep the service object alive after stopSelf(); cleanup must not wait for onDestroy(). Paused playback keeps its existing foreground behavior. A later play re-enters foreground state normally. Dart and Darwin plugin code are unchanged.

Keep this local path dependency when building. Native release APK tests cover exit while playing and paused, active notification/foreground removal, stored data preservation, replay and task reuse.

The v34 action slot reservation/custom Previous changes were reverted. Standard Previous/Next actions and the original Exit custom action are restored to v33 behavior. No slot-reservation extras are injected. The v33 stop cleanup above is retained.
