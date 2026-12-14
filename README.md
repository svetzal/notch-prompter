# Notch Prompter

A native macOS app for talking to camera. You write a script, then record
yourself reading it from a teleprompter that sits directly under the camera:
in the notch on a MacBook, or at the top centre of other displays. Your eyes
stay near the lens.

The app owns the whole session: the script, the camera and its effects, the
scroll, and the recording. `CHARTER.md` sets the scope.

## Layout

| Path | What lives there |
| --- | --- |
| `Sources/NotchPrompterKit` | Functional core. Script parsing, prompter layout, the scroll engine, panel placement, the take state machine, the effects model, the video format crop and native format choice, the take's timeline and its clock arithmetic, `take.json`, file naming, the voice chain and its sync arithmetic. No SwiftUI, AppKit, or AVFoundation. |
| `Tests/NotchPrompterKitTests` | Swift Testing suites for the Kit. |
| `Apps/Shared/Gateways` | Thin adapters over AppKit, AVFoundation, ScreenCaptureKit, and the file system. |
| `Apps/Shared/Gateways/Movies` | The adapters that read and write movies. The package also builds them, as `TakeWriting`, so that tests can drive them. |
| `Tests/TakeWritingTests` | Records imaginary takes through the real movie writers and measures the sync in the finished files. |
| `Apps/Shared/Models` | Observable app models that run the Kit's logic against the gateways. |
| `Apps/Shared/Views` | SwiftUI views. |
| `Apps/macOS` | App entry point, Info.plist, entitlements. |
| `project.yml` | XcodeGen source of truth. `NotchPrompter.xcodeproj` is generated and gitignored. |

## Building

Requires Xcode with the macOS 15 SDK or later, and XcodeGen.

```bash
xcodegen generate && open NotchPrompter.xcodeproj
```

The Kit builds and tests on its own, without Xcode:

```bash
swift test
```

The quality gates are in `.hone-gates.json`: `swift test`,
`swiftlint lint --strict`, and a full `xcodebuild` of the `NotchPrompterMac`
scheme.

## Using it

1. Pick or write a script in the left column. Scripts autosave a second after
   you stop typing, and on ⌘S.
2. Check the camera, microphone, and effects in the right column, and pick
   Horizontal or Vertical under the preview. To record a display too, choose
   it under Screen Recording.
3. Click Record in the toolbar, or press ⌘R. After the countdown, the
   prompter scrolls and the recording runs. Click Stop or press Esc to stop
   both. Finder shows the new movie, or the take's folder. To record another
   app, press ⌃⌥⌘R in that app instead (see Shortcuts from any app).

Rehearse (⇧⌘R, or Space while the prompter shows) runs the prompter without
recording. The Prompter toggle (⇧⌘P) puts the panel up without starting it,
so you can park it at a paragraph before a take. You can also hide the
prompter during a take (see Hide the prompter).

### The toolbar

The run controls are in the main window's toolbar. To rearrange them,
Control-click the toolbar, or choose View > Customize Toolbar.

| Where | Control |
| --- | --- |
| Left | Prompter (show or hide it), Rehearse |
| Centre | Take status: Ready, the countdown, Rehearsing, Starting…, or a red dot with the recording time. Saving… while the movie file closes, then Cleaning up voice… while the voice chain runs. |
| Right | Speed (− / wpm / +), Prompter Settings, Video Effects, Record |
| Optional | Mic Modes, which opens the system Microphone Modes panel. It is not in the toolbar by default; add it with Customize Toolbar. |

Prompter Settings holds the text size, the number of lines, the width, the
countdown, the display, the shortcuts from any app, and the keys reference. Video Effects opens the
system Video Effects panel. Record becomes Stop while a countdown, a run, or
saving is under way. Each control's tooltip names its keyboard shortcut.

The right column keeps the camera preview, the video format, the camera and
microphone pickers, the microphone mode, the display to record, the effects
state, the voice
clean-up chain, and a link to the last take.

### Keys while the prompter shows

| Key | Action |
| --- | --- |
| Space | Start a rehearsal, or pause and resume the scroll |
| Esc | Stop the take or rehearsal; press again to hide the prompter |
| + / − | Faster / slower, 10 words per minute a step |
| ↑ / ↓ | Back / forward one line |
| ← / → | Back / forward a paragraph. Back restarts the current paragraph if you are past its first half-line. |
| Home or ⌘↑ | Back to the start |
| ⌘+ / ⌘− | Larger / smaller text |

