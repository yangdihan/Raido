# Short-Term TODO

## BUG 05 - Playlist Catalog Tracks Skipped

**Status:** Fixed — confirmed on iPhone by the user on 2026-10-14  
**Priority:** P1  
**Related code:** `RadioDJ/NativeMusicKitProvider.swift`, `RadioDJ/MediaLibraryViewModel.swift`

The playback queue's library-only song lookup omitted playlist tracks that were not added to the personal library. Missing songs now use the `Song` already returned in the playlist's MusicKit tracks, while library songs keep their existing playback path. The mixed playlist test included Eminence Front, Aniva Rock Lighthouse, and Carry On Wayward Son; the user confirmed the fix on iPhone. No offline download is required.

## ST01 - Language-Aware Apple TTS

**Status:** Superseded by OpenRouter Gemini TTS on the `tts` branch
**Priority:** High  
**Related code:** `RadioDJ/SpeechTTSService.swift`

**Canonical behavior:** [F01 language-aware speech synthesis](BACKLOG.md#f01---dj-personality--configuration-includes-f10). This remains a near-term implementation task; the backlog entry records the behavior and cross-cutting requirements.

### Problem

The former Apple speech implementation assigned `zh-CN` to the entire `AVSpeechUtterance`. The OpenRouter TTS voices synthesize the whole mixed-language script, so this Apple-specific fix no longer applies.

### Required Behavior

- Use a Chinese-language `AVSpeechSynthesisVoice` for Chinese text.
- Switch to an English-language voice for English text.
- For mixed Chinese/English commentary, split text into language-appropriate utterances and speak them in the original order.
- Preserve original English names and keep transitions between languages natural.
- Keep completion and cancellation handling correct across the full commentary, so music ducking lasts until all segments finish.

### Acceptance Checks

- Chinese-only commentary uses the Chinese voice.
- English-only commentary uses the English voice.
- Mixed commentary switches voices for English song, artist, and album names and then returns to Chinese.
- Finishing or cancelling segmented commentary correctly ends the narration session.
