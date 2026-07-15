# MT Player Native

MT Player Native is a native macOS multitrack player for organizing and performing songs from pre-aligned audio tracks. It combines synchronized playback, a beat-aware waveform timeline, per-track mixing and routing, and Guide-driven section detection in one local-first workspace.

> **Status:** Active development. The project currently targets macOS 26.0 and uses Apple system frameworks only.

## Overview

The app is designed for songs delivered as separate audio files, such as backing tracks, stems, or a live-performance arrangement. Import the tracks once, select a song from the library, and control the arrangement from a single dark-mode workspace.

The timeline and section editor use beats as their source of truth rather than storing arbitrary seconds. This keeps section boundaries aligned with the song's BPM and makes the arrangement useful while performing.

## Features

| Area | What is included |
| --- | --- |
| Song library | Create songs with name, author, BPM, key, and multiple audio tracks. Songs are organized in a default live set. |
| Multitrack playback | Play all imported tracks through a synchronized `AVAudioEngine` graph. |
| Waveform timeline | View a mixed waveform, bar and beat grid, playhead position, and section boundaries. |
| Transport | Play, pause, restart, seek backward or forward by five seconds, and jump to the beginning. |
| Tempo and key | Change playback tempo and transpose by semitones. Playback settings are persisted per song. |
| Section editing | Create, rename, delete, move, and resize beat-based sections. Normal dragging snaps to bars; hold `Shift` to drag by individual beats. |
| Auto Sections | Transcribe a spoken Guide track locally, detect structural cues, review candidates, and apply selected sections. |
| Custom Guide cues | Add global section names and spoken aliases without changing the parser source code. |
| Mixer | Adjust volume, mute, solo, and master output for each track. `Option`-click supports additive solo. |
| Track organization | Classify tracks into instrument families and manually override their visual family. |
| Output routing | Create track groups and route them to Main, mono, or stereo output pairs when the hardware supports them. |

## Quick Start

### Requirements

- macOS 26.0 or later
- Xcode with the macOS 26 SDK
- Audio files whose tracks are already aligned to the same timeline

### Open the project

1. Open `mt-player-native.xcodeproj` in Xcode.
2. Select the `mt-player-native` scheme.
3. Run the app on a Mac.
4. Click the add button in the Songs sidebar.
5. Enter the song metadata and import the aligned audio tracks.
6. Select the new song and press Play.

The importer copies the selected audio into the app's local library and generates a waveform while the import runs in the background.

### Build from Terminal

```bash
xcodebuild -project mt-player-native.xcodeproj \
  -scheme mt-player-native \
  -destination 'platform=macOS' build
```

## Controls

| Input | Action |
| --- | --- |
| `Space` | Toggle play and pause. |
| `Left Arrow` / `Right Arrow` | Move by one bar. In Edit Mode, use `Shift` with the arrows to extend a selection. |
| `Home` | Return to the beginning. |
| Timeline click | Seek when playback is not in section-editing mode. |
| Timeline drag outside a section | Scrub or create a bar-aligned section selection, depending on the current mode. |
| Section drag | Move a section or drag its trailing edge to resize it. The default snap is one bar. |
| `Shift` + section drag | Move or resize a section in one-beat increments. `Shift` can be pressed or released while dragging. |
| `Option` + `Solo` | Keep multiple tracks soloed. |

## Working With Sections

Sections are stored as ranges of beats:

```text
startBeat + lengthBeats
```

The library validates section updates before saving them. Section starts must be non-negative, lengths must be positive, ranges cannot overlap, IDs must be unique, and a section cannot extend beyond the source duration.

### Manual editing

1. Enable `Edit Mode` in the timeline.
2. Drag across the background to select a bar range.
3. Create a section from the selection.
4. Click an existing section to edit its title or timing.
5. Drag the section to move it, or use its trailing handle to resize it.
6. Hold `Shift` whenever individual-beat precision is needed.

### Auto Sections

Auto Sections follows an explicit review flow instead of modifying a song immediately:

1. Open `Auto Sections` from the timeline.
2. Select the spoken Guide track.
3. Choose English or Spanish.
4. Select a one-bar or two-bar count-off.
5. Analyze the Guide.
6. Review the detected candidates, warnings, and ignored phrases.
7. Select the sections to keep.
8. Apply the proposal, confirming replacement when the song already has sections.