The keys work while Notch Prompter is the active app. The prompter panel
never takes focus, so the main window keeps it. While the prompter is ready
and the script editor has focus, keys go to the editor; once a run starts,
they go to the prompter. Keys typed into other apps do not reach it, because
that would need Accessibility permission. The shortcuts in the next section
are the exception.

### Shortcuts from any app

These work whichever app is active. Notch Prompter does not come forward, and
the active app keeps the focus.

| Shortcut | When | Action |
| --- | --- | --- |
| ⌃⌥⌘R | Nothing is running | Show the prompter, count down, and record. If a take cannot start, the Mac makes its alert sound. |
| | Countdown to a recording | Cancel it. No file is made. |
| | Recording | Stop and save. Finder does not open. |
| | Rehearsing, saving, or cleaning up the voice | Nothing |
| ⌃⌥⌘Space | Rehearsing or recording | Pause or resume the scroll. The recording goes on. |
| ⌃⌥⌘→ | Rehearsing or recording | Go to the next paragraph |
| ⌃⌥⌘M | Recording | Drop a marker at this moment in the take (see Markers) |
| ⌃⌥⌘T | Always | Show or hide the prompter, the same as the Prompter toggle |

A take that you stop in a different way, or that ends by itself, still shows
in Finder. Last take always shows the newest take.

To change a shortcut:

1. Open Prompter Settings in the toolbar.
2. Under Shortcuts from any app, click the shortcut.
3. Press the new keys, and let them go. They must include ⌃, ⌥, or ⌘. To keep
   the old shortcut, press Esc.

The switch turns a shortcut off. The arrow beside a changed shortcut restores
the default. The app remembers the settings. If macOS, another app, or another of
these shortcuts has the combination, the app says so below the setting and keeps the old one. While
you type a new shortcut, none of these shortcuts work.

A shortcut belongs to a key's position, so on a different keyboard layout the
same key can show a different letter. Settings shows the letter for the layout
in use.

While the app listens for a combination, other apps do not get it. So it
listens for ⌃⌥⌘R and ⌃⌥⌘T at all times, and for each of the others only at the
times in the table. For example, ⌃⌥⌘→ works in Final Cut Pro when no take is
running.

While the prompter is hidden, ⌃⌥⌘Space decides whether the scroll goes on when
you show it, and ⌃⌥⌘→ still moves the script.

The app uses `RegisterEventHotKey`, which needs no permission. macOS tells the
app only about these combinations, not about other keys.

## Scripts

Scripts are Markdown files in `~/Documents/Notch Prompter/Scripts`, created on
first run with a `Welcome.md` that shows the cue syntax. "Change…" at the
bottom of the list picks another folder. Files ending `.md` or `.markdown`
are listed.

The prompter shows readable text, not rendered Markdown:

- Blank lines separate paragraphs. Line breaks inside a paragraph become
  spaces.
- Each list item is its own paragraph, without its marker.
- Headings show as notes: visible, but not timed as speech.
- Emphasis, code, and link markup is removed. Link text stays. Images are
  dropped.
- HTML comments (`<!-- like this -->`) are removed. Use them for remarks you
  never want on the prompter.
- YAML front matter is ignored.

### Cues

Cues go anywhere in the text, on their own line or inside a paragraph. A cue
inside a paragraph splits it at that point.

| Cue | Effect |
| --- | --- |
| `[pause]` | Hold the scroll for 2 seconds |
| `[pause 3]`, `[pause 1.5s]` | Hold for that many seconds |
| `[note: smile]` | Show "smile" as a note in yellow italics, not timed as speech |

Cue words are not case-sensitive. A pause with a length that is not a
positive number holds for the default 2 seconds.

## The prompter

### Placement

The prompter grows out of the notch. `PrompterPlacement` places it from
`NSScreen` facts alone:

- The panel's top edge is the screen's top edge. It is filled pure black
  and clipped to a notch shape: concave curves where it meets the top edge,
  and rounded bottom corners. Because the hardware notch is black too, the
  panel reads as the notch getting bigger, in light and dark mode.
- On a display with a notch, the notch is the gap between
  `auxiliaryTopLeftArea` and `auxiliaryTopRightArea`, and its height is
  `safeAreaInsets.top`. The panel is centred on the notch and is never
  narrower than it. The text starts at the notch's bottom edge, so the
  reading line sits just under the camera.
- On a display without a notch, the same shape hangs from the top centre,
  over the middle of the menu bar. The text starts 6 points below the top
  edge.

Below the script there is a status row. It has its own space on every
display, so it never covers the script or the notch:

