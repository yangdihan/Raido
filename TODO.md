# Short-Term TODO

## BUG 05 - Playlist Catalog Tracks Skipped

**Status:** Fixed — confirmed on iPhone by the user on 2026-10-14  
**Priority:** P1  
**Related code:** `RadioDJ/NativeMusicKitProvider.swift`, `RadioDJ/MediaLibraryViewModel.swift`

The playback queue's library-only song lookup omitted playlist tracks that were not added to the personal library. Missing songs now use the `Song` already returned in the playlist's MusicKit tracks, while library songs keep their existing playback path. The mixed playlist test included Eminence Front, Aniva Rock Lighthouse, and Carry On Wayward Son; the user confirmed the fix on iPhone. No offline download is required.

## ST01 - Language-Aware Apple TTS

**Status:** Superseded for the primary TTS path; Apple fallback retains the limitation
**Priority:** High  
**Related code:** `RadioDJ/SpeechTTSService.swift`

The default OpenRouter Gemini 3.8 Flash TTS synthesizes the mixed-language script as one multilingual utterance, replacing the planned per-language `AVSpeechSynthesizer` segmentation for normal playback. The `tts` branch containing this change is merged into `main`.

When OpenRouter TTS is unavailable, `SpeechTTSService` falls back to a single `zh-CN` `AVSpeechUtterance`, so English words may still sound unnatural on that fallback path. Revisit only if fallback pronunciation becomes a current requirement.
