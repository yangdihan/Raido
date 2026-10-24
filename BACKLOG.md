# AI Radio DJ - Post-MVP Feature Backlog v0.3

## Project Context

AI Radio DJ is an iOS app that uses MusicKit to play music from the user's existing Apple Music subscription and playlists.

The app generates contextual AI DJ commentary between songs, using an LLM for script generation and TTS for narration.

### MVP Scope

The initial MVP is for personal use only:

- Play existing Apple Music playlists through MusicKit.
- Access the playback queue and identify upcoming songs.
- Generate Chinese DJ commentary using OpenRouter.
- Preserve original English song, artist, and album names.
- Use Apple's on-device TTS (`AVSpeechSynthesizer`).
- Duck music volume during commentary.
- No advertising, subscriptions, or multi-user infrastructure.

The following features are post-MVP enhancements. Do not implement them during MVP development unless explicitly requested.

## Feature Index

| Active ID | Feature | Status | Includes |
| --------- | ------- | ------ | -------- |
| F01 | DJ personality and configuration | Complete | F08 talkativeness/intervention policy; F10 personality radar and prompt modules |
| F09 | Playlist and long-form narrative planning | In Progress; F03 is next | Album/concert/curated-list awareness and F09-B batch scripts |
| F05 | Free AI infrastructure | Planned | Provider and cost options |
| F07 | Dual DJ dialogue | Planned | Two personalities and speaker-aware scripts |
| F04 | Ambient and community stories | Next | Quiet listening and sourced stories |
| F02 | Mid-song commentary | Planned | Instrumental opportunity detection |
| F06 | Advertising-supported service | Planned | Conditional business model |
| F11 | Cross-collection DJ script reuse | Planned | Reuse generated scripts when returning to a collection |

F03, F08, and F10 remain stable reference IDs, but their requirements are maintained under F09 or F01 as indicated above. F09-B remains a named part of F09. No feature scope is removed by this consolidation.

## F01 - DJ Personality & Configuration (includes F08 and F10)

**Status:** Complete  
**Priority:** High  
**Complexity:** Medium  
**Suggested Release:** V1.1  
**Dependencies:** MVP prompt generation system, persistent user preferences

### Description

Allow users to select different DJ personalities or create their own.

Each DJ can have:

- Name and fictional backstory
- Personality traits
- Musical interests and expertise
- Humor style
- Speaking style and vocabulary
- Default TTS voice, speed, and pitch

The primary OpenRouter Gemini TTS path synthesizes mixed-language commentary as one multilingual utterance. The Apple `AVSpeechSynthesizer` fallback still uses a single `zh-CN` voice, so English pronunciation may remain unnatural if the primary TTS is unavailable; see the current status of ST01 in `TODO.md`.

Example personalities:

- Knowledgeable, humorous music enthusiast
- Veteran 1970s rock radio host
- Serious music historian
- Sarcastic late-night radio DJ

DJ personality should influence not only wording but also musical interpretation and commentary style.

Include **Talkativeness** as a personality dimension that controls how often the DJ chooses to speak. At the lowest setting, the policy may probabilistically skip generating a script for a transition, allowing songs to play continuously. Higher settings should increase the likelihood of commentary. Keep the probability mapping configurable and coordinate it with F09's session plan so silence is intentional and varied rather than an arbitrary failure to speak.

Talkativeness decides whether a script is generated. This is distinct from F10's per-trait prompt reinforcement probabilities, which decide whether to add an optional style instruction (such as extra humor) after a script has been selected for generation.

### Technical Considerations

- Store personality configurations as structured profiles.
- Inject profiles into the LLM system prompt.
- Keep personality definitions independent of the LLM provider.
- Support future sharing/importing of DJ profiles.
- Consider expressive TTS controls in later versions.
- Keep language detection and utterance sequencing in the TTS service; completion, cancellation, and music ducking must cover the complete multi-segment utterance.
- Evaluate Talkativeness in the policy layer before making an LLM request; a skipped intervention should not generate a script.

### F10 - Personality Radar & Prompt Modules