| The take | The left side of the row shows |
| --- | --- |
| Ready | Nothing |
| Counting down | "Recording in 3" or "Rehearsing in 3", in grey |
| Rehearsing | "Rehearsing", or "Rehearsing, paused", in grey |
| Waiting for the camera's first picture | "Starting…", in grey |
| Recording | A red badge with a dot, REC, and the recording time |
| Saving, or cleaning up the voice | "Saving…" or "Cleaning up voice…", in grey |

During a recording, a flag and the number of markers show beside the badge.
A new marker shows as "Marker 3" in white for two seconds.

The red badge shows only after the camera's first picture is in the movie.
The time is the movie's time. The right side of the row shows the speed, and
"Paused" when the scroll is paused during a recording.

### Hide the prompter

The Prompter toggle, ⇧⌘P, and ⌃⌥⌘T show or hide the prompter at any time.
They never stop a countdown, a rehearsal, or a recording.

During a countdown or a run, the script goes away and only a small panel with
the take's status stays, so you can still see that you are recording. The
scroll stops while the script is hidden, and goes on from the same place when
you show it. If you had paused the scroll, it stays paused. A prompter that
is hidden when the take ends stays hidden. The next take shows it again.

### Where the panel is

The panel floats above the menu bar and its status items, on every Space and
over full-screen apps. It never takes focus, and clicks pass through it.

The prompter uses the display chosen in the window. If that display is not
connected, it uses one with a notch, then the first display.

### Scrolling

Speed is in words per minute (60 to 300, 140 by default). Each line stays on
the reading line for as long as its words take at that speed. Note lines
take two words' worth of time. Pause lines hold for their cue's seconds at
any speed.

The scroll position is a pure function of the clock. The engine keeps an
anchor (a position, and the moment it started playing) and computes the
position for each frame. Pause, speed changes, nudges, and jumps all
re-anchor at the current moment. Changing the text size or the width
rewraps the script and keeps your place in the paragraph.

## Video effects

The system applies its video effects before the app receives frames, so
recordings include them. What an app may control is set by AVFoundation. As
read from `AVCaptureDevice.h` in the macOS 27 SDK:

- `AVCaptureDevice.centerStageControlMode` can be `.user`, `.app`, or
  `.cooperative`. In `.app` or `.cooperative` mode the app can set
  `centerStageEnabled`. Notch Prompter uses `.cooperative`, so the Control
  Center switch keeps working, and shows a Center Stage switch.
- `performEffect(for:)` triggers a reaction when `canPerformReactionEffects`
  is true, for a type in `availableReactionTypes`. Notch Prompter shows a
  button for each available reaction. Gesture-triggered reactions stay under
  the user's control in Control Center.
- `portraitEffectEnabled`, `studioLightEnabled`, and
  `backgroundReplacementEnabled` are read-only class properties. Only the
  user can change them, in Control Center.
- Edge Light (macOS 26.2 and later) is read-only too. The class properties
  `isEdgeLightEnabled` (switched on in Control Center) and
  `isEdgeLightActive` (the light is showing on a screen now) are key-value
  observable, and `AVCaptureDeviceFormat.isEdgeLightSupported` says whether
  the camera's format supports it. No API turns it on or changes its
  Automatic mode. The system draws it on a display (the built-in display for
  the built-in camera, the primary display for other cameras), so it lights
  your face but is not part of the camera image.
- `showSystemUserInterface(.videoEffects)` opens the system Video Effects
  panel. Video Effects in the toolbar calls it.

The window shows each effect's live state from key-value observation of the
device (`isPortraitEffectActive`, `isStudioLightActive`,
`isBackgroundReplacementActive`, `isCenterStageActive`,
`canPerformReactionEffects`, `activeFormat`) and of the class switches,
including `edgeLightEnabled` and `edgeLightActive`. An effect reads "On, not
active" when its switch is on but the camera is not applying it, and "Not
available" when the camera's format does not support it.

Edge Light reads its state from the system, not from the camera:

| Edge Light state | The row shows |
| --- | --- |
| Format does not support it, or macOS is earlier than 26.2 | Not available |
| Off in Control Center | Off |
| On in Control Center, not showing | On, not active, with a note: in Automatic mode it comes on only in low light, and Video Effects can set it to On |
| Showing on a screen | On |

Each take's log records the Edge Light state at the start of the take
(enabled, active, format supported), in the `recording` category of the
`com.mojility.notch-prompter` subsystem.

## Cameras and microphones

