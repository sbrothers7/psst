# Commands

`*` marks a required parameter. Wherever a username goes, `name#tag` (e.g. `ana#0412`) picks one person when several share a name. Commands that list items open a menu when sent without arguments: ↑↓ to move, Enter to select, Esc to go back.

## General

| Command | Description |
|---|---|
| `/online [username]` | List online users, or check one |
| `/status [0\|1\|2]` | Set your status: 0 online, 1 do not disturb (no pings or mention sounds), 2 invisible (not in the online list) |
| `/ping [username]*` | Flash your name on someone's screen. In a DM, no name pings them. Once every 5 seconds |
| `/friend [list\|add\|remove\|rename]* [username] [nickname]` | Manage friends. `rename` sets a name only you see; no nickname clears it. `@nickname` mentions them |
| `/block [username]` | Block or unblock a user. No argument lists blocked users |
| `/nick [nickname]` | Set your nickname in the current room. No argument clears it |
| `/dm [username]* [message]` | Talk to one person, privately. Just a name switches to them until `/leave`; with a message, sends only that |
| `/timer [1h\|1d\|1w\|4w\|never]` | In a DM: when messages disappear, for both of you |
| `/reply [message]*` | Reply to the last message. Right-click a message, Reply, to answer an earlier one |
| `/react [emoji]` | React to the last message (👍 if blank). The same emoji again takes it back |
| `/undo` | Unsend your last message, within 30 seconds |
| `/poll [name] [duration] ["question"] [options]` | Ask a question with 2 to 9 options, open for `30s`, `10m`, `2h` (5 minutes if left out); quote anything with spaces. `/poll [name]` shows it again; `/poll [name] close` ends yours early |
| `/roll [sides]` | Roll a die, 6 sides by default (up to 1000) |
| `/flip` | Flip a coin |
| `/clear` | Clear this room from your screen. Others still see it. Not in DMs |
| `/messages [on\|off]` | Stop receiving messages while staying online, or resume. `1` and `0` work too. No argument toggles |
| `/key [username]` | Show a code to check someone's identity. No argument shows yours |
| `/trust [username]*` | Accept a user's new key |
| `/help [command]` | Open the help page, at a command if given |
| `/settings` | Open settings |
| `/uptime` | How long the chat has been up |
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
- `@username` mentions someone; Tab completes the name. Typing a friend's nickname suggests their username. They hear a sound, unless it is off in Settings or they are in do not disturb.
- Markdown: `**bold**`, `*italic*`, `` `code` ``, `~~strike~~`. Markers close automatically.
- Room descriptions are quoted automatically.
