# Changelog

All notable changes to this project are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added

- Record from any app with ⌃⌥⌘R. It starts a take, cancels its countdown, or
  stops and saves it, without bringing Notch Prompter forward, and a take
  stopped this way does not open Finder. Change it, turn it off, or restore
  it in Prompter Settings. It needs no new permission.
- Mark a moment in a take with ⌃⌥⌘M from any app. The prompter shows how many
  markers the take has. They go in `take.json` as seconds into the take, from
  the moment of the key press. A take of the camera alone gets a
  `<name>.take.json` beside its movie, only when it has markers. `take.json`
  stays at version 1: `markers` is a new field, and `display` is missing only
  in the new file.
- Control the scroll from any app: ⌃⌥⌘Space pauses and resumes it, and ⌃⌥⌘→
  goes to the next paragraph, during a rehearsal or a recording. At other
  times the app leaves these combinations to other apps.
- Hide the prompter during a take, with the Prompter toggle, ⇧⌘P, or ⌃⌥⌘T
  from any app. The countdown or the recording goes on, the scroll keeps its
  place, and a small panel keeps showing the recording badge and the time.
- A recording indicator on the prompter. A row under the script shows a red
  badge with REC and the time while a take records, and plain grey words for
  the countdown, a rehearsal, saving, and the voice clean-up. The badge, and
  the time in the toolbar, start with the camera's first picture, not with
  the end of the countdown; until then both show "Starting…". The row has
  its own space, so the prompter is 16 points taller and the speed no longer
  covers the last line of the script.
- Screen recording. Choose a display under Screen Recording in the right
  column, and each take becomes a folder with `camera.mov`, `screen.mov`,
  and `take.json`. `screen.mov` is the display at its own pixel size in
  HEVC, with a copy of the microphone and the system audio on separate
  tracks, and without the prompter. Both movies start at the same moment,
  have the same duration, and stay in sync: in a simulated take of 35
  minutes with drifting clocks, everything stayed within half a millisecond.
  If the screen recording stops during a take, the camera goes on. Off is
  the default, and a take is then a single movie, as before. Not yet
  checked with a real display.
- The log says how many frames and how much sound a take lost.
- Voice clean-up. Edit Chain… in the new Voice section opens a window that
  lists the Audio Unit effects installed on the Mac. Add them to a chain,
  put them in order, bypass or remove them, and set each one up in its own
  window. The app remembers the chain and each plug-in's settings. With Clean up each take
  on, each take's audio goes through the chain after it is saved: the take
  as recorded is kept as `<name>-original.mov`, and the processed take
  keeps the take's name, with its video copied as it is and its sync exact.
  The toolbar shows "Cleaning up voice…" until it is done. Clean Up Again
  runs the last take through the chain again, always from the original, and
  Reveal Both shows both files. If a clean-up fails, the recorded take
  goes back under its name.
- Plug-ins load inside the app, so each one shows its own interface, like
  in other hosts; a plug-in without one shows the standard parameter view.
  The window opens at the plug-in's size and follows it when the plug-in
  resizes itself. Out of process, the installed plug-ins showed neither
  their interfaces nor their parameters. The app now has the
  `com.apple.security.cs.disable-library-validation` entitlement, and a
  plug-in crash ends the app; Stacey chose this on 2026-10-12.
- A clean-up that was cut off (the app quit or crashed, or the power went)
  is finished at the next launch: an `-original` without its take goes
  back under the take's name, and leftover working files are removed. The
  `recording` log says what was done. A take's name never ends in
  `-original`; a script titled "The Original" records as
  `...-the-original-take.mov`.

- Microphone mode under the microphone picker. The Mic Mode row shows
  whether the microphone is in Standard, Voice Isolation, or Wide Spectrum
  mode, and Open Microphone Modes… opens the system panel. The app cannot
  set the mode. When the mode in use is not the one chosen in Control
  Center, the row says so in orange. Each take's log records both modes at
  the start of the take. An optional Mic Modes toolbar button opens the
  same panel; add it with Customize Toolbar.
- Vertical takes use the camera's native portrait format when it has one.
  On the MacBook Pro camera a vertical take is now the full 1080x1920
  frame instead of a 608x1080 cut, the preview is not dimmed, and Center
  Stage frames for the portrait image. The camera switches when you choose
  the format or change the camera, not at Record. Cameras without a
  portrait format, such as an iPhone, keep the centre cut. The log says
  which format the camera switched to and, at each take start, whether the
  take is native or cut.