Cameras come from a discovery session over built-in, Continuity Camera, and
external devices. `NSCameraUseContinuityCameraDeviceType` is set, so an
iPhone shows as a Continuity Camera. The lists follow devices as they
connect and disconnect. If the chosen camera goes away, the app uses the
system's preferred camera until it comes back.

Camera and microphone access are requested at launch. If either is denied,
the window says what that means and links to the right Privacy & Security
pane. Without the microphone, takes record video only.

## Microphone mode

macOS has three microphone modes: Standard, Voice Isolation, and Wide
Spectrum. You choose one with Mic Mode in Control Center. The app cannot
set the mode. It can only read it and open the system Microphone Modes
panel. As read from `AVCaptureDevice.h` in the macOS 27 SDK:

- `preferredMicrophoneMode` is the mode you chose in Control Center.
- `activeMicrophoneMode` is the mode in use. It can differ from the chosen
  mode when the app's audio route does not support the chosen mode.
- Both are read-only class properties and key-value observable.
- `showSystemUserInterface(.microphoneModes)` opens the system Microphone
  Modes panel.

The Mic Mode row under the microphone picker shows the mode in use. When it
is not the mode you chose, the row shows it in orange with a note, for
example "Voice Isolation chosen, Standard in use with this microphone."
Open Microphone Modes… under it opens the system panel. A mode that a later
macOS adds shows as "Unknown" with its raw value.

It is not yet confirmed that a microphone mode applies to the audio the
app records. Each take's log records both modes at the start of the take,
in the `recording` category, so you can compare a take's sound with the
mode that was in use.

## Recording

Takes are QuickTime movies in `~/Movies/Notch Prompter/`, named with a
timestamp and the script title, for example
`2026-10-12-143205-product-launch.mov`. Vertical takes end in `-vertical`.
A second take in the same second gets `-2`. Device changes are held back
while a take records.

The audio is AAC at 48 kHz. If the camera or the microphone is disconnected,
the take stops, the app saves what it has, and a message says why. The app
writes each movie in fragments of 10 seconds. If the app crashes, the movie
opens and plays up to the last fragment.

### Markers

Press ⌃⌥⌘M during a recording to mark a moment, for example a mistake that you
want to find again. The prompter shows a flag with the number of markers. It
makes no sound, because the microphone is on.

The app saves each marker as seconds into the take, at the moment that you
pressed the key. All files of a take start at the same moment, so the time is
the same in each of them.

| The take | Where the markers are |
| --- | --- |
| With the screen | In `take.json`, in the take's folder |
| The camera alone | In `<name>.take.json`, beside the movie. Without markers there is no such file. |

The app writes the file again at each marker, so a crash does not lose them.

## Screen recording

The app can record one display with each take. The screen goes in its own
movie beside the camera's movie. The two movies start at the same moment,
have the same duration, and stay in sync. You can put them in an editing
tool at the same start time, with no manual sync. The app does not combine
them.

### Choose the display

1. In the Screen Recording section of the right column, choose a display.
   Off is the default. The app remembers the choice.
2. If macOS asks for access, allow it in System Settings, under Screen &
   System Audio Recording. Then open the app again.

A take cannot start while the chosen display is not connected, or while
access is off. The section says which of the two it is. The app never
records a different display from the one you chose.

### The take's folder

With a display chosen, a take is a folder. It has the name that the movie
would have, without `.mov`.

| File | Contents |
| --- | --- |
| `camera.mov` | The camera and the microphone, the same as a take without the screen |
| `screen.mov` | The display at its own pixel size, in HEVC, with the pointer, at up to 30 frames per second. Audio track 1 is a second copy of the microphone. Audio track 2 is the system audio. |
| `take.json` | The facts about the take, for other tools |

The prompter is not in the picture. All other windows are, and the app's
main window is one of them. macOS sends a picture only when the screen
changes, so `screen.mov` has a variable frame rate. While the screen is
still, the app writes the last picture again about once each second.

The take starts when the camera starts. The display starts a moment later.
The app shows the display's first picture from time zero, and `take.json`
says when that picture was really taken.

If the screen recording stops during a take, the camera continues. A message
says why it stopped, and `screen.mov` keeps what it has.

After the take, Finder shows the folder. Voice clean-up works on
`camera.mov` and keeps `camera-original.mov` beside it. The microphone track
in `screen.mov` stays as recorded.

### take.json

A take of the camera alone that has markers has the same file, with the name
`<name>.take.json`, beside its movie.