Provide a radar-chart editor with continuous controls for personality dimensions and immediate visual feedback. Map each control to one of three internal levels: Low, Medium, or High. High music expertise, for example, should emphasize history, production, and genre knowledge; Low should favor accessible descriptions. Store normalized values separately from prompt text, and allow presets in a later iteration.

The base persona applies to every generation. Optional prompt modules reinforce individual traits with configurable trigger probabilities, initially 20% (Low), 50% (Medium), and 80% (High). A module not selected for a commentary does not remove the underlying trait. Define stable dimensions and level mappings, keep modules independently testable, and include the resolved and triggered modules in generation diagnostics. Keep probability sampling seedable for testing and batch planning. The profile format should support two DJs in F07.

The intervention probability for Talkativeness is separate from these style-reinforcement probabilities and may result in no script being generated for the current transition.

### F08 - Talkativeness & Randomized DJ Interventions

F08 is consolidated into F01 as the Talkativeness personality dimension. Retain this section as a stable reference for older notes and planning artifacts.

Do not require DJ commentary between every pair of songs. Talkativeness introduces controlled variability so some tracks play continuously and the DJ appears at natural intervals. Reduce the chance of speaking when tracks flow together, follow an intentional album sequence, or use seamless transitions; increase it for clear changes in genre, mood, era, artist, or listening context.

Apply the same policy to single-DJ and dual-DJ modes. Keep probability selection reproducible through an injectable or seedable random source, and let F09's session plan coordinate silence and avoid arbitrary long gaps.

## F02 - Mid-Song Commentary / Instrumental Break Detection

**Priority:** Medium  
**Complexity:** High  
**Suggested Release:** V2  
**Dependencies:**

- Reliable playback timing
- Audio ducking
- Commentary scheduling engine
- Instrumental section detection or external timing metadata

### Description

Allow the DJ to speak briefly during suitable instrumental sections within a song, rather than exclusively between songs.

Potential opportunities:

- Extended instrumental breaks
- Guitar solos
- Long intros
- Outros
- Instrumental transitions

The DJ might share musical trivia, historical context, or a short personal observation.

### Technical Considerations

- Investigate external song structure metadata.
- Explore audio analysis and instrumental section detection.
- Determine whether MusicKit playback restrictions permit the required analysis and synchronization.
- Avoid interrupting vocals or emotionally significant passages.
- Keep commentary short and context-sensitive.
- Support disabling mid-song commentary entirely.

The feature should prioritize musical continuity over maximizing commentary frequency.

## F04 - Ambient Music & Community Stories

**Status:** Next Priority
**Priority:** High
**Complexity:** Medium-High  
**Suggested Release:** Next development phase
**Dependencies:**

- Music genre/context classification
- External content retrieval
- Commentary frequency controls
- Source validation and attribution

### Description

Adapt DJ behavior for ambient, drone, atmospheric, and other music that typically benefits from minimal interruption.

For obscure independent musicians, conventional biographical or historical information may be unavailable.

Instead, the DJ could discover relevant listener experiences and personal stories from online communities.

### Potential Sources

- YouTube comments on corresponding music videos
- Comments on long-form ambient music compilations
- Music community discussions
- Artist-provided descriptions

### Expected Behavior

- Detect playlists where frequent commentary is undesirable.
- Offer silent or very-low-frequency commentary modes.
- Search for meaningful listener stories when appropriate.
- Share interesting experiences, memories, or reflections.
- Clearly distinguish documented listener experiences from fictional DJ commentary.

### Technical Considerations

- Match Apple Music tracks with corresponding YouTube videos.
- Retrieve comments through permitted APIs.
- Filter spam, irrelevant comments, and unreliable claims.
- Respect privacy, attribution, and platform API policies.
- Cache retrieved material to reduce repeated requests.
- Never fabricate real listener testimonials.
- Reuse F01's Talkativeness and quiet-mode controls instead of building a separate ambient scheduling policy.

## F05 - Free AI Infrastructure / Bring Your Own AI

**Priority:** High  
**Complexity:** Medium-High  
**Suggested Release:** V1.5  
**Dependencies:**

- Stable LLM provider abstraction
- TTS provider abstraction
- AI generation quality benchmarks

