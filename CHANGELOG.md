# Changelog

## Unreleased

### Fixed

- `logic_organize` recognizes more studio abbreviations and keeps distinct bounce names. It resends colors, checks the project before each write, and refuses index overrides while stacks are open. On failure it lists completed and skipped steps and reports the visible tracks when available.
- `logic_tracks` mute, solo and arm set the state you ask for. They used to toggle it, so "unmute track 3" could mute it. If the current state can't be read, they return an error instead of guessing. (#39)
- `install.sh` piped through `curl | bash` always takes the checksummed release download. It used to fall back to the parent of the current folder and could build and `sudo install` whatever Swift package was there. (#40)
- The server no longer crashes when it receives a large batch of MIDI. It also keeps SysEx messages longer than 256 bytes whole, including ones macOS delivers in several pieces. A SysEx over 1 MiB is dropped. (#58)
- Incoming MIDI and OSC no longer pile up in memory while the server runs.
- Release binaries are signed with a Developer ID certificate on both the Apple Silicon and Intel halves. In 0.2.3 the Intel half was unsigned, which may be why macOS ignored the Accessibility permission. After updating from 0.2.3 or earlier, remove LogicProMCP from the Accessibility list and add it again. Later releases should keep the permission. (#57, #58)
- `install.sh` source builds are signed on both halves too, but ad-hoc, so macOS may ask you to grant Accessibility again after each rebuild. (#58)
- A malformed OSC packet no longer crashes the server. (#57)
- The Accessibility help now tells Claude Desktop users to add LogicProMCP itself instead of a terminal app. (#57)

### Security

- The OSC listener on UDP port 7000 accepts packets only from this Mac. It used to accept them from the whole local network. If you send OSC to it from another device, that no longer works. (#57)

### Removed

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
- `logic_tracks flatten_stack`, `stack_add` and `stack_remove`. Add and remove rebuild folder stacks. All three refuse summing stacks, so their channel strip and plugins are never deleted.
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
