# Changelog

Each release's section is shown in Psst's update window. `./release.sh` needs one for the version it publishes.

## 1.3.1

- DMs get reactions and the typing indicator. Both need the other Mac on 1.3.1; on 1.3.0 they're quietly skipped.
- Inside a DM, the chat bar shows whether they're online, in do not disturb, or offline, instead of a count.
- Unread DMs show as a count in a red dot beside the menu bar icon, and on the chat bar's ≡.
- Pick any name color with Settings > Profile > Name color > Custom…. It shows in DMs too, and in rooms once the host is on 1.3.1.
- DMs and the ≡ panel show each person's name color. DMs from Psst 1.3.0, and ones from before, use the color they last picked in a room.
- DMs show a small ✓ beside your latest message the other person has seen with the chat bar open.
- `/roll`, `/flip`, `/undo`, `/poll`, `/ping` and ↑ to edit work in DMs.
- Click ≡ in the chat bar for your DMs and rooms, in a panel over the chat with a toggle between them. Each shows its latest message and who sent it, a count of new ones (red for DMs), and DMs show pictures. ↑ ↓ and Enter pick one, Tab switches lists, Esc closes. Dragging ≡ still moves the overlay.
- Emoji in messages, reactions and polls show their real colors, instead of washed out (and blue on your own messages).
- Closing the chat bar no longer makes the messages column taller while they fade.
- Pressing the chat shortcut quickly, over and over, no longer builds up a delay before the chat bar opens.
- Messages slide in one after another, newest first, when the chat bar opens, and new ones slide in as they arrive, each from its own side. Settings > Appearance > Animation picks Slide, Fade or None, and how long it takes; a length of 0 turns animation off.
- The messages' scrollbar shows only once you scroll up, not each time the chat bar opens.
- A new Appearance tab in Settings holds how messages look, plus new options: blur and dim the chat, or the whole screen, behind it while the chat bar is open, with sliders for how much; solid bubbles.
- The chat bar stays open while you change settings, so you see changes as you make them.
- Each room and DM shows only its own messages while the chat bar is open; switching brings that one's in.
- Messages from before you reopened Psst wait for the chat bar instead of popping up.
- `/clear` clears the room you're in, on your screen only (not DMs).
- Settings > Appearance > Theme: Dark, Light, or Match macOS.
- ⌘W closes Settings, Help and the update window; ⌘Q, copy and paste work there too.
- Behind the chat is Chat only by default, with a light blur and no dim (Dim adds it). There the blur and dim fade out around the chat instead of stopping at an edge, over Gradient size, and they fade in and out with the chat.
- Type @ and a friend's nickname to mention them: Tab puts in their username.
- Hover over a message for buttons beside it to edit yours, reply, react, show its poll, or undo yours, instead of right-clicking it. Hold Shift for copy and delete (from this Mac only). Bubbles wrap a little narrower to make room. Right-click still locks or resets the overlay's position.
- Messages someone sends within a few minutes of each other share one name and picture above them, and sit closer together.
- Shorter wording for commands, help and settings.
- A DM to someone offline waits on your Mac, marked as waiting, and sends when they're next online, instead of saying their key isn't trusted.
- DMs show their newest 50 messages; scroll to the top for the 50 before.
- Notes from Psst stay in the room or DM they came up in, instead of showing in every one.
- The chat bar no longer opens on another desktop (Space) now and then, taking your typing where you can't see it.
- Scrolling and new messages no longer stutter in a long chat, and someone typing no longer redraws the whole chat.
- Switching from a message to a command no longer leaves "typing…" up for others. Needs the host on 1.3.1.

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
