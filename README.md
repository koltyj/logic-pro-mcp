# Logic Pro MCP Server

[![Swift 6.0+](https://img.shields.io/badge/Swift-6.0+-F05138.svg)](https://swift.org)
[![macOS 14+](https://img.shields.io/badge/macOS-14+-000000.svg?logo=apple)](https://developer.apple.com/macos/)
[![MCP SDK 0.12](https://img.shields.io/badge/MCP_SDK-0.12-blue.svg)](https://github.com/modelcontextprotocol/swift-sdk)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Organize and control Logic Pro from AI assistants. One call renames, colors and stacks every track in a session. The server drives Logic through **4 native macOS control channels** (CoreMIDI, Accessibility, CGEvent, AppleScript).

**9 tools, 7 resources, ~3k context tokens.** Not 100+ individual tools.

Built for anyone who opens a session full of `Audio_14.wav` tracks: mix engineers getting files from artists, producers cleaning up before a bounce, writers tidying a demo. Ask Claude to "clean up this session" and it renames, color-codes and groups the tracks into track stacks in one step.

## Organize a session in one call

```
logic_organize({})                            # rename + color + stack everything
logic_organize({params: {dry_run: true}})     # show the plan, change nothing
```

`logic_organize` reads the track list and sorts each track into a group by its name: **drums, bass, vocals, guitars, keys, orchestral, synths, fx**, or other. Then it:

1. **Renames.** Strips `.wav`/`.aif` extensions, underscores and Logic's `copy` suffixes ("Lead_Vox_01.wav" becomes "Lead Vox 01").
2. **Colors.** Gives each group its own Logic palette color.
3. **Stacks.** Puts every group (except other) with 2 or more loose tracks into a named track stack ("Drums", "Vocals"...). Folder stacks by default, summing stacks with `stack_kind: "summing"`.

You can fix anything it gets wrong in the same call, inside `params`: `names: {"3": "Kick In"}`, `categories: {"7": "fx"}`, `colors: {"drums": 2}`, or switch a step off with `rename: false`, `color: false` or `stack: false`. If a step fails, the report lists completed and skipped steps and the visible tracks when available. Changes already made stay in the project.

A preview leaves stacks open. Applying the plan closes them first, which hides their members and changes track indices. If any stacks are open, run `logic_organize({params: {rename: false, color: false, stack: false}})` to close them and get the new indices before using `names` or `categories`.

### What's supported

| Feature | Command |
|---------|---------|
| Rename + color + stack a whole session | `logic_organize` |
| Set track color (one track or many) | `logic_tracks("set_color", {indices: [0, 1], color: 3})` |
| Read track colors | `logic://tracks` (each track has `color`) |
| Create a folder or summing stack | `logic_tracks("create_stack", {indices: [2, 3, 4], kind: "folder", name: "Drums"})` |
| Ungroup a stack | `logic_tracks("flatten_stack", {index: 2})` |
| Add tracks to / remove tracks from a folder stack | `logic_tracks("stack_add", {stack: 2, indices: [7]})` |
| Read stack membership | `logic://tracks` (each track has `isStack` and Logic's track `number`; a closed stack's tracks are the numbers it skips) |
| Rename a track | `logic_tracks("rename", {index: 0, name: "Kick"})` |

Notes on how these work:

- **Colors are numbered 1 to 96.** Logic's color palette has 4 rows of 24 swatches. Number 1 is the top-left swatch, and the count goes left to right, top row first. The top row has the brightest colors.
- **Color readback is limited.** Logic does not report a track's color to Accessibility. `logic://tracks` shows the colors this server set; colors set by hand in Logic show as `null`. `set_color` checks Logic's Undo History instead, so it briefly opens that window. It answers `changed: true` when Logic recorded the color and `changed: false` when it recorded nothing, usually because the track already had that color. Regions keep their colors, but coloring a track deselects them.
- **Adding to or removing from a stack** works by ungrouping the folder stack and stacking the new set of tracks again, because Logic has no "move into stack" command.
- **Summing stacks are protected.** `flatten_stack`, `stack_add` and `stack_remove` refuse them. Flattening one in Logic removes only the grouping: the bus, plug-ins, fader, sends and routing stay, and one Undo restores the group. To tell the two apart, the server compares the stack with an audio or instrument track, and needs Volume, Pan and Record Enable shown in the track headers (Track > Configure Track Header). Of the other header options, show only Input Monitoring, Mute and Solo. Otherwise these commands refuse and change nothing.
- **One command at a time.** Track and organize calls queue behind each other, so two calls sent at once can't act on each other's selection.
- **Stack membership** comes from Logic's track numbers. A closed stack hides its tracks, so they show up as the numbers it skips. `stack_add` and `stack_remove` open or close a stack for a moment to count its tracks, then put it back. `flatten_stack` opens a closed stack to see what is in it. All three refuse stacks inside stacks and need the Mixer open. `logic_organize` closes open stacks when applying a plan without index overrides.
- **Tested in Logic Pro 13.** The track color and stack commands in this table were exercised on a real Logic 13 project. Menu and dialog names can differ across versions.
- **Show the Mixer.** Logic 13 only accepts track selection from the Mixer, so keep the Mixer open in the main window (press X in Logic). `logic_organize` opens it itself and closes it afterwards. If selection still fails, select the tracks yourself and pass `use_selection: true`.
- **Logic comes to the front.** Logic greys out its color and stack commands while it's in the background, so these commands bring it forward. Picking a color uses a real mouse click, because Logic ignores Accessibility presses there. So do mute, solo, arm and opening or closing a stack while the Mixer is closed. With the Mixer open they use its buttons, and mute, solo and arm leave Logic in the background. The pointer goes back where it was.
- **Close Logic's dialogs first.** The first MIDI command creates virtual ports. If Logic asks about a port change, use `logic_system dialog_state` to read the prompt and `dialog_respond` with the exact button title to answer it.

### Compared with other ways to organize Logic

| Tool | Renames | Colors | Creates stacks | Claude can run it |
|------|---------|--------|----------------|-------------------|
| **This server** | Yes | Yes, by category | Folder and summing | Yes |
| EasyColor | No | Yes, by name or stack | No | No |
| Logic 13 Assistant | Yes | Yes | Yes | No (Apple Creator Studio only) |
| MongLong0214/logic-pro-mcp | Yes | On a saved copy only | Folder and summing | Yes |
| rosasynthesiz/logic-pro-mcp | Yes | Yes | No | Yes |

Checked against each tool's own docs in December 2026. The MongLong0214/logic-pro-mcp row uses its v3.23.2 docs and code.

## How It Works

```
Claude ──── 9 dispatcher tools ──── logic_organize({})
         │                           logic_tracks("set_color", {indices: [3], color: 2})
         │  7 MCP resources ──────── logic://transport/state
         │  (zero tool cost)         logic://tracks
         ▼
   ┌─── LogicProMCP ──────────────────────────────┐
   │  Command Dispatcher → Channel Router          │
   │     │       │       │       │                 │
   │  CoreMIDI   AX    CGEvent  AS                 │
   │   <1ms    ~15ms    <2ms   ~200ms              │
   └───────────────────────────────────────────────┘
```

Commands use the channel that can read the result back from Logic, where there is one. A few fall back to Logic's own keyboard shortcut, and their answer then says that it is not confirmed.

## Tools & Resources

### Tools (9 dispatchers, all actions)

| Tool | Commands | Examples |
|------|----------|----------|
| `logic_organize` | Rename, color and stack the whole session | `logic_organize({params: {dry_run: true}})` |
| `logic_tracks` | select, create_audio, rename, **set_color**, **create_stack**, **flatten_stack**, **stack_add**, **stack_remove**, mute, solo, arm, input_monitoring... | `logic_tracks("set_color", {indices: [2], color: 5})` |
| `logic_transport` | play, stop, record, set_tempo, goto_position... | `logic_transport("set_tempo", {tempo: 140})` |
| `logic_mixer` | set_volume, set_pan, set_master_volume, list_plugins, bypass_plugin | `logic_mixer("set_volume", {track: 0, value: 0.8})` |
| `logic_midi` | send_note, send_cc, send_chord, mmc_play... | `logic_midi("send_note", {note: 60, velocity: 100, channel: 1, duration_ms: 500})` |
| `logic_edit` | undo, redo, cut, copy, paste, split, join... | `logic_edit("split")` |
| `logic_navigate` | toggle_view, zoom_to_fit, create_marker, get_markers, goto_marker | `logic_navigate("toggle_view", {view: "mixer"})` |
| `logic_project` | new, open, save, save_as, close, bounce, launch, quit | `logic_project("open", {path: "/path/to/song.logicx"})` |
| `logic_system` | health, permissions, refresh_cache, help, dialog_state, dialog_respond | `logic_system("help", {category: "transport"})` |

### Resources (7 URIs — zero context cost)

| URI | Description | Refresh |
|-----|-------------|---------|
| `logic://transport/state` | Playing/recording/tempo/position/cycle/metronome; leaves out what the Control Bar hides | at most 1s old |
| `logic://tracks` | All tracks: mute/solo/arm, color, stack membership | read live |
| `logic://tracks/{index}` | Single track detail | read live |
| `logic://mixer` | All channel strips: volume, pan, plugins | read live, needs the Mixer open |
| `logic://project/info` | Project name, tempo, time signature, track count; sample rate as saved | read live |
| `logic://midi/ports` | Available MIDI ports | read live |
| `logic://system/health` | Channel status, cache, permissions | on-demand |

## Installation

### Quick Install (Script)

```bash
curl -fsSL https://raw.githubusercontent.com/koltyj/logic-pro-mcp/main/Scripts/install.sh | bash
```

### Download Binary

Grab the latest universal macOS binary from [GitHub Releases](https://github.com/koltyj/logic-pro-mcp/releases), then:

```bash
chmod +x LogicProMCP
sudo mv LogicProMCP /usr/local/bin/
```

### Build from Source

Requires Swift 6.0+ and macOS 14+.

```bash
git clone https://github.com/koltyj/logic-pro-mcp.git
cd logic-pro-mcp
swift build -c release
# Binary at .build/release/LogicProMCP
```

### Register with Claude Code

```bash
claude mcp add --scope user logic-pro -- LogicProMCP
```

### Claude Desktop (One-Click Bundle)

Download `logic-pro-mcp.mcpb` from the [latest release](https://github.com/koltyj/logic-pro-mcp/releases/latest) and double-click it. Claude Desktop installs it as an extension. You don't need the binary or the config below. Then grant the [permissions](#only-claude-desktop).

The server is also listed in the [official MCP Registry](https://registry.modelcontextprotocol.io) as `io.github.koltyj/logic-pro-mcp`.

### Claude Desktop (Manual Config)

Add to `~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "logic-pro": {
      "command": "/usr/local/bin/LogicProMCP",
      "args": []
    }
  }
}
```

## Permissions

| Permission | Needed for | Where |
|------------|------------|-------|
| **Accessibility** | Almost everything | System Settings > Privacy & Security > Accessibility. macOS 27 reportedly calls this list "Device Control and Data Access" |
| **Automation** | Only `save_as` and `quit` | System Settings > Privacy & Security > Automation |

Which app needs them depends on how the server is started.

### Only Claude Desktop

You don't need a terminal.

1. Ask Claude to run `logic_system("permissions")`. It shows what is granted and, while Accessibility is missing, the path of `LogicProMCP`.
2. In the Accessibility list, press +, then Shift+Cmd+G, paste that path and turn `LogicProMCP` on. Add `LogicProMCP` itself, not Claude or a terminal.
3. Ask for `logic_system("permissions")` again. If it still says NOT GRANTED, quit and reopen Claude Desktop.
4. For `save_as` and `quit`: with Logic open, ask Claude for `logic_project("save_as", ...)`, choose Allow when macOS asks, then ask again. This step has not been tested with the one-click bundle yet.

After updating from 0.2.3 or earlier, remove `LogicProMCP` from the Accessibility list and add it again.

### Claude Code, or another client started from a terminal

Add your terminal app to the Accessibility list. To let macOS show its consent dialogs, run this in the same terminal app:

```bash
LogicProMCP --request-permissions
```

It launches Logic Pro first if needed. To see the state without asking for anything:

```bash
LogicProMCP --check-permissions
```

- The Automation pane has no "add" button. An entry appears there only after an app has asked, so until then the check says `NOT GRANTED (not yet requested)`.
- A binary you build yourself gets a new signature with each build, so macOS may ask again.

If a request was previously denied, macOS will not ask again until it is reset:

```bash
tccutil reset AppleEvents <host-bundle-id>   # e.g. com.apple.Terminal
```

## Usage

Once registered, ask your AI assistant naturally:

- *"Clean up this session"* — `logic_organize({})`
- *"Show me how you'd organize this before you change anything"* — `logic_organize({params: {dry_run: true}})`
- *"Color and stack the tracks by group, without renaming"* — `logic_organize({params: {rename: false}})`
- *"Put the drums in a summing stack"* — `logic_tracks("create_stack", {indices: [...], kind: "summing", name: "Drums"})`
- *"What tracks do I have?"* — reads `logic://tracks` resource
- *"Mute track 3"* — `logic_tracks("mute", {index: 3, enabled: true})`
- *"Set tempo to 128"* — `logic_transport("set_tempo", {tempo: 128})`
- *"Play a C major chord"* — `logic_midi("send_chord", {notes: [60,64,67], ...})`
- *"Show me the mixer"* — `logic_navigate("toggle_view", {view: "mixer"})`

For full command reference: `logic_system("help", {category: "all"})`

## Architecture

### Channel Routing

| Channel | Latency | Used For |
|---------|---------|----------|
| **CoreMIDI** | <1ms | Note/CC/sysex sending, MMC commands |
| **Accessibility** | ~15ms | State reading, UI button clicks, slider values |
| **CGEvent** | <2ms | Keyboard shortcuts with Logic Pro frontmost |
| **AppleScript** | ~200ms | `save_as` and `quit` only |

### State Cache

Only the transport is read in the background. Tracks, the Mixer and project info are read when
a client asks, because in a large session they take thousands of Accessibility calls:

- **Active** (used <5s ago, Logic in front): every 500ms
- **Light** (5-30s idle, or Logic in the background): every 5s
- **Idle** (>30s): every 30s

Polling pauses while a command runs. If the last transport reading is over a second old, a
client gets a new one. If Logic stops answering, a read gives up at the first 2-second timeout
and says so.

### Context Efficiency

| Approach | Tools | Resources | Context Cost |
|----------|-------|-----------|-------------|
| Typical MCP server | 100+ tools | 0 | ~40k tokens |
| **This server** | **9 tools** | **7 resources** | **~3k tokens** |

75 commands, 90% less context.

## Limitations

Logic Pro does not expose a programmatic API. This server works within macOS platform constraints:

- UI element paths may change between Logic Pro versions
- Keyboard transport uses Logic's factory numeric keypad assignments for Play, Stop, and Pause. Keep these assignments when customizing key commands.
- Some deep state (automation curves, region MIDI data) is not exposed via Accessibility
- AX element labels are localized; built-in spellings cover English and Traditional Chinese (see [Localization](#localization)). Commands that use Logic's menus (creating, deleting, renaming and coloring tracks, stacks, markers, new, save and close) need Logic in English
- Deleting and duplicating refuse track stacks, because the tracks inside would go along
- The playhead position includes division and tick only when Logic's display shows them
- Plugin names come from the channel strip as displayed, so long names are truncated (e.g. `RX 10 Repa`), and inserts are only readable while the strip's insert area is visible
- Plugin parameters can't be read or changed; inserts can be listed and bypassed
- Setting volume or pan and reading or bypassing inserts need the Mixer open in the main window (press X) and a track name no other track shares, so a write cannot land on the wrong strip
- Undo and redo use the Edit menu in English and Cmd+Z / Shift+Cmd+Z in other languages, where they cannot be confirmed
- Recording needs the Record button in the Control Bar, and tempo and count-in need the Control Bar to be visible
- Track color is write-only from Logic's side; see the notes under "What's supported"

This is the ceiling for Logic Pro automation given Apple's constraints.

### Bouncing

`logic_project("bounce", {...})` with a `directory` and `filename` runs the whole
Bounce flow and returns once the file is written:

```
logic_project("bounce", {
  directory: "~/Music/Bounces",   // must exist
  filename: "mix",                // ".wav" is added for you
  file_type: "wav",               // wav | aiff | caf (default wav)
  bit_depth: 24,                  // 16 | 24 | 32 (float); omit to keep Logic's setting
  sample_rate: 48000,             // omit to keep Logic's setting
  overwrite: false,
  timeout_seconds: 600
})
→ {"path": "/Users/you/Music/Bounces/mix.wav", "bytes": 83361392, "duration_seconds": 289.449, "sample_rate": 48000, "bit_depth": 24, "note": "..."}
```

It writes exactly one PCM file (other destinations such as MP3 are switched off),
bounces the range Logic would use (the cycle range when Cycle is on), and drives
the dialog by role, identifier and value rather than by localized text. It sets Format
to Interleaved in English. In other
languages, set Format to Interleaved in the Bounce dialog once, because Split writes one
file per channel.

Logic writes to a temporary name first. The server moves it to yours only after checking
that it is audio of the requested type, sample rate and bit depth, so a failed bounce never
replaces an existing file. It can't compare the length with the project's bounce range, so
check `duration_seconds`. If a bounce is cancelled or times out, the temporary file is
deleted, or named in the error while Logic may still be writing it. Without parameters, `bounce` just opens the dialog as before.

### Localization

Logic Pro localizes most AX descriptions, so the server matches every known
spelling of each label (`Sources/LogicProMCP/Accessibility/AXLabels.swift`).
English and Traditional Chinese are built in. To add a language:

1. Run `swift Scripts/ax-dump.swift 8` with Logic Pro open (add `--focused`
   to dump an open dialog) and note the descriptions Logic shows.
2. Add them to `AXLabels.swift` and open a PR, or, without rebuilding, point
   `LOGIC_PRO_MCP_AX_LABELS` at a JSON file of extra spellings:

```json
{ "mute": ["Stumm"], "mixer": ["Mixer"], "bypass": ["Bypass"] }
```

The keys are the label keys in `AXLabels.swift`.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## Development

```bash
# Build debug
swift build

# Build release
swift build -c release

# Run tests
swift test

# Check permissions without starting server
.build/debug/LogicProMCP --check-permissions

# Request permissions (shows the macOS consent dialogs)
.build/debug/LogicProMCP --request-permissions
```

### Project Structure

```
Sources/LogicProMCP/
  main.swift                 # Entry point
  Server/                    # MCP server + config
  Dispatchers/               # 9 MCP tool dispatchers
  Resources/                 # 7 MCP resource handlers
  Channels/                  # 4 communication channels
  Accessibility/             # AX API wrappers
  MIDI/                      # CoreMIDI engine + MMC
  State/                     # Cache + transport poller
  Utilities/                 # Logging, permissions, process utils
```

## License

MIT