### Description

Explore ways to provide AI DJ functionality without requiring users to purchase separate API credits.

The long-term goal is to make the app free for end users while minimizing developer inference costs.

### Approach A - On-Device AI

Investigate:

- Apple Foundation Models
- Other locally executable language models
- Apple's built-in TTS
- Device capability detection

Potential advantages:

- No per-request cloud inference costs
- Improved privacy
- Offline operation

Challenges:

- Device compatibility
- Model quality
- Music knowledge limitations
- Multilingual commentary quality

### Approach B - Existing AI Subscriptions

Investigate whether users can authorize the app to access AI capabilities through existing subscriptions or accounts:

- ChatGPT
- Doubao
- Other supported AI services

Requirements:

- No manual API key configuration
- Official authorization mechanisms only
- No credential extraction or unofficial session reuse
- Verify whether consumer subscriptions actually permit third-party inference requests

Do not assume a ChatGPT Plus or other consumer subscription automatically includes third-party API usage.

### Approach C - Hybrid Inference

Combine:

- On-device models for simple commentary
- Cloud models for complex music analysis
- Cached music knowledge
- Cached or reusable commentary components

### Technical Considerations

Design provider-independent interfaces from the MVP onward.

Example:

```text
CommentaryEngine
    -> LLMProvider
        -> OpenRouter
        -> OnDeviceModel
        -> AuthorizedCloudProvider

TTSProvider
    -> AppleAVSpeechSynthesizer
    -> FutureCloudTTS
```

The MVP should implement only the providers actually needed.

## F06 - Advertising-Supported Free AI DJ

**Priority:** Conditional  
**Complexity:** High  
**Suggested Release:** V2+ / TBD  
**Dependencies:**

- Apple MusicKit monetization compliance confirmation
- AI inference cost measurement
- Advertising network integration
- Commentary scheduling engine
- User experience and ad-frequency controls

### Description

Explore an advertising-supported business model that allows users to access the AI DJ service without paying.

The concept resembles traditional commercial radio: music remains the primary experience, while occasional sponsor messages help fund the DJ service.

### Potential Advertising Formats

- Short DJ-read sponsor messages
- Clearly identified sponsored commentary
- Skippable audio advertisements
- Contextually appropriate advertising breaks

### User Experience Requirements

- Ads should be immediately skippable.
- Avoid excessive advertising frequency.
- Do not interrupt songs unnecessarily.
- Clearly identify sponsored content.
- Do not disguise paid advertising as independent DJ opinions.
- Do not use Apple Music listening data for advertising targeting where prohibited.

### Critical Legal / Platform Dependency

Apple MusicKit's monetization restrictions must be investigated before implementation.

In particular:

- Determine whether DJ-read advertisements are permitted.
- Determine whether advertising revenue would constitute indirect monetization of Apple Music access.
- Investigate applicable App Store Review Guidelines.
- Obtain clarification from Apple when necessary.

Skippable advertisements do not automatically resolve MusicKit compliance concerns.

### Unit Economics

Measure:

- Average LLM cost per commentary
- Average TTS cost per commentary
- Songs played per active user
- Commentary frequency
- Advertising CPM
- Ad fill rate
- Revenue per listening hour
- Infrastructure and operational costs

Do not implement advertising until a compliant and economically plausible model has been identified.

## F07 - Dual DJ Dialogue Mode

**Priority:** Medium  
**Complexity:** Medium-High  
**Suggested Release:** V2  
**Dependencies:**

- F01 DJ personality profiles
- Commentary generation with structured speaker roles
- Commentary scheduling and TTS voice selection

### Description

Support two AI DJs with distinct personalities who can hold a short, natural dialogue about the music.

The DJs should respond to each other, discuss a song, offer contrasting perspectives, or make jokes. This should feel like a conversation rather than two independent announcers taking turns.

Users can configure both DJ personalities and their relationship, such as longtime co-hosts, friendly rivals, or an experienced DJ paired with a curious newcomer.

### Expected Behavior