Guide transcription uses Apple's Speech framework on the Mac. macOS may download the selected language model before the first analysis. The parser recognizes structural cues in English and Spanish while filtering out direction-only phrases. Custom cue definitions are shared across the entire library and stored separately from individual songs.

The section model currently assumes a constant BPM and a fixed 4/4 meter.

## Data and Privacy

The app stores its library under:

```text
~/Library/Application Support/MT Player Library/
```

The directory is organized as follows:

```text
MT Player Library/
├── Songs/
│   └── <song-id>/
│       ├── song.json
│       ├── tracks/
│       └── waveforms/
├── Sets/
│   └── <set-id>/set.json
└── guide-cues.json
```

Important details:

- Imported tracks are copied into the library; the app does not depend on the original file location after import.
- Song metadata, sections, playback settings, track groups, and family overrides are persisted as JSON.
- Guide transcription is initiated locally through macOS Speech APIs.
- The project does not contain a cloud backend or a remote library synchronization layer.
- Deleting a song removes its local folder and copied audio files.

## Architecture

The app keeps the library and playback engine at the root of the view hierarchy and passes those reference types to child views:

```text
ContentView
├── LibraryStore
├── AudioPlaybackEngine
└── LiveModeView
    ├── TimelineView
    │   └── ArrangementWaveformTimeline
    └── MixerView
```

### Core responsibilities

| Component | Responsibility |
| --- | --- |
| `LibraryStore` | Owns songs, sets, selection, JSON persistence, section validation, Guide cue definitions, and background import workflows. |
| `AudioPlaybackEngine` | Owns the synchronized `AVAudioEngine` graph, transport, seeking, tempo, pitch, mixer state, completion handling, and output routing. |
| `SongImporter` | Copies security-scoped user-selected files, reads durations, and creates initial song metadata. |
| `WaveformGenerator` | Analyzes audio peaks and mixes visual waveform data while keeping analysis off the main actor. |
| `GuideSectionAnalyzer` | Runs local Guide transcription and converts recognized structural cues into reviewable beat-based proposals. |
| `ArrangementWaveformTimeline` | Renders the waveform and beat grid while keeping background scrubbing separate from section editing gestures. |

## Project Layout

```text
mt-player-native/
├── App/                 # Application entry point
├── Audio/               # AVAudioEngine playback and routing
├── Library/             # Import, waveform, persistence, and Guide analysis
├── Models/              # Codable domain models and timeline editing state
├── Support/             # Shared view helpers and AppKit integration
├── Views/
│   ├── Mixer/           # Track strips, groups, and master output
│   └── Timeline/        # Waveform, section editor, and Guide review UI
└── ...

mt-player-nativeTests/  # XCTest coverage for parser and persistence behavior
```

## Testing

The repository includes a macOS XCTest target named `mt-player-nativeTests`.

The current tests cover areas such as:

- Guide count-off timing and beat alignment
- English and Spanish cue parsing
- Direction-only phrase filtering
- Conflicting or ambiguous Guide cues
- Custom cue validation and persistence
- Section proposal application and replacement safety
- Stale proposal protection and section persistence across reloads

Run the test action from Xcode with the `mt-player-native` scheme, or use the equivalent `xcodebuild test` action for your local Xcode setup.

## Development Notes

- The project has no third-party package dependencies.
- The Xcode project uses a filesystem-synchronized source group, so new Swift files under `mt-player-native/` are discovered automatically.
- Imports and waveform analysis should remain off the main actor.
- Playback changes should go through `AudioPlaybackEngine` rather than being implemented directly in views.
- Section changes should go through `LibraryStore.updateSections(...)` so validation and persistence stay centralized.
- Keep the timeline's background seek/scrub gesture separate from section move and resize gestures.

## Current Boundaries

- The importer assumes that selected tracks are already aligned; it does not perform time alignment.
- Section timing currently assumes a constant BPM and 4/4 meter.
- The project has no CI, release automation, or remote data synchronization yet.
- No license has been declared in the repository yet.
