import MCP

public enum ServerInfo {
    public static let name = "logic-pro-mcp"
    public static let version = "0.2.3"
}

/// The 9 tools the server lists. Kept free of macOS frameworks so the Linux listing build shares them.
public enum LogicProTools {
    public static let all: [Tool] = [
        transport, organize, tracks, mixer, midi, edit, navigate, project, system,
    ]

    private static func schema(commands: [String], params: String) -> Value {
        [
            "type": "object",
            "properties": [
                "command": [
                    "type": "string",
                    "enum": .array(commands.map { .string($0) }),
                    "description": "The action to run.",
                ],
                "params": [
                    "type": "object",
                    "description": .string(params),
                ],
            ],
            "required": ["command"],
        ]
    }

    public static let transport = Tool(
        name: "logic_transport",
        title: "Logic Pro transport",
        description: """
            Start, stop and move the playhead in the open Logic Pro project: play, stop, record, \
            pause, rewind, fast_forward, toggle_cycle, toggle_metronome, toggle_count_in, \
            set_tempo, goto_position. record starts recording on armed tracks. \
            To read the current state without changing it, read the logic://transport/state resource. \
            Needs Logic Pro running on the same Mac.
            """,
        inputSchema: schema(
            commands: [
                "play", "stop", "record", "pause", "rewind", "fast_forward", "toggle_cycle",
                "toggle_metronome", "toggle_count_in", "set_tempo", "goto_position",
            ],
            params: """
                set_tempo: {tempo: 20-999 BPM}. goto_position: {bar: 1+} or {time: "HH:MM:SS:FF"}. \
                Other commands take no params.
                """
        ),
        annotations: .init(destructiveHint: false, openWorldHint: false)
    )

