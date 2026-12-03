# Changelog

## 0.2.0 - 2026-12-03

### Added

- `logic_organize`: one call renames, colors and stacks a whole session. It sorts tracks into groups by name (drums, bass, vocals, guitars, keys, orchestral, synths, fx, other), cleans bounce clutter from names, gives each group a palette color, and stacks every group of 2 or more tracks. Supports `dry_run`, per-track name and group overrides, per-group colors, and folder or summing stacks.
- `logic_tracks set_color` now works. It colors one or many tracks through Track > Assign Track Color. It used to always fail.
- `logic_tracks create_stack`: folder or summing stacks from a list of tracks, with an optional name.
- `logic_tracks flatten_stack`, `stack_add` and `stack_remove`. Add and remove rebuild folder stacks; summing stacks are refused so their channel strip and plugins are never deleted.
- `use_selection: true` on `set_color` and `create_stack` to act on the tracks already selected in Logic.
- `logic://tracks` now reports `color`, `isStack` and `stackIndex` for each track.

### Changed

- Track selection checks that Logic took the selection before any command acts on it, and selects through Accessibility's selected-children list instead of pressing the header.
- `color` in track state is now a palette number (or `null`) instead of a description string.

## 0.1.0

First release: 8 dispatcher tools and 7 resources over CoreMIDI, Accessibility, CGEvent, AppleScript and OSC.
