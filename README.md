# yatta

**Yet Another Text-based TODO App.**
Also 「やった」: *"did it!"* — which is the part that matters.

A fast, colourful desktop todo list whose entire database is a folder of
markdown files you own.

There is no sync service, no account and no binary store. Each task is one
`.md` file with YAML frontmatter, which means your text editor, your git
history and any AI agent can all read and write your tasks without going
through an API.

## Why markdown files

The point of the format is that *nothing* needs yatta to be running. An agent
can add a task with a single `echo`, or ask the app for typed tools instead
with `yatta --mcp`. You can grep your backlog. You can commit it, sync it with
Nextcloud, or open it on a machine that has never heard of this app.

```markdown
---
id: m1k2j3h4abcd
title: Ship the v1 beta
status: todo
priority: high
due: 2026-09-15
tags: [work, release]
created: 2026-08-31
---

Cut the release branch, run the snap build, then post in #announce.
```

Every field is optional. A file containing nothing but `# Renew the passport`
is a valid task. The full format is documented in the `README.md` that yatta
writes into your vault on first run.

## Stack

| Layer     | Choice                  | Why                                                        |
|-----------|-------------------------|------------------------------------------------------------|
| Shell     | Tauri 2 (Rust)          | ~10 MB bundles, native webview, one codebase for Linux/macOS/Windows |
| UI        | Svelte 5 + TypeScript   | No virtual DOM, tiny runtime, compiles away                 |
| Storage   | Markdown files          | Yours, greppable, agent-writable                            |

Dependencies are deliberately thin: the frontmatter parser, the icon set and
the date parser are all in-tree rather than pulled from a package, because each
is small, fixed in scope, and cheaper to own than to track.

## Building

### Linux (Ubuntu 24.04+)

```bash
sudo apt install -y build-essential pkg-config curl wget file libssl-dev \
  libxdo-dev libwebkit2gtk-4.1-dev libayatana-appindicator3-dev librsvg2-dev \
  cargo rustc npm

npm install
npm test             # parser unit tests
npm run app          # dev, with hot reload
npm run app:build    # .deb + AppImage into src-tauri/target/release/bundle/
```

### Portable build

`libayatana-appindicator3` is the only Linux-specific native dependency, and it
exists solely for the tray icon. Building without it drops the tray and the
global hotkey and needs nothing but webkit:

```bash
npm run app:build:portable    # tauri build --no-default-features
```

The settings panel hides the tray options automatically in that build.

### Snap

```bash
snapcraft pack
sudo snap install --dangerous ./yatta_0.1.0_amd64.snap
```

Strictly confined, core24, using the `gnome` extension. Only `git` and
`openssh-client` are staged — the GNOME platform snap already provides
WebKitGTK, GTK3, librsvg and libayatana-appindicator. Sync over an SSH remote
additionally needs `snap connect yatta:ssh-keys`. See `SNAP_PACKAGING.md` for
interface connections and troubleshooting.

### Windows