- Edge Light in the effects panel (macOS 26.2 and later). The row shows
  whether the camera's format supports it, whether Control Center has it
  on, and whether it is showing. When it is on but not showing, a note
  says that Automatic mode turns it on only in low light and that Video
  Effects can set it to On. It is read-only, like Portrait and Studio
  Light. Each take's log records the Edge Light state at the start.
- Video format: record a take as Horizontal (16:9) or Vertical (9:16). The
  choice is next to the camera preview and is remembered. A vertical take
  is cut from the centre of the camera's frame, at full height, while it
  records; the preview dims what the take will not keep. After each take
  the app checks the movie's shape and, if the encoder did not cut it,
  re-crops it by export. Vertical takes end in `-vertical`, and the toolbar
  shows "Vertical" while one records.

### Changed

- All takes are now written with video and audio data outputs and
  `AVAssetWriter`, in place of `AVCaptureMovieFileOutput`. The encoder
  settings are the ones AVFoundation recommends for the session, with the
  audio at 48 kHz as before. If the camera or the microphone is
  disconnected during a take, the app saves what it has and says why the
  take stopped. Not yet checked with a real camera.
- The camera preview shows the camera's whole frame, in the camera's own
  shape, instead of filling a 16:9 box.
- Takes record audio at 48 kHz instead of the session preset's 24 kHz.

- The prompter grows out of the notch instead of hanging below it. The panel
  starts at the screen's top edge, is pure black, and has the notch's
  outline, with concave curves into the top edge and rounded bottom
  corners. The text starts just under the camera housing. Without a notch,
  the same shape hangs from the top centre of the display.
- The prompter panel sits one level higher, above the menu bar's status
  items.
- Prompter text has more room at the sides (28 points instead of 16), so it
  clears the panel's rounded bottom corners. Lines fade in at the bottom
  edge and out at the top edge instead of being cut off.
- The run controls moved from the session column to a customizable toolbar:
  the Prompter toggle and Rehearse on the left, the take status in the
  centre, and speed, Prompter Settings, Video Effects, and Record (Stop
  during a run) on the right. Tooltips name the keyboard shortcuts. The
  session column keeps the camera, the effects state, and the last take.
- The main window is at least 1000 points wide, so the toolbar fits.

### Fixed

- After quick Horizontal and Vertical changes, the preview could show the
  landscape image inside a portrait frame while the log said the camera
  had switched to its native format. On macOS the `.high` session preset
  could take the format back, because the app released the camera's lock
  right after setting it. The app now holds the lock while Vertical uses
  the native format, and sets the preset format back itself for
  Horizontal. The log says when a format does not hold after the change.
- Horizontal takes could come out cropped after a run that ended in
  Vertical. The app took the camera's format at launch to be the session
  preset's choice, but the camera still held the portrait format from the
  previous run, so Horizontal "went back" to 1080x1920. The app no longer
  relies on the preset: it chooses and locks a 16:9 format for Horizontal
  and a 9:16 format for Vertical, keeping every effect the camera's most
  capable format supports. Only a camera with no format of the take's
  shape uses the preset and the crop.

### Added

- Script library: Markdown scripts in `~/Documents/Notch Prompter/Scripts`,
  with create, rename, edit, and autosave. A `Welcome.md` sample on first run.
- Script parsing to prompter text, with `[pause]`, `[pause N]`, and
  `[note: …]` cues, headings as notes, and HTML comments hidden.
- Prompter panel under the notch, or at the top centre without one, above
  the menu bar and on every Space.
- Scroll engine in words per minute, with pauses, nudges, paragraph jumps,
  a countdown, and live text-size changes that keep your place.
- Keyboard control while the prompter shows.
- Camera and microphone selection, including Continuity Camera, following
  device connects and disconnects.
- Live state of Portrait, Studio Light, background replacement, Center Stage,
  and reactions. A Center Stage switch (cooperative mode), reaction buttons,
  and a button for the system Video Effects panel.
- Recorded takes: countdown, then prompter and recording together, saved as
  QuickTime movies in `~/Movies/Notch Prompter/` and shown in Finder.
- Permission notices with links to the Camera and Microphone privacy panes.
