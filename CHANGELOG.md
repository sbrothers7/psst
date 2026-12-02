# Changelog

Each release's section is shown in Psst's update window. `./release.sh` needs one for the version it publishes.

## 1.3.0

- Polls get their own window with bar graphs and a time limit. Results stay hidden until you vote. `/poll lunch` shows a poll again, and its creator can end it early with `/poll lunch close`.
- `/dm ana` talks to ana alone until `/leave`; `/dm ana hi` sends one message only ana can read. DMs stay on both Macs, encrypted, until the DM's timer runs out: 1 week unless either of you changes it with `/timer`.
- Right-click a message to reply, react, or undo your own within 30 seconds.
- New commands: `/roll`, `/flip`, `/uptime` and `/version`.
- Press ↑ with nothing typed to edit your last message. After `/`, ↑ and ↓ go through the commands you used.
- Friends get a quiet note when they come online. Messages in rooms you're not looking at add up beside the menu bar icon and in `/join`.
- Messages fade while the chat bar is closed. Open it to see them all again and scroll back.
- Settings can hide the menu bar icon, and can show your own name and picture on your messages.
- Psst now checks who the host is. If it's a Mac you haven't met, you get a warning, and `/uptime` shows its key to compare.
- This window: see what's new before installing, or skip a version.
- When someone you know changes their username, your friend list, blocks and nicknames follow them.
- The command guide scrolls instead of splitting into pages, and its menus close once you pick something.
- Settings > Chat > Size changes things as you drag, takes any size from 70 to 160%, and resizes messages already on screen.
- `/ping` works once every 5 seconds. `/me` is gone.
- Fixed: dragging the chat bar now moves messages along with it smoothly.
- Fixed: recording a new chat shortcut in Settings.
- When the host runs an older Psst, features it can't pass on say so instead of showing stray text.