    public static let organize = Tool(
        name: "logic_organize",
        title: "Organize a Logic Pro session",
        description: """
            Clean up every track in the open Logic Pro project in one call: tidy names (drops .wav, \
            underscores and " copy"), color each track by instrument group, and put each group of 2+ \
            tracks into a named track stack. Groups: vocals, drums, bass, guitars, keys, orchestral, \
            synths, fx, other ("other" is colored but never stacked). Use this for a whole session; \
            use logic_tracks for one track or a hand-picked set. Run with dry_run first on a new \
            session: it returns the plan and changes nothing. Then call again with dry_run: false. \
            Applying a plan brings Logic to the front and clicks in it. It closes open stacks first, \
            which hides their members and changes track indices. A preview leaves stacks open. \
            If any are open, run logic_organize({params: {rename: false, color: false, stack: false}}) \
            to close them and get the new indices before using names or categories. Returns a report \
            of every rename, color and stack. On failure it lists completed and skipped steps and \
            the visible tracks when available. Changes already made stay in the project.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "params": [
                    "type": "object",
                    "description": "All optional.",
                    "properties": [
                        "dry_run": ["type": "boolean", "description": "Return the plan without touching Logic. Default false."],
                        "rename": ["type": "boolean", "description": "Tidy track names. Default true."],
                        "color": ["type": "boolean", "description": "Color tracks by group. Default true."],
                        "stack": ["type": "boolean", "description": "Stack groups of 2+ tracks. Default true."],
                        "stack_kind": [
                            "type": "string", "enum": ["folder", "summing"],
                            "description": "folder (default) only groups tracks; summing also routes them to one bus.",
                        ],
                        "names": [
                            "type": "object", "additionalProperties": ["type": "string"],
                            "description": "Exact names for some tracks, keyed by 0-based track index: {\"3\": \"Kick In\"}.",
                        ],
                        "categories": [
                            "type": "object", "additionalProperties": ["type": "string"],
                            "description": "Fix a track's group, keyed by 0-based track index: {\"7\": \"fx\"}.",
                        ],
                        "colors": [
                            "type": "object", "additionalProperties": ["type": "integer"],
                            "description": "Palette swatch (1-96) per group: {\"drums\": 2}.",
                        ],
                    ],
                ],
            ],
        ],
        annotations: .init(destructiveHint: false, openWorldHint: false)
    )

    public static let tracks = Tool(
        name: "logic_tracks",
        title: "Logic Pro tracks",
        description: """
            Change single tracks or a chosen set of tracks in the open Logic Pro project: select, \
            create (audio, instrument, external MIDI, drummer), delete, duplicate, rename, mute, solo, \
            arm, set_color, and track stacks (create_stack, flatten_stack, stack_add, stack_remove). \
            Track indexes are 0-based, top to bottom; read logic://tracks first to get them. To clean \
            up a whole session at once, use logic_organize instead. delete removes the track and its \
            regions. delete and duplicate refuse track stacks. flatten_stack, stack_add and stack_remove refuse summing stacks, because \
            ungrouping one can cost its channel strip and plug-ins. Color and stack commands bring \
            Logic to the front.
            """,
        inputSchema: schema(
            commands: [
                "select", "create_audio", "create_instrument", "create_drummer", "create_external_midi", "input_monitoring", "delete", "duplicate", "rename", "mute", "solo", "arm", "set_color", "create_stack",
                "flatten_stack", "stack_add", "stack_remove",
            ],
            params: """
                select: {index} or {name}. rename: {index, name}. mute/solo/arm/input_monitoring: {index, enabled}. \
                delete/duplicate: {index}. set_color: {indices: [Int], color: 1-96} (Logic's palette, \
                4 rows of 24, top-left is 1); answers changed: true when Logic recorded it, false when the \
                tracks already had it. create_stack: {indices: [Int], kind: "folder"|"summing", \
                name?}. flatten_stack: {index} of the stack's main track. stack_add/stack_remove: \
                {stack, indices}. set_color and create_stack accept {use_selection: true} instead of \
                indices. create_* take no params.
                """
        ),
        annotations: .init(destructiveHint: true, openWorldHint: false)
    )

    public static let mixer = Tool(
        name: "logic_mixer",
        title: "Logic Pro mixer",
        description: """
            Read or bypass plugin inserts and set channel strip levels in the open Logic Pro project: set_volume, set_pan, \
            set_master_volume. Track indexes are 0-based, as in logic://tracks, and change when \
            tracks are added, removed or stacked, so re-read them before retrying. Values are \
            absolute, not relative. To read current levels and plug-ins, read the logic://mixer \
            resource.
            """,
        inputSchema: schema(
            commands: ["set_volume", "set_pan", "set_master_volume", "list_plugins", "bypass_plugin"],
            params: """
                set_volume: {track, db: -144 to 6} (Logic's dB readout) or {track, value: 0.0-1.0 of \
                the fader's travel; 0.74 is 0 dB}. set_pan: {track, value: -1.0 left to 1.0 right}. \
                set_master_volume: {db} or {value}. Needs Logic's Mixer open (press X). Each write is \
                read back from Logic; the result says the level Logic shows. \
                list_plugins: {track}. bypass_plugin: {track, slot, bypassed}. Slots count visible \
                loaded inserts from zero. set_volume, set_pan, list_plugins and bypass_plugin need a \
                track name no other track has.
                """
        ),
        annotations: .init(destructiveHint: false, openWorldHint: false)
    )

    public static let midi = Tool(
        name: "logic_midi",
        title: "Send MIDI to Logic Pro",
        description: """
            Send MIDI into Logic Pro through the server's virtual MIDI port: notes, chords, CC, \
            program change, pitch bend, aftertouch, SysEx, and MMC transport (mmc_play, mmc_stop, \
            mmc_record, mmc_locate). Logic plays or records it on the selected or record-armed \
            track. Use logic_transport for normal transport control; MMC is for setups that follow \
            MIDI Machine Control. To list ports, read logic://midi/ports.
            """,
        inputSchema: schema(
            commands: [
                "send_note", "send_chord", "send_cc", "send_program_change", "send_pitch_bend",
                "send_aftertouch", "send_sysex", "create_virtual_port", "mmc_play", "mmc_stop",
                "mmc_record", "mmc_locate",
            ],
            params: """
                channel is 1-16 (default 1); other values are 0-127. velocity defaults to 100 and \
                duration_ms to 500; everything else is required. send_note: {note, velocity, \
                channel, duration_ms: 0-10000}. send_chord: {notes: [Int], velocity, channel, \
                duration_ms}. send_cc: {controller, value, channel}. send_program_change: {program, \
                channel}. send_pitch_bend: {value: -8192 to 8191, channel}. send_aftertouch: {value, \
                channel}. send_sysex: {bytes: [Int]} or {data: "F0 ... F7"}. create_virtual_port: \
                {name}. mmc_locate: {time: "HH:MM:SS:FF"}.
                """
        ),
        annotations: .init(destructiveHint: false, openWorldHint: false)
    )

    public static let edit = Tool(
        name: "logic_edit",
        title: "Logic Pro editing",
        description: """
            Run Logic Pro's edit commands on whatever is selected in the open project: undo, redo, \
            cut, copy, paste, delete, select_all, split, join, quantize, bounce_in_place, duplicate. \
            They act on the current selection and playhead, so select regions or tracks first \
            (logic_tracks select). duplicate selects everything, copies it and pastes at the playhead. \
            delete and cut remove the selection; undo reverses them.
            """,
        inputSchema: schema(
            commands: [
                "undo", "redo", "cut", "copy", "paste", "delete", "select_all", "split", "join",
                "quantize", "bounce_in_place", "duplicate",
            ],
            params: """
                quantize: {value: "1/4", "1/8", "1/16" ...} (default "1/16"). Other commands take no params.
                """
        ),
        annotations: .init(destructiveHint: true, openWorldHint: false)
    )

    public static let navigate = Tool(
        name: "logic_navigate",
        title: "Logic Pro views and markers",
        description: """
            Change what the open Logic Pro project shows: toggle_view shows or hides the mixer, \
            piano roll, score, step editor, library, inspector or automation; zoom_to_fit fits the \
            whole project in the window; create_marker adds a marker using Logic’s current snap setting. To move the \
            playhead, use logic_transport goto_position.
            """,
        inputSchema: schema(
            commands: ["toggle_view", "zoom_to_fit", "create_marker", "get_markers", "goto_marker"],
            params: """
                toggle_view: {view: "mixer"|"piano_roll"|"score"|"step_editor"|"library"|"inspector"|\
                "automation"}. get_markers: {}. goto_marker: {name} or {index}. create_marker: {} (Logic supplies the name). zoom_to_fit takes no params.
                """
        ),
        annotations: .init(destructiveHint: false, openWorldHint: false)
    )

    public static let project = Tool(
        name: "logic_project",
        title: "Logic Pro projects",
        description: """
            Open, save and close Logic Pro projects and start or quit Logic: new, open, save, \
            save_as, close, bounce, launch, quit. open and save_as take a path to a .logicx project. \
            close and quit can leave Logic's save prompt open for the person at the Mac to answer. \
            To read the project name, tempo and time signature, read logic://project/info.
            """,
        inputSchema: schema(
            commands: ["new", "open", "save", "save_as", "close", "bounce", "launch", "quit"],
            params: """
                bounce: {} opens the dialog. To export, pass {directory, filename, file_type?, bit_depth?, sample_rate?, overwrite?, timeout_seconds?}; \
                the file is checked for type, sample rate and bit depth, but its length is not compared with the project. \
                open: {path} to an existing .logicx project. save_as: {path} ending in .logicx in an \
                existing folder.
                """
        ),
        annotations: .init(destructiveHint: true, openWorldHint: false)
    )

    public static let system = Tool(
        name: "logic_system",
        title: "Server health and help",
        description: """
            Check that the Logic Pro server can reach Logic, and get help: health (which control \
            channels work, cache age, whether Logic is running), permissions (macOS Accessibility \
            and Automation status), refresh_cache (speeds up background transport reads for a few seconds; everything else is always read live), help (full param \
            docs for one tool). dialog_state reads a prompt. dialog_respond presses its named button. Call health or permissions first when other tools fail.
            """,
        inputSchema: schema(
            commands: ["health", "permissions", "refresh_cache", "help", "dialog_state", "dialog_respond"],
            params: """
                help: {category: "organize"|"transport"|"tracks"|"mixer"|"midi"|"edit"|"navigate"|\
                "project"|"system"}; leave it out for an overview. dialog_respond: {button: exact title}. Other commands take no params.
                """
        ),
        annotations: .init(destructiveHint: true, openWorldHint: false)
    )
}
