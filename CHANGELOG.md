# Changelog

## 0.3.0 - 2026-12-30

### Added

- `logic_mixer` list_plugins and bypass_plugin read a strip's inserts and switch one on or off.
- `logic_project` bounce with a `directory` and `filename` runs the whole bounce. It checks that the file is audio of the requested type, sample rate and bit depth before replacing anything, and returns its path, size and length. It does not compare the length with the project.
- `logic_mixer` set_volume and set_master_volume take `db`, Logic's own readout, as well as `value`.
- `logic_tracks` input_monitoring and create_external_midi, `logic_navigate` get_markers, `logic_transport` toggle_count_in, and `logic_system` dialog_state and dialog_respond.
- Track, mixer, transport and bounce controls are recognized in Traditional Chinese as well as English. Commands that use Logic's menus, such as creating tracks, saving, coloring and markers, still need Logic in English. For other languages, point `LOGIC_PRO_MCP_AX_LABELS` at a file of label spellings.
- `--request-permissions` asks macOS to show its consent dialogs. `--dump-transport` prints the Control Bar for bug reports.

### Changed

- Tempo, volume and pan report success only after reading the result back from Logic. So do play and stop when the Control Bar shows their buttons; otherwise the answer says the command was sent but not confirmed. record needs its button in the Control Bar and refuses without it. Changing tempo or a fader stops if you switch projects partway. Volume and pan need the Mixer open and a track name no other track shares. (#56)
- Tempo, volume and pan no longer fall back to OSC, and play, stop, record and pause no longer use MMC. Logic ignores both unless it is set up for them, so the server could report a change that never happened. If the Control Bar is hidden, play and stop use Logic's own keys.
- `logic_project` new, open, save and close check the result in Logic before reporting success. save_as does not.
- Track delete and duplicate check that the track you asked for is the one that changed, and say what happened if it isn't. Both refuse track stacks. Creating audio, instrument and external MIDI tracks is confirmed from the track list.
- Commands that lose their target return an error. mute, solo, arm and rename used to act on the first track, goto_position on bar 1, toggle_view on the Mixer, and MIDI commands sent note 60 or value 0.
- `logic://transport/state` leaves out the parts of the position Logic doesn't show. `logic://tracks` reports each track's `volumeDb` and `pan` from its header; `volume` was always 0 and is gone. Tracks and strips leave out any control Logic doesn't show or can't read, instead of reporting it as off or 0.
- Some response fields changed, so check any script that reads them:

  | Response | Removed or renamed | Now left out when Logic doesn't show it or it can't be read |
  |---|---|---|
  | `logic://transport/state` | `isPaused` and `sampleRate` are gone | `isPlaying`, `isRecording`, `isCycleEnabled`, `isMetronomeEnabled`, `tempo`, `position`, `timePosition` |
  | `logic://tracks` | `volume` is now `volumeDb`, as text | `isMuted`, `isSoloed`, `isArmed`, `isSelected`, `volumeDb`, `pan` |
  | `logic://mixer` | `sends` is gone. `volume` and `pan` use the units set_volume and set_pan take, and `volumeDb` is new | `volume`, `volumeDb`, `pan`, `eqEnabled`, `plugins` |
  | `logic://project/info` | `bitDepth` is gone | `sampleRate`, `tempo`, `timeSignature`, `trackCount` |
  | `logic://system/health` and `health` | The OSC channel is gone from `channels` | |
  | mute, solo, arm | `toggled` is now `muted`, `soloed` or `armed`. `name` and `changed` are new | |
  | set_tempo, set_volume, set_pan, set_master_volume, toggle_cycle, toggle_metronome | JSON is now a sentence that says what Logic shows | |

- `logic_navigate` create_marker no longer takes a name. Logic supplies it.
- While Logic shows a dialog, commands stop and quote it instead of acting behind it. MIDI and MMC commands still go through.
- `logic://mixer` returns an error when the Mixer is closed. It used to return an empty list or old values. `logic://project/info` reads the time signature from Logic and the sample rate from the saved project. It leaves out what it can't read, including the sample rate while there are unsaved changes. It always said 44.1 kHz, 24-bit and 4/4 before.
- goto_marker moves the playhead only in the project whose markers it read, and no longer falls back to typing a position.

### Fixed

- `logic_organize` recognizes more studio abbreviations and keeps distinct bounce names. It checks the project before each write, and refuses index overrides while stacks are open. On failure it lists completed and skipped steps and reports the visible tracks when available.
- Every color lands. Logic applied only the first color of a run, while `logic_organize` and `set_color` reported all of them as accepted, because the menu title they checked was already there from the first one. A color now counts as applied only when Logic's Undo History gains a new color entry. Otherwise the answer says that Logic recorded no change, or that it can't be confirmed. The server opens the Undo History and Color windows while it colors and closes the ones it opened, which also makes the stack step much faster.
- Colors go to tracks, never to regions. If a track had regions and a stack had just been closed, the color changed the regions and left the track as it was. The server now deselects all regions before every color and checks that none is selected right before the click. If it can't be sure within 2 seconds, or another project is in front by then, it refuses.
- Renaming no longer fails at random, which used to stop most `logic_organize` runs partway and leave new stacks unnamed. The server typed into whichever name field had keyboard focus, and did not find Rename Track while Logic still showed "Rename 2 Tracks" for an earlier selection.
- A bus without a track no longer makes every track unselectable when the output track is shown. If the Mixer's strips can't be matched to the tracks, the error says so.
- If the project changes while a stack is being created, its dialog is closed. The report says when a color, name or stack may already have been applied.
- `logic_organize` finishes when another app comes to the front during the run. It used to stop, or leave a new stack with Logic's own name, such as "Sub 7".
- If a new stack can't be named, the next `logic_organize` in the same session names it. Any other stack with a name like "Sub 7" is left alone and reported as not named, because you may have chosen that name.
- `logic_organize` works with the Mixer closed. It shows the Mixer while it runs and closes it afterwards. It used to stop partway.
- After a stack opens or closes, Logic shows the old tracks for a moment. The server now waits until the list fits the stacks' arrows before the next step, so `logic_organize` no longer stops there and never reports positions from an old list.
- An open Browser no longer stalls reading tracks, and its rows are never reported as tracks. If the track list can't be found, you get an error that says why. (#55)
- The server puts far less load on Logic. Only the transport is read in the background now. It pauses during commands and slows down when idle or when Logic is in the background. Tracks, the Mixer and project info are read when asked for, each in one pass.
- If Logic stops answering, a read gives up after the first 2-second timeout and says so. It used to wait on every remaining track and could then report wrong states as real.
- `logic_project` open gives up waiting for macOS after 30 seconds. save_as no longer holds up other commands while macOS waits for you to allow Automation.
- `logic://transport/state` reads play, record, tempo and position from Logic 13's Control Bar.
- Creating, duplicating and deleting tracks brings Logic to the front first, because Logic disables those menu commands in the background.
- Undo and redo fall back to Cmd+Z and Shift+Cmd+Z when Logic's Edit menu is not in English. In English they are confirmed from the Edit menu.
- flatten_stack, stack_add and stack_remove work only on a stack that is proven to be a folder stack. Flattening a summing stack removes only its grouping: the bus, plug-ins, fader, sends and routing stay, and one Undo restores the group. The only proof is the stack's own track header, checked again right before flattening. If that doesn't settle it, the commands say what to do next and change nothing. A refusal leaves every stack open or closed as it was. All three need the Mixer open, and refuse stacks inside stacks, also when a closed stack hides one. If a stack cannot be built again after it was flattened, the answer says which one and how to get it back in Logic.
- `logic://mixer` names strips by their name field. In a large project Logic described some strips with numbers, so 17 of 63 had wrong names, and set_master_volume could not find the master.
- Opening or closing a stack in Logic while a command runs can no longer make the server press a button on another track. Logic reuses its buttons for other tracks at that moment, so the server now finds the track again by number and name right before each press, and presses the button in the Mixer when that is open. If a click has no visible effect, the answer says so instead of "nothing was changed". mute, solo and arm also answer with the track's name, are more than a second faster, and leave Logic in the background when the Mixer is open.
- Closing stacks, mute, solo and arm work on tracks scrolled out of view. The server used to click where the track would have been. No click is sent when another app's window, such as a macOS permission prompt, is at that spot.
- stack_add and stack_remove work on the last stack in the project.
- Track duplicate works after a project was closed and another opened. Logic keeps showing the command as disabled until its menu is opened.
- toggle_view mixer and inspector press the button in the toolbar. In Logic 13 they pressed a hidden copy that does nothing.
- Remembered track colors no longer carry over to another project, and a stack keeps its color when one of its tracks has the same name.
- Listing MIDI ports no longer creates the server's own ports.
- Another app that comes to the front no longer stops a command at once. The server asks Logic to come forward again for up to 10 seconds per command, and then says which app keeps coming forward. Clicks and keystrokes are sent only while Logic is in front.
- The server no longer says "Logic Pro is not running" while Logic is open. macOS sometimes finds no running Logic at the moment when another app comes forward.
- `logic_project` save works while another app is in front. Logic accepted the command in the background and did nothing.
- A bounce that is cancelled or takes too long no longer leaves Logic rendering. The server stops the render and deletes its unfinished file. If it can't be sure that the render has ended, it says so and leaves the file.
- A bounce sets Format to Interleaved when Logic runs in English. With Split, Logic wrote one file per channel and the bounce timed out. A folder whose name Logic shows in another language no longer cancels the bounce.
- create_marker waits for the Marker List to show the new marker before it reports a failure.
- MIDI commands keep working when Logic's windows cannot be read, for example without Accessibility permission.
- `logic_tracks` mute, solo and arm set the state you ask for. They used to toggle it, so "unmute track 3" could mute it. If the current state can't be read, they return an error instead of guessing. (#39)
- `install.sh` piped through `curl | bash` always takes the checksummed release download. It used to fall back to the parent of the current folder and could build and `sudo install` whatever Swift package was there. (#40)
- The server no longer crashes when it receives a large batch of MIDI. It also keeps SysEx messages longer than 256 bytes whole, including ones macOS delivers in several pieces. A SysEx over 1 MiB is dropped. (#58)
- Incoming MIDI no longer piles up in memory while the server runs.
- Release binaries are signed with a Developer ID certificate on both the Apple Silicon and Intel halves. In 0.2.3 the Intel half was unsigned, which may be why macOS ignored the Accessibility permission. After updating from 0.2.3 or earlier, remove LogicProMCP from the Accessibility list and add it again. Later releases should keep the permission. (#57, #58)
- `install.sh` source builds are signed on both halves too, but ad-hoc, so macOS may ask you to grant Accessibility again after each rebuild. (#58)
- toggle_view library presses its button in the Control Bar, which opens the Browser in Logic 13. It used to press Y, which opens Smart Controls there. If the button is hidden, it says so.
- The Accessibility help now tells Claude Desktop users to add LogicProMCP itself instead of a terminal app. (#57)

### Removed

- The OSC channel and its listener on UDP port 7000. No command uses it any more, and nothing read what it received. In 0.2.3 it accepted packets from the whole local network, and a malformed one could crash the server. (#57)
- `logic_edit` quantize. It opened Go To Position and ignored its value, and Logic 13 has no menu command that takes one.
- `logic_tracks` create_drummer. It sent a guessed shortcut that was never confirmed.
- `logic_transport` set_cycle_range, which always returned an error. (#37)

## 0.2.3 - 2026-12-03

### Added

- `logic-pro-mcp-listing-linux-x86_64` and `-aarch64` on each release: a Linux build that lists the same 9 tools and 7 resources, so directories such as Glama can inspect and score them. It can't control Logic, so every tool call returns an error that points to the macOS install.
- Every tool now has a title, MCP annotations (read-only, destructive, open-world), a `command` enum, and descriptions of each parameter.

### Changed

- Tool descriptions say when to use each tool, which tool to use instead, and what each command changes in Logic.
- Removed commands that always failed: `logic_mixer` set_send, set_output, set_input, toggle_eq, reset_strip, insert_plugin and bypass_plugin; `logic_navigate` goto_bar, goto_marker, delete_marker, rename_marker and set_zoom; `logic_edit` normalize; `logic_project` bounce; `logic_tracks` create_external_midi. None had a working route to Logic. A test now checks that each tool lists exactly the commands its code handles.

## 0.2.2 - 2026-12-03

### Added

- `logic-pro-mcp.mcpb`, a one-click bundle for Claude Desktop, attached to each release.
- A listing in the official MCP Registry as `io.github.koltyj/logic-pro-mcp`. Each release tag publishes the new version there.
- `glama.json`, so the Glama directory knows who maintains the server.

### Changed

- `manifest.json` now follows the MCP Bundle format.

### Docs

- README says who the organize tool is for and compares it with EasyColor, Logic 13's Assistant and the two most-starred other Logic MCP servers.
- GitHub description and topics now name track colors, track stacks and session organization.

## 0.2.1 - 2026-12-03

### Fixed

- The release build. 0.2.0 was tagged but its build failed, so it was never published. 0.2.1 has the same features as 0.2.0.

## 0.2.0 - 2026-12-03

### Added

- `logic_organize`: one call renames, colors and stacks a whole session. It sorts tracks into groups by name (drums, bass, vocals, guitars, keys, orchestral, synths, fx, other), cleans bounce clutter from names, gives each group a palette color, and stacks every group of 2 or more loose tracks (tracks in the "other" group are colored but not stacked). Supports `dry_run`, per-track name and group overrides, per-group colors, and folder or summing stacks.
- `logic_tracks set_color` is implemented. It colors one or many tracks through Track > Assign Track Color. It used to always return an error.
- `logic_tracks create_stack`: folder or summing stacks from a list of tracks, with an optional name.
- `logic_tracks flatten_stack`, `stack_add` and `stack_remove`. Add and remove rebuild folder stacks. All three refuse summing stacks, so their grouping is never lost.
- `use_selection: true` on `set_color` and `create_stack` to act on the tracks already selected in Logic.
- `logic://tracks` now reports `color`, `isStack` and Logic's track `number` for each track.

### Changed

- Track and organize calls run one at a time, so overlapping calls can't act on each other's selection.
- Track selection checks that Logic took the selection before any command acts on it, and selects through Accessibility's selected-children list instead of pressing the header.
- Every color, stack, rename and organize command was run against a real Logic 13 project, as well as tests against a fake Logic.
- `rename` now uses Track > Rename Track and checks the new name. Logic 13's name field can't be typed into through Accessibility, so the old rename reported success and changed nothing.
- Track selection goes through the Mixer, which Logic 13 accepts; the track list ignores it.
- Colors are numbered 1 to 96 by palette position.
- Each Logic 13 workaround keeps the older route as a fallback for earlier Logic versions: selecting a track by pressing its header, typing straight into the name field, the "Folder Stack" dialog spelling, View > Show Colors, and Accessibility presses before real clicks. These fallbacks were not tested on a Logic version before 13.
- Logic is brought to the front through Launch Services (`open -b`) instead of AppleScript, so the server also works under hosts that can't send Apple Events.
- `color` in track state is now a palette number (or `null`) instead of a description string.

## 0.1.0

First release: 8 dispatcher tools and 7 resources over CoreMIDI, Accessibility, CGEvent, AppleScript and OSC.