| Field | Meaning |
| --- | --- |
| `version` | 1. It increases when a reader must treat the file differently. New fields do not change it. |
| `startedAt` | The wall-clock time of time zero, in UTC |
| `duration` | Seconds. It is missing if the app stopped during the take. |
| `script` | The script's title and file name |
| `display` | The display's name, and its scale in pixels per point. It is missing for a take of the camera alone. |
| `camera` | File name, pixel size, audio tracks in order, dropped frames, and microphone gaps |
| `screen` | File name, pixel size, audio tracks in order, duration, dropped frames, late frames, `firstPictureAt`, and system audio gaps |
| `screenProblem` | Why the screen recording stopped early or gave no file |
| `markers` | The marked moments, in order. Each has a `time`, in seconds into the take. It is missing when there are none. |

A gap is sound that did not arrive. The app puts silence in its place, so
the sound after it stays in sync. The `recording` log has the same counts.

### How the files stay in sync

The camera, the microphone, the display, and the system audio can each run
on a different hardware clock. A difference of 50 parts per million is 90
milliseconds after 30 minutes. A movie writer plays audio by its sample
count. It ignores the times on the audio buffers, so it does not correct
this difference, and it closes up a gap. This was measured with
`AVAssetWriter` on macOS 27.2.

So the count of microphone samples is the clock of the take:

- The microphone is written without a change. Lost sound becomes silence.
- Each camera frame and each picture of the display gets the time that the
  microphone count had at that moment. The app converts the display's times
  from its clock to the capture session's clock first.
- The system audio is resampled by a very small amount, so that it follows
  the microphone.

`TakeTimeline.swift` and `SystemAudioAligner.swift` in the Kit do this
arithmetic. `swift test` records imaginary takes with clocks that drift,
through the same movie writers as the app, and reads the files back. A
longer test records an imaginary take of 35 minutes. It takes about two
minutes:

```bash
NOTCH_PROMPTER_LONG_TAKE=1 swift test --filter longTake
```

In that test, the display's pictures and both microphone tracks were within
0.05 milliseconds of the camera's pictures, and the system audio was within
0.5 milliseconds, at the start and at the end. The test does not use a real
camera, microphone, or display.

## Video format

The Format control under the camera preview records each take as
Horizontal (16:9) or Vertical (9:16). The choice is remembered, and it is
locked while a take counts down, records, or saves.

The app chooses the camera's format for each shape itself. The MacBook Pro
camera lists 1920x1080 and 1080x1920 formats, so a horizontal take records
the full 1920x1080 frame and a vertical take the full 1080x1920 frame, with
every video effect still available. The app switches the camera when you
change the format, and again when you change or reconnect the camera, not
when you press Record. `NativeFormat` in the Kit picks the format: the
shape (16:9 or 9:16), at least 30 frames per second, every effect the
camera's most capable format supports, and the most pixels, then the
highest frame rate.

The app does not use the session preset's choice when the camera has a
format with the shape. macOS has no `.inputPriority` session preset, so the
`.high` preset may change a camera's format at any time, and the app cannot
know which format it will pick. A camera can also still be in a format the
app set in an earlier run. To keep its chosen format, the app holds the
camera's configuration lock while either shape uses a native format. It
releases the lock before a camera leaves the session. When the app quits,
the system releases the lock.

A camera without a format of the take's shape keeps the cut: the app
releases the lock, the session preset (`.high`) chooses the format, and the
take is cut from the centre of the camera's frame. An iPhone as a
Continuity Camera lists only landscape formats, so its vertical takes are
cut. On a 1920x1080 camera, a cut vertical take keeps the full height and
is 608x1080. A camera with only 4:3 formats is cut for both shapes.

The preview shows the whole camera frame. With a native format that is the
whole take, so nothing is dimmed. For a cut format, it dims what the take
will not keep and outlines what it will, so you can frame yourself before
you record.

How the cut is made, for a camera without a native format:

1. At the start of each take, `VideoCrop` in the Kit works out the kept
   region from the camera's current format: centred, even pixel sizes, and
   never larger than the camera's frame.
2. The camera's encoder is asked for that size with aspect-fill
   scaling, so it writes the cut frame while it records. Clean-aperture
   metadata is not used, because many players and upload services ignore
   it.
3. When the take's file closes, the app reads the movie's displayed size.
   If it does not have the format's shape, the app cuts it from the centre
   with an export and replaces the file. The take shows "Saving…" until
   this is done.