- Let users select or create two DJ personalities.
- Define an interaction relationship and conversational tone for the pair.
- Generate speaker-attributed dialogue that preserves each DJ's individual voice.
- Use a distinct TTS voice for each DJ where available.
- Keep exchanges brief and appropriate to the musical context.
- Allow users to disable dialogue mode or return to a single DJ.

### Technical Considerations

- Extend personality profiles with speaker identity and compatible voice settings.
- Use structured dialogue output rather than inferring speakers from plain text.
- Keep dialogue turns independent of TTS implementation details.
- Add safeguards against repetitive, overly long, or unnatural exchanges.
- Ensure F01's Talkativeness policy still controls whether a dialogue occurs.

## F09 - Playlist & Long-form Narrative Planning (includes F03)

**Status:** In Progress  
**Completed:** Batch prompt generation for DJ scripts, with batches of up to five songs; runtime validation of cached scripts against the current/next pair and single-pair generation on a cache miss.
**Remaining:** Album, concert, and curated-list context awareness.  
**Priority:** High  
**Complexity:** Medium-High  
**Suggested Release:** V1.5  
**Dependencies:**

- Playlist and queue metadata retrieval
- F01 Talkativeness policy and scheduling
- Music context model
- LLM provider abstraction

### Description

Analyze the selected playlist as a whole so the DJ can create a coherent radio-program atmosphere rather than treating every transition as an isolated pair of songs.

When playback begins, pre-scan the playlist in the background. Analyze tracks, artists, genres, eras, moods, and sequence to create a global style profile, such as Classic Rock Radio, Electronic Night Drive, or Indie Pop.

Use this profile to guide the DJ's language, pacing, musical perspective, and recurring presentation elements. When a playlist intentionally crosses styles, the DJ should introduce those shifts as deliberate changes in the program.

### Expected Behavior

- Build a playlist-level style profile during the first track's playback.
- Keep DJ presentation consistent across the playlist while allowing each track introduction to remain specific.
- Select a coherent set of interlude music, jingles, and transition effects for the session.
- Detect major style changes in the playlist and use intentional transitions between them.
- Combine playlist-level context with track-level context for each commentary decision.
- Degrade gracefully to track-level commentary while a profile is unavailable or incomplete.

### Separate Research from Script Generation

Treat **Music Research** and **DJ Script Generation** as separate jobs with different inputs, lifetimes, and cache keys.

- **Music Research** collects order-independent facts about tracks, artists, genres, eras, moods, and notable relationships. It produces reusable track knowledge that can be shared across playlists.
- **DJ Script Generation** uses that knowledge together with playlist style, actual playback order, DJ personality, and commentary policy to decide what to say, how to say it, and when to speak.

Shuffle and queue changes invalidate or replace scripts as needed; they do not invalidate reusable music research. Start with bulk basic metadata collection, then selectively request deeper research for tracks with sparse metadata or strong editorial potential. Avoid deep research for every track by default.

### Playback Modes

| Concern | Shuffle Off | Shuffle On |
| ------- | ----------- | ---------- |
| Track research | Batch the full playlist once | Batch the full playlist once |
| Overall style profile | Analyze the playlist | Analyze the playlist |
| Script generation | Batch-plan the known order | Generate on a rolling basis from the actual queue |
| Global variety | Plan across the session or batch | Use recent script history to avoid repetition |
| Script cache matching | Match the ordered adjacent track pair and relevant session settings | Match the actual current/next track pair and relevant session settings |
| Recovery | Regenerate after skips or playlist edits | Regenerate when actual queue order changes |

When Shuffle is on, rolling generation may still batch 3-5 upcoming transitions if MusicKit reliably exposes the actual upcoming queue. Otherwise, generate on demand using the current transition and recent script history.

### Track Knowledge Base

Cache order-independent research by stable track identity so it can be reused across playlists. Keep research facts and provenance separate from playlist-specific commentary. A new playlist can reuse the track knowledge while generating a fresh script under its own style profile and playback sequence.

Use a staged research process:

1. Collect available catalog and library metadata for all tracks.
2. Identify missing or low-confidence knowledge and tracks worth deeper coverage.
3. Research only those tracks, then update the reusable knowledge record.

