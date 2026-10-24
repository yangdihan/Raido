# Radio DJ

Radio DJ is a native iOS validation app for reading the Apple Music library on a real iPhone. The MacBook is only used to build, sign, install, and debug the app in Xcode. There is no Simulator data source and no local API service.

Long-term post-MVP ideas are tracked in [BACKLOG.md](BACKLOG.md). Those features should not be implemented during MVP work unless explicitly requested.

Short-term fixes and improvements are tracked in [TODO.md](TODO.md).

## Current Scope

- Request MusicKit and MediaPlayer permissions.
- Read Apple Music cloud-library playlists with `MusicLibraryRequest<Playlist>`.
- List playlists, artists, and albums first; load a collection's tracks when it is opened.
- Select a playlist and show its songs.
- Show current and next song metadata in the debug section.
- Play the selected playlist with `ApplicationMusicPlayer` and show live playback status and position.
- Generate a transition script after the current/next song pair remains stable for five seconds with OpenRouter, Gemini 3.8 Flash as the preferred model, GPT-5 Mini as a fallback, and web search.
- Generate the active DJ script's voice with Gemini 3.8 Flash TTS through OpenRouter and play the returned audio.
- Optionally trigger the active script automatically at the estimated transition time.
- Optionally test the experimental precision-fade backend on a real iPhone.
- Show MusicKit authorization, Apple Music subscription, cloud-library, song ID, title, artist, and duration status in the UI.

## First-Time iPhone Setup

1. Connect the iPhone to the MacBook with a USB-C cable.
2. Unlock the iPhone and tap `Trust` if iOS asks whether to trust this Mac.
3. Open `RadioDJ.xcodeproj` in Xcode.
4. Select the `RadioDJ` scheme and choose the connected iPhone as the run destination.
5. Select the blue `RadioDJ` project item, then the `RadioDJ` target and `Signing & Capabilities`.
6. Leave `Automatically manage signing` enabled and choose your Apple ID team. Add the Apple ID in `Xcode > Settings > Accounts` if needed.
7. If the bundle identifier is unavailable, change `com.dihanyang.RadioDJ` to a unique identifier.
8. Press the Run button. If iOS asks for Developer Mode, enable it in Settings, restart the iPhone, and run again.

The project includes the Apple Music usage description. For a paid Apple Developer team, make sure the App ID for the bundle identifier has the `MusicKit` service enabled in Apple Developer > Certificates, Identifiers & Profiles > Identifiers > App ID > App Services. Xcode then creates the appropriate signing profile for the iPhone.

## Test Flow

1. On the iPhone, open Apple Music first and confirm the subscription account can play music.
2. Accept any Apple Music privacy, terms, or account prompt.
3. Launch Radio DJ from Xcode.
4. Tap `Connect` and grant Media & Apple Music access.
5. Confirm `Data Source` is `Native MusicKit` and `Authorization` is `Authorized`.
6. Confirm the subscription line includes `Can play catalog` and `Cloud library on`.
7. Open a playlist or album and wait for its song list to load.
8. Tap a song. The persistent Now Playing area should show the selected song as `Current` and the following song as `Next`, including song ID, title, artist, and duration.
9. Leave `Precision fade playback (experimental)` off and tap `Play`. Confirm that the Apple Music song starts, the status changes to `Playing`, and the position counter advances.
10. Use `Pause`, `Previous`, and `Next` to verify the queue controls. The `Current` and `Next` rows should update after a track change.

## Troubleshooting

If the app reports `privacy acknowledgement required`, open Apple Music on the same iPhone, sign in under `Settings > Apple Account > Media & Purchases` if prompted, accept the Apple Music privacy or terms screen, then return to Radio DJ and tap `Refresh`.

If MusicKit says no account is signed in, the Apple Music subscription may belong to a different Media & Purchases account than the one currently active on the iPhone. Native MusicKit follows the Apple Music account active on that device; it does not use the Mac's account or a local proxy.

The old MediaPlayer counts remain only as diagnostics. They can show a small number of playlists or zero songs while MusicKit correctly shows the cloud library.

## DJ Script Test

Select the K-DST playlist and choose a song that has a next song. The prepared K-DST dictionary remains as a historical sample file but is excluded from the app target, so it cannot supply runtime scripts. After a current/next pair remains stable for five seconds, the app calls OpenRouter, displays the generated script in Now Playing, and caches that API result for pause/resume. Leave `Automatic DJ voice` enabled and keep the playlist playing. The app estimates the speech duration and schedules the transition so roughly 70 percent of the script overlaps the current song and 30 percent overlaps the next song. With the default MusicKit backend, Apple controls the music transition; the app does not have a supported public API for per-app volume control.

List mode is temporarily disabled by `MediaLibraryViewModel.listModeEnabled`. Its batch generation, prompt, and cache code remain in the project, but the controls are hidden and runtime generation and cache lookup are blocked. Sequential and shuffle playback currently generate scripts one transition at a time.