The log says which camera format the app chose when it switched, and, at
the start of each take, whether the take uses a native format ("native
1080x1920 format; no crop") or a cut. After the take, it says which path
gave the take its shape:

```bash
log show --last 1h --predicate 'subsystem == "com.mojility.notch-prompter"'
```

Two limits to know:

- A cut vertical take has low resolution on a 1080p camera without a
  native portrait format: 608x1080, about a third of the frame.
- With a native portrait format, Center Stage frames for the portrait image
  itself. With a cut, Center Stage frames for the whole camera image. macOS
  does not let an app give Center Stage a region of interest
  (`centerStageRectOfInterest` is not available on macOS), so in a cut
  vertical take Center Stage can move you toward the dimmed sides. Turn
  Center Stage off for cut vertical takes if it does.

## Voice clean-up

Each take's audio can go through a chain of the Audio Unit effects
installed on the Mac, after the take is recorded. The chain never runs
live: plug-ins with look-ahead delay their output, which would put a live
recording out of sync.

### Build the chain

1. In the Voice section of the right column, click Edit Chain….
2. The left list shows the installed Audio Unit effects (type `aufx`),
   grouped by maker. Double-click an effect, or select it and click Add to
   Chain.
3. Drag the entries to change their order. A take's audio goes through them
   from top to bottom.
4. Clear an entry's checkbox to bypass it. A bypassed plug-in keeps its
   place and its settings.
5. Click Settings… to open the plug-in in its own window, and set it up.
   When you close the window, the app saves the settings. Before each
   clean-up, the app also saves the settings of windows that are open.
6. Turn on Clean up each take.

The app keeps the chain, with each plug-in's settings, in
`~/Library/Application Support/Notch Prompter/voice-chain.json`.

A plug-in's window shows the plug-in's own interface, at the plug-in's own
size. A plug-in without an interface of its own shows the standard list of
its parameters. If the plug-in can be resized, you can resize its window.

### After each take

When the chain is on and has an active plug-in, each take goes through it
after the app saves the take and gives it its shape:

1. The app renames the take to `<name>-original.mov`. In a take's folder,
   this is `camera-original.mov`.
2. The app decodes the audio to 48 kHz, runs it through the plug-ins faster
   than real time, and encodes it to AAC at 48 kHz. It copies the video as
   it is, without a new encode, and keeps the movie's metadata.
3. The app saves the result under the take's own name. Finder shows it, and
   the Last take link opens it.

The toolbar shows "Cleaning up voice…" and Record waits until it is done.
If the clean-up fails, the app puts the recorded take back under the take's
name and says what went wrong. The take is never lost.

Clean Up Again, under the last take, runs it through the chain again, for
example after you change a plug-in's settings. It always reads the
`-original`, so processing never stacks. Reveal Both shows the two movies in
Finder. For a take that you recorded with the chain off, the button is
Clean Up Voice.

### Sync

Plug-ins with look-ahead, such as many noise and breath removers, delay
their output by their latency. The app reads each plug-in's latency at
48 kHz, removes the chain's total latency from the start of the processed
audio, and processes that much extra at the end, so the processed audio is
exactly as long as the original and every sound stays where it was against
the picture. The movie keeps the original's duration.

Each clean-up writes lines to the `recording` log category: the chain at
the start, each plug-in's latency, and at the end the time it took, the
frames in and out, and the latency removed.

### Plug-ins run inside the app

The app loads each plug-in into its own process, as other audio hosts do,
so that each plug-in can show its own interface. Loaded in a separate
process, the installed plug-ins showed the app neither their interfaces nor
their parameters. This has a security cost. The app has camera and
microphone access, and to load plug-ins made by other developers it turns
off the hardened runtime's library validation
(`com.apple.security.cs.disable-library-validation`), so it no longer checks
who signed the code it loads. A plug-in can also crash the app. Stacey
chose this trade-off on 2026-10-12. Install only plug-ins you trust.

If the app stops during a clean-up, the take is safe. At the next launch,
the app finds an `-original` without its take and puts it back under the
take's name, and it removes the clean-up's unfinished working file. It does
this in the recordings folder and in each take's folder. The
`recording` log says what it did. A plug-in that does not load shows "Not
loadable" in the chain, and a take does not go through it.

## Signing

The app is not sandboxed. It uses the hardened runtime with the camera and
audio-input entitlements, so a notarized build can use both. It also has
`com.apple.security.cs.disable-library-validation`, so that it can load
Audio Unit plug-ins made by other developers (see Voice clean-up).

## License

MIT. See `LICENSE`.