Research cache invalidation should depend on track identity, research schema/version, and freshness policy, not playlist order. Script cache invalidation should depend on the actual sequence, playlist version or session context, personality and prompt settings, and the selected narrative plan.

### Context Model

- **Playlist-level context:** the program atmosphere, DJ presentation style, recurring audio identity, planned style transitions, and commentary distribution.
- **Track-level context:** the current track, surrounding tracks, individual facts, and the immediate transition.

### F03 - Album, Concert & Curated-List Context Awareness

**Status:** Next Priority

Treat complete albums, concept albums, live concerts, and other deliberately sequenced works as a special case of session planning. Detect consecutive tracks from the same album or setlist and distinguish intentional listening from shuffled tracks. Retrieve album-level context where available, including themes, recurring motifs, and the role of individual songs in the larger work.

Also recognize curated sequences that are not simply albums or concerts, using playlist-level editorial context to understand their intended narrative and transitions.

Carry that narrative across tracks. Prefer introductions at meaningful chapter boundaries and reduce the F01 Talkativeness probability for seamless transitions. Do not interrupt vocals or continuous passages merely to satisfy a commentary schedule. Album-aware signals may enrich the playlist style profile, but F09 must still work for ordinary mixed playlists.

### F09-B - Batch DJ Script Generation & Adaptive Fallback

**Status:** Core batch generation and cache-miss fallback implemented; session-wide narrative planning remains pending.

Script generation consumes the Track Knowledge Base and playlist style profile; it does not own or repeat music research. With Shuffle off, submit a batch LLM request for the known order. With Shuffle on, generate rolling scripts from the actual playback queue, batching 3-5 transitions when reliable upcoming queue data is available.

Cache scripts with the current and next track IDs, playlist/session version, DJ personality and prompt settings, and planned narrative strategy. At playback time, validate against the actual current and next tracks. Reuse a matching script; after a skip, playlist edit, shuffle change, or settings change, regenerate only the affected script or batch. Never discard valid Track Knowledge Base entries because a script's sequence is stale.

Batch planning should deliberately distribute commentary forms across the session, for example:

- A next-track fact without referring to the prior track
- Artist history or relationships
- Music history, recording techniques, or era context
- A brief humorous observation
- A multi-track silent run followed by a recap
- No commentary when music should remain uninterrupted

Assign each planned intervention a `NarrativeStrategy` before generating its text. Default strategies should introduce the upcoming track directly; use a prior-to-next transition only when there is a real, interesting connection, such as a shared collaborator, history, influence, or meaningful stylistic contrast.

The intended batch plan should distribute personality-style reinforcements according to the configured probabilities, avoid adjacent interventions using the same strategy or phrasing pattern, and reserve room for short lines, extended context, direct openings, questions, and silence. This creates variety at program scale rather than relying on independent per-transition randomness. The current batch prompt still requires a script for every adjacent pair; session-wide strategy assignment and planned silent intervals remain pending.

### Technical Considerations

- Current implementation supports batches of up to five songs. For Shuffle Off, consider increasing the bounded batch size toward 10-15 tracks if request limits, latency, and output quality allow; do not require a single request for the entire playlist.
- Planned Shuffle On behavior is rolling generation using recent script history, with optional 3-5 transition batches when the actual upcoming queue is reliable.
- Reuse playlist context, DJ personality, and system instructions within a batch to reduce repeated input tokens.
- Apply F01's Talkativeness policy when planning the batch and when deciding whether a fallback should be generated.
- Persist the selected `NarrativeStrategy` and reinforced personality modules with each cached script so fallback generation can preserve the intended program distribution.
- Keep LLM text generation separate from TTS generation; synthesize only upcoming commentary to limit unused audio.
- Keep research and script caches separate. Research is reusable across playlists; scripts are sequence- and session-dependent.
- Invalidate or regenerate only scripts affected by playlist version, actual queue order, or relevant DJ settings changes.
- Measure cache hit rate, generated-text cost, unused-script rate, and fallback frequency to tune batch size and inform F05's cost analysis.

## F11 - Cross-Collection DJ Script Reuse