After the selected playlist or album has played continuously for 15 seconds, the app analyzes the collection in parallel with artist research. Starting from a later song also triggers the analysis. Playlist analysis uses its name, full track list, and any Apple Music playlist description. It prefers the full `standardDescription`, falls back to `shortDescription`, and checks the catalog version when a library playlist has a catalog ID so the full description and curator type can be recovered. Apple editorial text is treated as primary evidence of the playlist's curation theme. Album analysis uses web search for sourced background. If the analysis finds usable context, each later script request uses a fresh random seed to decide whether to append the theme information and point-of-theme instruction to the User Prompt, according to `DJCollectionThemePolicy.inclusionProbability`. `Home` shows whether the collection information was recognized and whether the API returned. The `Prompt` tab shows the latest script request's theme decision, random seed, and separate System and User Prompts; the System Prompt contains personality and output rules, while the User Prompt contains song information and any selected theme instruction. Switching collections cancels the old analysis. Playback checks that its MusicKit queue belongs to the selected collection before starting, and album/song matching accommodates library and catalog IDs.

Artist introductions use a separate seeded decision. In a mixed-artist collection, a transition to a different creator may add an instruction to introduce either the previous or upcoming artist or composer. After an introduction is drawn, a second seeded 50/50 decision selects which of the two songs to describe. Artist and composer credits are counted independently across the whole collection; when either name appears on at least 75% of two or more songs, the 15-second playback gate starts one web-backed biography request. The request sends the person's name and role, without the track list, and caches the resulting biography in memory. If the selected song belongs to that creator, the complete cached biography is appended to the script User Prompt. The two introduction probabilities are defined in `DJArtistFocusPolicy`. The `Prompt` tab shows the introduction decision and seed separately from the collection theme decision. Switching collections cancels pending research; reselecting the same collection reuses its cached biography.

Song metadata carries MusicKit composer and genre fields into the script User Prompt. When both Artist and Composer reach the collection threshold, classical music and film scores favor the Composer; the recording Artist remains distinct. Missing composer credits are marked as unavailable and must be verified before the DJ names a composer.

When a script request includes an Artist instruction, a collection theme instruction, or both, its talkativeness target and allowed character bounds are multiplied by `DJCommentaryPrompt.pointOfThemeLengthMultiplier` (1.618), rounded to whole characters. The multiplier applies once even when both instructions are included. Batch validation uses the same expanded bounds as the batch System Prompt. The `Prompt` tab shows the most recent actual request and its length decision.

## OpenRouter Test

OpenRouter generation starts automatically whenever a new current/next pair becomes active. Debug builds can use `OPENROUTER_API_KEY` from the ignored root `.env` file as a test default. The default is embedded only in the Debug app bundle, so it must never be used for distribution. A key saved from the app is stored in the iPhone Keychain and takes priority over the Debug default.

1. Build the Debug configuration with `OPENROUTER_API_KEY=...` in the root `.env`, or open the `Metadata` tab and paste a different key.
2. To override the Debug default, tap `Save Key`; the saved Keychain value takes priority on future launches.
3. Select a playlist and song so both `Current` and `Next` are visible.
4. Watch the automatic `Prompt sent`, `Waiting for response`, and `台词 generated` request states in Now Playing. Use `Regenerate with OpenRouter` only when you want another result for the same pair.
5. When generation finishes, review the API-generated script and estimated duration directly in Now Playing.
6. In `Metadata > DJ Voice`, select a model and voice if desired. The default is Gemini 3.8 Flash TTS with `Gacrux`. Edit the delivery instructions there to guide emotion and pacing. Tap `Speak DJ Script` for an immediate check, or leave `Automatic DJ voice` enabled to test it at the transition.

The request prefers `google/gemini-3.8-flash`, lists `openai/gpt-5-mini` as an OpenRouter model fallback for upstream errors such as HTTP 429, and uses OpenRouter's `openrouter:web_search` server tool. Each generated script is cached for that song pair for the remainder of the current app session, preventing pause/resume from producing duplicate requests.

The voice uses OpenRouter's `/api/v1/audio/speech` endpoint. Gemini 3.8 Flash TTS uses `Gacrux` and sends the editable delivery text in the `instructions` parameter. The default instructions ask for a mature Mandarin female radio presenter with a slightly lower, gently husky delivery and a brisker pace; these are style guidance, not guaranteed acoustic controls. OpenRouter currently returns Gemini TTS audio only as 24 kHz mono, 16-bit PCM; the app wraps the PCM in a WAV header for playback. Qwen-Audio-3.0 Flash/Plus and their listed voices remain selectable with the same OpenRouter key and still use MP3, but they do not receive the Gemini delivery instructions. `guyunshu_v3.1` is not available through OpenRouter's current Qwen TTS models. With Automatic DJ voice enabled, the app prepares audio for the current song's next transition only while that song is playing and uses the resulting audio duration for the start countdown. It never synthesizes the full batch ahead of playback. If preparation is still in progress when the countdown ends, playback waits for it. When OpenRouter TTS fails or has no key, the app uses AVSpeechSynthesizer for that script.

To test the development-only precision path, enable `Precision fade playback (experimental)` before pressing `Play`. This path requires catalog store IDs and may show an error for cloud-library items. It uses a deprecated runtime volume bridge and must not be treated as production-ready until it has been tested on the target iPhone and iOS version.

## Next Scope

On iOS versions that support it, the default backend enables MusicKit's native crossfade. The `Precision fade playback (experimental)` switch tests the older application music player and a development-only runtime bridge to its deprecated volume property; it may not work for every iOS version, library item, or account and is not the production path yet. The remaining work is to validate this backend on the target iPhone and then choose the production playback path.