Download the `yatta_<version>_x64-setup.exe` installer from the
[latest release](https://github.com/carlosbravoa/yatta/releases/latest). The
installer is not code-signed, so SmartScreen will warn on first run: choose
*More info*, then *Run anyway*.

Releases are cut by pushing a version tag: bump the version in
`package.json`, `src-tauri/tauri.conf.json`, `src-tauri/Cargo.toml` and
`snap/snapcraft.yaml`, commit, then `git tag v<version> && git push --tags`.
The `Release` workflow builds the installer and publishes it.
The macOS disk image is added afterwards from a Mac with the signing
certificate: `tools/release-macos.sh` builds, signs and notarizes it, then prints
the upload command.

### macOS

Download `yatta_<version>_universal.dmg` from the
[latest release](https://github.com/carlosbravoa/yatta/releases/latest) and
drag yatta to Applications. It runs on Apple silicon and Intel, is signed and
notarized by Apple, and needs macOS 12 or later.

To build it yourself, with the Xcode command line tools and Homebrew:

```bash
brew install rust node
npm install
npm run app:build    # .app + .dmg into src-tauri/target/release/bundle/
```

What differs from the other platforms: closing the window leaves yatta in the
Dock by default (`Cmd` `Q` quits), the tray icon lives in the menu bar and opens
its menu on click, and *Start yatta when I log in* writes a LaunchAgent to
`~/Library/LaunchAgents/com.yatta.app.plist`. Git is Homebrew's if you have it,
otherwise the one from the command line tools. Bundle settings for macOS are in
`src-tauri/tauri.macos.conf.json`.

### Windows from source

Install Rust and Node, then `npm install && npm run tauri -- build --bundles
nsis`. The tray and hotkey need no extra dependency, and git auto-commit shells
out to whatever `git` is on `PATH`.

## Features

- **Quick add that parses what you type.** `Send the report tomorrow !high #work`
  becomes a task with a deadline, a priority and a tag. `@`-prefixed dates
  (`@friday`, `@15 sep`, `@2026-09-15`) work anywhere in the sentence; bare date
  words are only read at the end, so "Plan the friday standup" keeps its title.
- **New tasks announce themselves.** A task that has just arrived glows for a
  few seconds, and a message names it with a link straight into its details —
  quick add captures a title in a hurry, and that is the moment you still
  remember what else you meant to write down. Completing a task offers an undo.
  All of it works however the task got there: the quick-add box, the tray
  popup, the importer, or a file an agent wrote into the vault.
- **Right-click a task** for open, complete, archive, delete, and reaching the
  markdown file itself. Archiving and deleting are both undoable — deleting
  snapshots the task first, so undo puts the file back exactly where it was.
- **Live external-edit sync.** The vault is watched. Edit a file in vim or have
  an agent write one and the list updates as it lands.
- **Tags, grouping and smart views.** All tasks (the default), Today, Upcoming,
  No deadline, Done, Archive, plus a view per tag. Group by tag, priority or
  deadline. Tag colours are derived from the tag name, so they're stable
  everywhere without being stored.
- **List or kanban.** The same tasks, either as a list or as a To do / In
  progress / Done board. Drag a card between columns to change its status, or
  focus a card and use the left/right arrow keys. The board always shows a Done
  column regardless of the "show completed inline" setting.
- **Bulk import, one task per line.** Paste a list, a markdown checklist or a
  numbered agenda. Every line runs through the same parser as quick add, so
  `!high`, `#tag` and dates work per line. `- [x]` imports as already done,
  `# Headings` become tags, and indented lines attach as the description. A
  multi-line paste into the quick-add box opens the importer automatically.
- **Runs in the tray, and starts with your session.** Both optional. Closing the
  window can keep yatta running and reachable from the tray, and it can add
  itself to your login items — written to the right place whether it is a snap
  or not.
- **Quick-add popup.** The tray item and the global hotkey open a small
  always-on-top window: a title line that parses the same syntax as quick add,
  and an optional space for notes. Enter saves from the title, so the fast path
  is one line and a keystroke; Tab reaches the notes and Ctrl+Enter saves from
  there. It is a separate window rather than an attempt to raise the main one,
  which Wayland does not permit a client to do for itself — so capture works
  whether the app is minimised, on another workspace, or closed.
- **Calendar.** A month grid answering two questions: what is due on a day
  ahead, and — the one that is hard to answer anywhere else — what you actually
  finished on a day behind. Every task file already records `completed:`, so the
  history is real rather than reconstructed. Archived tasks still count, because
  archiving is only a file move and tidying up should not erase what you did.
- **Share this view.** One click copies the list you are looking at as markdown,
  in the same `@date !priority #tag` syntax quick add accepts — so the person
  you send it to can paste it straight into their importer and get the tasks,
  not just a picture of them.
- **Interactive checklists.** `- [ ] step one` in a description renders as a
  real checkbox you can tick. Ticking rewrites that line in the file, so the
  markdown stays the source of truth and an agent reading it sees what you see.
  Rows show progress as `2/5`.
- **Deadline reminders.** A desktop notification listing what is overdue or due
  today, once or twice a day at times you choose. Nothing is sent when nothing
  is due, and a reminder more than two hours stale is dropped rather than
  delivered late.
- **Optional git auto-commit.** Coalesced a few seconds after you stop typing,
  via the `git` binary. Off unless the vault is a repo and you enable it.
- **Optional git sync across devices.** If the vault repo has a remote, yatta
  commits, fetches, merges and pushes it: on the Sync button, on an interval
  you choose, shortly after your own edits settle, and once at startup. Two
  machines share one list without a server or an account. Conflicts are merged
  per task rather than per file — see [Syncing two devices](#syncing-two-devices).
- **Optional tray icon and global hotkey**, behind a compile-time feature.
- **Agent prompt.** The detail panel composes a ready-to-paste prompt containing
  the task, its metadata and its file path — the seam for the planned
  "hand this to an agent" action.
- **MCP server.** `yatta --mcp` serves the vault to any agent that speaks the
  Model Context Protocol, so it can list, add, update, complete and archive
  tasks with typed tools instead of guessing at the file format. See
  [Using yatta from an agent](#using-yatta-from-an-agent).

### Keyboard

| Key           | Action                          |
|---------------|---------------------------------|
| `N`           | New task                        |
| `/`           | Search                          |
| `J` / `K`     | Move between tasks (or `↑`/`↓`) |
| `X`           | Complete the selected task      |
| `E`           | Open the selected task          |
| `←` / `→`     | Move a card between columns (board) |
| `Esc`         | Close panel / clear search      |
| `Ctrl` `R`    | Reload from disk (`Cmd` `R` on macOS) |

## Using yatta from an agent

The vault is plain markdown, so an agent can always just write a file. For
agents that would rather have tools, the app itself is an
[MCP](https://modelcontextprotocol.io) server: run it with `--mcp` and it
serves the vault over stdio instead of opening a window. Nothing extra to
install, and the window does not have to be open.

```bash
yatta --mcp                    # or the AppImage, or /snap/bin/yatta
```

It finds the vault the same way the window does (the settings file), and takes
`--vault <dir>` or `YATTA_VAULT=<dir>` to point it elsewhere.

**Claude Code.** One command registers it for every project:

```bash
claude mcp add --scope user yatta -- yatta --mcp
```

Settings → *AI agents* shows this command with the real path of the executable
you are running, and a Copy button. For a source checkout, the repo carries a
`.mcp.json` that runs the debug build through `cargo run`, so a session opened
in this folder gets the server automatically.

**Claude Desktop, Cursor and others** take the same shape in their MCP config:

```json
{
  "mcpServers": {
    "yatta": {
      "command": "/path/to/yatta",
      "args": ["--mcp"]
    }
  }
}
```

| Tool            | What it does                                                        |
|-----------------|---------------------------------------------------------------------|
| `list_tasks`    | Filter by status, tag, deadline (`overdue`, `today`, `week`…), text |
| `get_task`      | One task in full, with its description and file path                |
| `add_task`      | Create a task: title, description, status, priority, due, tags      |
| `update_task`   | Change any field; `add_tags` / `remove_tags` adjust without replacing |
| `complete_task` | Mark done and stamp `completed:`                                    |
| `archive_task`  | Move the file into `archive/` (reversible with `restore_task`)      |
| `delete_task`   | Remove the file. Marked destructive; agents are told to prefer archiving |

Two resources, `yatta://vault` (path and counts) and `yatta://format` (the
file format), let an agent orient itself before touching anything. Tasks are
addressed by `id` or by vault-relative path, both of which every result
carries. The server is the same `task.rs` and `vault.rs` the window uses, so a
file written through it is exactly what the app would have written.

### As a Claude skill

If you'd rather not run a server, the repo also ships a `yatta`
[skill](https://docs.claude.com/en/docs/claude-code/skills). It covers the
same operations as the MCP tools: list, add, update, complete, archive and
restore. It works through a small standard-library Python script that follows
the app's rules for ids, filenames, frontmatter and atomic writes. It finds the
vault the same way `--mcp` does, and needs only `python3`, not the app.

**Claude Code.** The repo is a plugin marketplace:

```bash
/plugin install yatta --marketplace carlosbravoa/yatta
```

On older versions, run `/plugin marketplace add carlosbravoa/yatta` first and
then `/plugin install yatta@yatta`.

**Any other agent that reads skills.** Copy the folder
[`plugin/skills/yatta`](plugin/skills/yatta) into its skills directory, for
example `~/.claude/skills/yatta`.

The skill tells the agent to prefer the MCP tools when both are available, so
installing both does no harm.

## How archiving works

Archiving is a **file move**, never a delete. `Archive N completed` (in the
grouping menu) moves each completed task's `.md` file into an `archive/`
subfolder of your vault:

```
~/Documents/yatta/
├── ship-the-v1-beta.md          <- active
├── renew-the-passport.md        <- active
└── archive/
    ├── review-pr-482.md         <- archived, still a normal task file
    └── update-readme-badges.md
```

Nothing about the file's contents changes — a task is archived purely by virtue
of where it sits, so `archived` is derived from the path and never written into
the frontmatter. That keeps the property honest: move a file into `archive/` in
your file manager and it *is* archived; move it back out and it isn't.

Archived tasks are excluded from every view, tag count and search except the
Archive view, which appears in the sidebar once the folder is non-empty. Opening
one gives you a **Restore** button that moves the file back to the vault root.
Because it is only ever a move, `git log` shows an archive as a rename and
nothing is ever lost.

## Layout

```
src/                    Svelte frontend
  lib/quickadd.ts       natural-language parser
  lib/importer.ts       bulk "one task per line" parser
  lib/store.svelte.ts   app state (Svelte 5 runes)
  lib/components/       UI
src-tauri/src/
  task.rs               markdown <-> task, frontmatter parser
  vault.rs              scan, atomic save, archive
  watcher.rs            debounced filesystem watching
  git.rs                git plumbing: one timed, non-interactive call each
  sync.rs               when to commit, fetch, merge and push
  merge.rs              how two devices' versions of a task become one
  mcp.rs                `yatta --mcp`: the vault as an MCP server over stdio
  tray.rs               optional tray + hotkey (feature-gated)
  macos.rs              keyboard focus around the quick-add popup
plugin/skills/yatta/    the Claude skill; scripts/yatta.py ports task.rs + vault.rs
.claude-plugin/         marketplace manifest, so the repo installs as a plugin
```

## Where your tasks live

On first run yatta asks, and creates nothing until you have chosen. The
suggested default is `~/Documents/yatta`; the picker lets you put it anywhere.

- An **empty or new folder** is seeded with a README documenting the file format
  and a couple of example tasks.
- A folder that **already contains markdown** is adopted untouched — no README,
  no examples. Point it at an existing notes folder and it just reads them.
- Emptying the vault by hand does not resurrect the examples.

You can move the vault later in Settings. Moving it does not move your files;
it changes which folder the app reads.

## Syncing two devices

Two machines share one vault by sharing one branch. There is no server, no
account and no sync protocol of yatta's own: it is `git`, run for you.

Set the repository up yourself, once — yatta syncs a repository, it does not
create one:

```bash
# on the first machine, in your vault folder
git init && git add -A && git commit -m "my tasks"
git remote add origin git@example.com:me/tasks.git
git push -u origin HEAD

# on the second machine
git clone git@example.com:me/tasks.git ~/Documents/yatta
```

Then point yatta at the folder on both, and in Settings switch on *Commit
changes to git automatically* and *Keep this vault in step with its remote*.
Authentication is your own: yatta runs git with prompts disabled and uses
whatever SSH agent or credential helper you already have, so it never asks for
a password and never stores one.

**What a sync does.** Commit anything outstanding, fetch, merge what the other
device did, push. It runs when you press the button, on the interval you pick
(hourly by default, or never), about twenty seconds after your own edits
settle, and once at startup.

**What happens when both devices changed the same task.** One task is one
file, so a disagreement is never about the list — only about that task. Every
field is merged three ways, and a field only one device touched is simply
taken. When both changed the same field:

| field       | what wins                                                |
|-------------|----------------------------------------------------------|
| status      | the furthest along — done beats doing beats to-do        |
| priority    | the more urgent                                          |
| due         | the earlier date; a date beats no date                   |
| tags        | a set merge: an addition sticks, and so does a removal   |
| title       | this device's, and the sync says so; the other is in `git log` |
| notes       | a line-level merge — see below                           |

Each rule is chosen so the failure mode is visible work rather than silent
loss: unticking a task takes a second, whereas a dropped deadline is only
noticed once it has passed.

Notes are merged line by line, so two devices editing different paragraphs of
the same task merge silently. Only genuinely overlapping edits are left for
you, marked in the file the way git marks them:

```markdown
<<<<<<< laptop (this device)
Ask Ana to review the numbers first.
=======
Numbers confirmed by finance on Tuesday.
>>>>>>> origin/main (the other device)
```

Those tasks appear under **Conflicts** in the sidebar and carry a warning in
the list. Open one and the detail panel offers *Keep both*, *Keep this
device's* or *Keep the other's* — or edit the notes by hand, which is all the
buttons do. Nothing is ever discarded without being written down somewhere.

Two more cases worth knowing:

- **One device deleted a task the other was editing.** The edit wins and the
  task stays. Deleting it again takes one click; rewriting a note from memory
  does not.
- **Both devices invented the same filename for different tasks.** Both files
  survive; the second is saved alongside the first under a free name.

## Roadmap

Feature requests and known gaps live in [ROADMAP.md](ROADMAP.md).

## Known limitations

- **Global hotkeys need X11.** Under Wayland the compositor owns shortcuts;
  registration fails, the app logs it and carries on. Bind a shortcut to the
  `yatta` binary in your desktop's keyboard settings instead.
- **Saving a task rewrites its frontmatter.** Custom keys you added by hand are
  not preserved through an edit made in the UI.
- **Filenames are fixed at creation.** Retitling a task changes `title:`, not
  the filename, so paths that agents hold stay valid.
- **Sync needs a repository that already has a remote.** yatta will not run
  `git init`, add a remote or clone for you: setting up where your data lives
  is a decision, not a default.

## License

MIT — see [LICENSE](LICENSE).

Use it, change it, ship it commercially. The one condition is that the
copyright notice and permission notice travel with the code, so credit stays
attached to it.