**Status:** Planned; do not implement during the current performance pass
**Priority:** Low
**Complexity:** Medium
**Dependencies:** Stable script prompt and context versioning

The current session cache is cleared when the selected collection changes. A future version may retain reusable scripts when the listener returns to a collection, avoiding another OpenRouter request for the same transition. The cache key must include the song pair, DJ personality, relevant collection and artist context, and any other prompt inputs that change the result. Bound its memory use and define invalidation before enabling cross-collection reuse.

## Recommended Implementation Order

| Order | Feature | Complexity | Main Dependency |
| ----- | ------- | ---------- | --------------- |
| 0 | MVP | Medium | MusicKit, OpenRouter, TTS |
| 1 | F01 DJ Personality (includes F10) | Medium | Prompt architecture, preferences |
| 2 | F03 Album, Concert & Curated-List Context (F09) | Medium-High | Playlist context, album/setlist metadata |
| 3 | F04 Ambient Music & Community Stories | Medium-High | F01 quiet modes, external retrieval |
| 4 | Remaining F09 work: reusable research and session-wide narrative planning | Medium-High | Track Knowledge Base, script planning |
| 5 | F05 Free AI Infrastructure | Medium-High | Provider abstraction |
| 6 | F07 Dual DJ Dialogue | Medium-High | F01 profiles, speaker roles |
| 7 | F02 Mid-Song Commentary | High | Timing, audio analysis |
| 8 | F06 Advertising | High | Apple compliance, economics |

This is a suggested order, not a strict sequential execution plan.

Independent research tasks may proceed earlier:

- F05: Benchmark Apple Foundation Models against OpenRouter.
- F06: Investigate Apple MusicKit monetization restrictions.
- F02: Investigate availability of song structure metadata.
- F01/F08: Tune Talkativeness probabilities against representative playlist transitions.
- F09: Measure script-cache hit rates and token cost for several batch sizes.

## Architectural Considerations

The following foundations should be considered during MVP design to avoid unnecessary refactoring later.

### 1. Provider Abstraction

Separate commentary generation from specific LLM providers.
Separate speech synthesis from specific TTS engines.

### 2. Music Context Model

Design a reusable context object containing:

- Current track
- Previous track
- Upcoming tracks
- Album information
- Playlist context
- Playlist style profile
- Planned style transitions
- Session-level commentary plan
- Playback position
- Available musical metadata

The model should distinguish playlist-level context from the immediate track-level context. This context can later support F02, F04, and F09 (including F03 album/concert awareness).

### 3. Commentary Policy

Separate the decision of when to speak from what to say.

A future `CommentaryPolicy` should consider:

- DJ personality
- Talkativeness and the probability of speaking
- Music genre
- Album continuity
- Playlist type
- User preferences
- Available commentary opportunities
- Playlist-wide commentary plan
- Whether silence is preferable
- Talkativeness and session-level silence distribution

### 4. Commentary Scheduling

Keep commentary scheduling independent of the LLM.

This enables future support for:

- Between-song commentary
- Mid-song commentary
- Album chapter introductions
- Sponsored messages, if permitted
- Silence during uninterrupted musical passages
- Cached batch scripts with on-demand fallback generation

## Backlog Management Instructions for Codex

Maintain this document as the project's evolving feature backlog.

When new features are proposed:

1. Assign a unique feature ID (next available: `F12`).
2. Record the feature's purpose and expected behavior.
3. Estimate implementation complexity.
4. Identify technical, architectural, and external dependencies.
5. Identify opportunities to reuse existing components.
6. Identify potential conflicts with existing features.
7. Reevaluate the recommended implementation order.
8. Update suggested release milestones where appropriate.
9. Distinguish hard blockers from optional dependencies.
10. Do not implement post-MVP features without explicit approval.

Feature IDs must remain stable even when priorities change. If a feature is consolidated, keep its original ID as an alias in the feature index and as a named subsection under the active feature.

Prioritize foundational capabilities that unlock multiple features, but avoid overengineering the initial MVP.

The primary objective is to build a reliable, enjoyable personal AI Radio DJ before investing in advanced features or monetization.
