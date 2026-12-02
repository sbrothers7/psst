# Commands

`*` marks a required parameter. Wherever a username goes, `name#tag` (e.g. `ana#0412`) picks one person when several share a name. Commands that list items open a menu when sent without arguments: ↑↓ to move, Enter to select, Esc to go back.

## General

| Command | Description |
|---|---|
| `/online [username]` | List online users, or check one |
| `/status [0\|1\|2]` | Set your status: 0 online, 1 do not disturb (no pings or mention sounds), 2 invisible (not in the online list) |
| `/ping [username]*` | Flash "[you] has pinged you [in #room]" on a user's screen. Once every 5 seconds |
| `/friend [list\|add\|remove\|rename]* [username] [nickname]` | Manage friends. `rename` sets a name only you see; no nickname clears it |
| `/block [username]` | Block or unblock a user. No argument lists blocked users |
| `/nick [nickname]` | Set your nickname in the current room. No argument clears it |
| `/dm [username]* [message]` | Talk to one person, end-to-end encrypted. Just a name switches the chat bar to them until `/leave`; with a message, sends only that. DMs are kept on both Macs until the DM's timer runs out (see `/timer`) |
| `/timer [1h\|1d\|1w\|4w\|never]` | In a DM: when its messages disappear from both Macs. One timer per DM, shared; the last change wins. New DMs start at Settings > Privacy (1 week) |
| `/reply [message]*` | Answer the last message in this room, quoting it. Right-click a message, Reply, to answer an earlier one |
| `/react [emoji]` | React to the last message in this room (👍 if blank). Again with the same emoji takes it back |
| `/undo` | Take back your last message in this room, within 30 seconds |
| `/poll [name] [duration] ["question"] [options]` | Ask the room with 2 to 9 options, open for `30s`, `10m`, `2h` (5 minutes if left out); quote anything with spaces. Everyone gets a window to click. `/poll [name]` shows it again; `/poll [name] close` ends it early (its creator only) |
| `/roll [sides]` | Roll a die, 6 sides by default (up to 1000). The host rolls it |
| `/flip` | Flip a coin. The host flips it |
| `/messages [on\|off]` | Stop receiving messages while staying online, or resume. `1` and `0` work too. No argument toggles |
| `/key [username]` | Show a key code for verification. No argument shows yours |
| `/trust [username]*` | Accept a user's new key |
| `/help [command]` | Open the help page, at a command if given |
| `/settings` | Open settings |
| `/uptime` | How long the host has been up, and whether it's verified |
| `/version` | Your version, and whether an update is waiting |
| `/quit` | Quit Psst |

## Rooms

| Command | Description |
|---|---|
| `/room` | Room menu |
| `/room create [room name]* [type] [desc]` | Create a room. Type defaults to 0 |
| `/room [room name] set name [new]*` | Rename a room |
| `/room [room name] set desc [new]*` | Set the description |
| `/room [room name] set password [new]*` | Set the password |
| `/room [room name] set type [0–3]*` | Set the access type |
| `/room member list` | List members |
| `/room member kick [username]*` | Remove a member (creator only) |
| `/room member ban [username]*` | Remove a member and block rejoining. Repeat to unban (creator only) |
| `/browse [room name]` | List rooms on the network |
| `/join [room name] [password]` | Switch to or join a room. No argument returns to public |
| `/request [room name]*` | Request to join a room (once per minute) |
| `/accept [username\|all]` | Accept join requests. No argument accepts the latest |
| `/invite [username]*` | Invite a user to the current room |
| `/leave [silent]` | Leave the current room. `silent` leaves without notifying the room. A room closes when its creator leaves. In a DM, goes back to the room you were in |

In `set` commands, `[room name]` defaults to the current room; `current` also refers to it. Reserved names: `public`, `current`, `create`, `set`, `member`, `c`.

### Room types

| Type | Access |
|---|---|
| 0 | Invite only (default) |
| 1 | Password only |
| 2 | Invite or password |
| 3 | Open |

Creating a type 1 or 2 room prompts for a password. Setting a password on a type 0 or 3 room prompts to switch to type 1 or 2.

### Shortcuts

| Short | Long |
|---|---|
| `/r` | `/room` |
| `/r c` | `/room create` |
| `/i` | `/invite` |
| `/a` | `/accept` |
| `/j` | `/join` |
| `/rq` | `/request` |
| `/m` | `/messages` |

Shortcuts expand as you type.

## Input

- `#[room name] message` sends to that room.
- `:name` inserts an emoji.
- `@username` mentions someone; Tab completes the name. They hear a sound, unless it is off in Settings or they are in do not disturb.
- Markdown: `**bold**`, `*italic*`, `` `code` ``, `~~strike~~`. Markers close automatically.
- Room descriptions are quoted automatically.
