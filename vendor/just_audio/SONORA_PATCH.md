# Sonora local change

Based on just_audio 0.10.6, with the upstream LICENSE retained. The Dart
AudioPlayer constructor adds `handleBecomingNoisyEvents` (default true). When
false, only the built-in becoming-noisy subscription is skipped. Existing
audio focus/interruption handling and native Android/Darwin code are unchanged.

Sonora sets this option to false and owns one service-level subscription. This
allows its saved disconnect preference to apply immediately and pauses both
decks during a crossfade. Other callers retain the upstream default behavior.

The package lint configuration also suppresses `use_super_parameters` for the
unchanged upstream constructors under Sonora's newer Flutter lint set.
