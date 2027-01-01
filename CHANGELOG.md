# Changelog

This file lists the changes in each version of Rafu that a user can see.
The format follows Keep a Changelog. Older versions are on the GitHub Releases page.

## [Unreleased]

## [0.1.42-beta] - 2027-01-01

### Added

- Ensemble Chat now plays a sound or a video that an agent shares. A sound gets a small player in the reply, with its waveform; several sounds make a numbered list, and the keys 1 to 9 let you compare them. The button "Answer with number 3", or the key A, puts the number in your message. A video shows a still picture and plays beside the chat. Nothing starts before you press Play, only one sound plays at a time, and no sound plays while Rafu Voice is on or a meeting records. Rafu plays only files on this Mac, with the same rules for folders as for pictures.
- Select text in a reply of Ensemble Chat, also over paragraphs, lists and code, and use the three buttons at the selection: Add to Chat, Comment, or Ask About This. Each puts a `[Quote 1]` in your message and marks the place in the reply. A comment has a small card under the text, and several comments go in one message. Nothing goes to the agent before you send it. With the keyboard: Control-Command-E, or the Edit menu. A long quote goes as a private file. A native view (a test result, steps, facts, changed files, a comparison, a timeline, and more) has its own quote icon beside its source and copy icons, for the whole view; a view with rows also has a small quote icon on each row, under the pointer or the keyboard focus, that does not take the place of a row's own click to open a file. A quoted view or row shows its number, which opens the comment again; a click on its row above the message field scrolls to it and flashes it.
- When an agent writes a view that Rafu cannot draw, Rafu now tells the agent at the end of its turn which line is wrong and why. The agent writes that view again, and Ensemble Chat shows it in the same place, with no extra message. Rafu asks one time for each reply. If the second view is wrong too, the chat shows the reason and the button "Ask to fix". It works with Claude Code, Codex and Grok Build in an Ensemble, with activity tracking on; for Antigravity, use the button. Settings ▸ Ensemble ▸ Views in replies turns it off.
- Settings ▸ Voice ▸ "Voice engine": a second engine for the Rafu Voice, "Speech on this Mac". Rafu hears you with the speech recognition of macOS and speaks with a voice of your Mac. No sound leaves the Mac: only the words of each request, and the board facts for the answer, go to OpenAI as text. It answers after a short pause, knows only English, and needs macOS 26, the internet and an OpenAI key. You pay only for the text, and the monthly limit counts both engines together. You select a voice of your Mac and hear it first, and "Stop when I speak" is there to try (off at first). When the speech files of macOS are missing, a button downloads them. GPT-Live stays the standard, and Rafu never changes the engine by itself.
- Settings ▸ Voice ▸ "Natural voice", for the engine "Speech on this Mac": ten voices that sound more like a person, for example Mira, Zoe and Leo. They are made on your Mac. Rafu shows the licence and the size (172 MB) first and downloads the files only when you agree. You can hear each voice before you use it, and remove the files again. While the voice loads, or if it fails, Rafu speaks with the voice of macOS. A natural voice can also laugh, sigh or breathe at a fitting moment, at most one time in an answer; "Sound effects" turns it off.
- Settings ▸ Voice ▸ "Recognition", for the engine "Speech on this Mac": select who hears you, Automatic, Nemotron English or Apple. Automatic uses Nemotron English when it is installed, and Apple speech until then. Nemotron English hears you on your Mac and uses the same files as Meetings (626 MB), so you download them one time. While it loads, if it stops, or when it finds no word, Apple speech hears that sentence, so no word is lost.
- A click on a file in Ensemble Chat opens it beside the chat, in its own format: a Markdown file as a page, source code with colours and line numbers at the line of the link, a CSV or TSV file as a table, a PDF, or a picture. A web page shows as its text, and a button opens it in your browser. The preview follows the file while the agent changes it, and Back shows the last file. Icons open the file in the editor, show it in Finder, copy its path and ask the agent about it. It works for links in a reply, files in a view and the tab "Shared Files". For a file outside your project, Rafu asks first or shows only its name.
- Voice engine "Speech on this Mac", with a natural voice: when an answer takes more than 1.5 seconds, Rafu can make a short sound, for example a breath or "hmm", and "let me check" when it starts to do something. A session never starts with such a sound. The sound ends at once when the answer is ready or when you talk. Settings ▸ Voice ▸ "Sound effects" turns these sounds off together with the laugh and the sigh.
- The yarn of the mascot can have a gradient. Settings ▸ Notch & Island ▸ "Yarn of the mascot" has Dip-dyed, Space-dyed and Three yarns. Each gradient begins with the accent of your theme and goes on to two more of its colours, also in a theme that you made. You see it in the notch, in Up next and on the terminals of an Ensemble. The Live Activity keeps its own colours.

### Changed

- The Dynamic Island / Live Activity feature needs macOS 27.3 or later.
- Agents now show pictures, sounds, videos and results in their reply without being asked. Update the Rafu skills in Settings ▸ Agents, and start a new agent, to get this.
- Ensemble Chat now draws a view also when the agent wrote it with a small fault: several steps in work at the same time, the counts of a test result in the title, an absolute path in a link, a bar at the end of a row, an empty line, another sign for a mark, or a chart with two units, which shows as a list. Rafu never makes up a number, and the source button shows what the agent wrote. When the meaning is not clear, and for a choice, the block stays text.
- The rafu-view skill has shorter rules for views in a reply, the common mistakes, and a list to check before an answer. The rafu-view and rafu-ensemble skills now tell agents to write the absolute path when they work in a Git worktree. Update the skills in Settings ▸ Agents.
- A chat message that is not in the terminal yet now says why, and no longer only "Held": for example "Starting Claude Code…", with the seconds after 8 seconds, or "Claude Code asks something in its terminal." with a button that opens the terminal. After Rafu types it, it says "Sent to the terminal". A message between agents that waits says for whom.

### Fixed

- Antigravity: when an agent asks "Run this command?", the card in Ensemble Chat and the row in Up next now have Allow and Deny. Before, they showed only "Open terminal" with Antigravity 1.6.7. Turn on Settings ▸ Agents ▸ Antigravity ▸ "Answers from Up next"; the answer hook is no longer necessary. For a long command the card shows the text from the terminal and says so. Every other kind of question stays in the terminal.
- Voice engine "Speech on this Mac": a TV or people in the room could keep your request open, change it, or stop the answer of Rafu. Rafu now knows after your first words how loud you are: a much quieter voice does not start a request, and it does not delay or stop an answer. A "Stop" that is much softer than your normal voice may not stop Rafu; the key and a click always do. When Rafu hears another voice several times, it tells you one time to hold the key. Settings ▸ Voice now shows the microphone mode of macOS, and "Change…" opens it: Voice Isolation removes other voices.
- Voice engine "Speech on this Mac", with stop by voice on: when you talked over Rafu, it became quieter for a moment and then went on with its old answer. Rafu is now silent at once and decides in about one second. It goes on only when it is sure that nobody spoke, for example after a click. With an unclear sound, such as a long cough, it stops; say "go on" to hear the rest.
- Voice engine "Speech on this Mac", with Nemotron English: a short phrase such as "Send it" could lose a word. Apple speech now hears each short phrase too. When the two do not agree, Rafu asks you before it does something. A spoken "yes" on a Confirm card needs both.
- Voice engine "Speech on this Mac", with stop by voice on: Rafu could take your words for its own voice when its answer had the same words, for example "can you stop". It now compares the order of the words with what it really said, and a short "stop", "wait", "no" or "cancel" is always you.
- Voice engine "Speech on this Mac": when you stop Rafu in an answer, the text model now knows what you heard and what was not said. Your next question gets an answer of its own, and "go on" works.
- The terminal shortcut (Control and the key `) opened a running terminal of an Ensemble in a tab. It now opens a new terminal, or the terminal that you hid with the same shortcut. The terminals of an Ensemble stay on their board.
- Closing one pane of a split terminal from an Ensemble showed "TerminalGroupSnapshotError error 1", and the pane stayed open. The pane now closes.
- While Rafu checked Grok Build, Antigravity or Gemini, it could use a processor core without a need for a moment. A setting that Rafu saves in the background no longer waits for the window.
- A Codex agent in an Ensemble no longer stops at the question "Update available" when it starts or resumes. It reached no prompt there, so each message for it stayed at "Held". Rafu turns the question off only for the Codex agents that it starts and does not change your Codex settings. To update Codex, use your usual way, for example Homebrew.
- A click on a relative path in Ensemble Chat did not find the file when the agent worked in a Git worktree. Rafu now looks in the folder where the agent worked, in the project and then in the other worktrees of the repository, and the panel names the worktree.
- A click on a link in a message of yours or of another agent, or in the side panel of Ensemble Chat, could do nothing at all. It now opens the file, or a notice says why not.
- After an update or a restart, Rafu could not start an agent, and the chat showed "Rafu could not resume the last conversation". A program from a terminal of the closed Rafu still held Rafu's connection point. Rafu now replaces it, and new terminals do not get it any more.
- A click on a link to a file in Ensemble Chat, or in a reply on the board, showed "The application can't be opened. -50". The file now opens: beside the chat, or in the editor from the board, at its line when the link has one. A link to a folder shows it in Finder. A link on the board to a file outside your project does so too. Command-click always shows the file in Finder.
- Ensemble Chat showed some charts and choices of an agent as text, with "Not a view". A chart now takes a word as its unit, for example "81 worktrees", and an answer can have a word as its id, for example "remove".
- A linked Codex showed "Needs approval" with only "Open terminal" while Codex's own reviewer checked a command and nobody had to answer. Rafu now shows it only when Codex asks you, and a message to that agent does not wait for a question that is not there. A question from a subagent of Codex now has its choices too, in the chat, in Up next and at the notch, with the name of the subagent when Rafu knows it.
- Codex showed "Done" while it worked, after one of its subagents had started. Rafu took the turn of the subagent for the turn of Codex and then did not see the next steps.
- A chat message to a Claude Code that you started a moment ago could wait up to a minute. It now goes about 2 seconds after Claude Code shows its input box, also when you answered the question about development channels yourself, and on an Ensemble with Agent control Ask or Off.
- A chat message no longer goes into a question that Claude Code asks at its start, for example "Resume from summary". It waits until Claude Code shows its input box.
- Rafu now answers the question about development channels also in a tall terminal, where the question is far above the bottom.
- When Claude Code ends hard and you start it again in the same terminal, Rafu links the new one at once. Before, it could take up to 15 seconds, and Rafu did not answer the question about development channels.

## [0.1.41-beta] - 2026-12-30

### Added

- Zoom for diagrams and frames in the side panel of Ensemble Chat: pinch, Command-scroll, the − and + buttons, or Command-+ and Command-−. Drag or scroll to move a diagram, and use Command-0 or the zoom level to see everything. The text stays sharp when you zoom in.
- Ensemble Chat shows what an agent runs now directly above the message field: a row for each subagent, background command and monitor, with its last step or its command, and its time. A press shows it in the conversation. A finished one leaves after 3 seconds, and a failed one stays until you look at it. Settings ▸ Appearance ▸ More ▸ "Running work in a chat" changes the rows to one thin line, or turns them off.
- In Ensemble Chat, a command that Claude Code or Antigravity runs in the background has a row of its own: working, ended with its exit code, failed or stopped. Open the row to see the command and the last lines of its output. Rafu reads the output only while the row is open, and keeps it in memory only. A monitor of Claude Code has a row with its last events.
- Ensemble Chat shows the title of the conversation as the name of an agent, and not only "Claude Code" or "Codex": in the header, in the tooltips of the agents, in the "To" line and in the list for `@`. The replies on the board and a zoomed-out card show it too. A card that you or an agent renamed keeps its name, and the title is then on the second line.
- Agents can answer with a view in Ensemble Chat: charts, tables, tiles, tabs, steps, a test result, a comparison, a timeline, a form or a choice. It works with Claude Code, Codex, Antigravity and Grok Build. An answer that you give in a view goes in the message field, and only you send it. Settings ▸ Appearance ▸ Views in replies sets the look or turns views off. If Settings ▸ Agents shows "Needs update" for the Rafu skills, update them, so that your agents know how to make a view.
- Settings ▸ Ensemble ▸ Saved views shows and deletes the private copies of these views. Rafu keeps them on this Mac only, for at most 90 days after the last change.
- Settings ▸ Voice ▸ "Live model" selects the GPT-Live model for the next voice session: GPT-Live 1.2, 1.1 or 1. Rafu gets the list from OpenAI at most once a day when a voice session starts, or when you press the refresh button, so a new model can show without an update of Rafu. The request sends only your key. Rafu never changes the model by itself, and it tells you when OpenAI refuses your model or no longer lists it.
- Hear a voice before you use it: select a voice in Settings ▸ Voice ▸ "Voice" and it speaks one sentence. The speaker button beside the menu plays it again. The recordings are AI-generated and are part of Rafu, so they need no key, no network and cost nothing. With VoiceOver on, only the button plays.
- Ten more voices for the Rafu Voice: Tanyang, Bailin, Senda, Lino, Yaz, Orkun, Sandeul, Aabha, Yomna and Nader.
- Pictures in Ensemble Chat: when Claude Code, Codex, Antigravity or Grok Build puts a picture from your Mac in its reply, the chat shows the picture there. When Claude Code shares pictures or other files with its own tool, the chat shows them too. Several pictures come in rows that keep their shape, and a very wide picture has the full width. A click opens the picture beside the chat, with zoom, the next and the previous file, "Ask the open agent about this picture", Show in Finder and Copy Picture. Two pictures of the same size also have a slider to compare them. A click on a link to a picture on your Mac opens it there too. If Settings ▸ Agents shows "Needs update" for the Rafu skills, update them, so that your agents know how to show several pictures or a pair.
- Chat shows a picture from your project, from a temporary folder, or from the folder that Antigravity keeps for the conversation at once. For another folder it asks you on the picture: "Show Picture", or "Always Show from" the folder. Settings ▸ Ensemble ▸ Pictures in Chat shows these folders and removes them. An agent cannot add one.

### Changed

- The Dynamic Island / Live Activity feature needs macOS 27.3 or later.
- An agent whose turn is over while a subagent, a background command or a monitor still works now says "In background" with the number, and not "Done". The chat, the card on the board, the notch, the Live Activity and the status bar show it.
- A link in an agent's reply has a colour and an underline. A click opens a web address in Rafu: in the side panel of Ensemble Chat, or as a card on the board. Command-click or Shift-click opens it in your browser.
- A file or picture that you add to a chat message is a tag in your text, such as `[Image 1]`, with a small numbered picture below. You can name it in your sentence, and the agent gets the same number. A removed number is not used again in that message.
- The Rafu Voice works in the message field. Click the microphone, or hold Control-Option-Space, and say what an agent must do: Rafu writes the message and it waits. Say "send it" to send it; you have 1.5 seconds to stop it with Escape. Rafu does not send by voice a message that you changed, or an answer that you chose. While a window shows a message field, the voice orb is in the field.
- GPT-Live 1.2 is now the live model of the Rafu Voice when you did not select one. A model that you selected stays.
- A spoken send or "yes" counts only after you speak again. An update that Rafu speaks does not count.
- Rafu does not load a picture from the web that is in a chat reply or in Agent History. You see where the picture is, and a click opens it. Before, the picture loaded by itself, and its address could carry text to a server.

### Fixed

- The Rafu Voice now asks aloud "Shall I keep listening?" and says when an agent finishes or needs you. Before, OpenAI refused these messages, and Rafu said nothing.
- Ensemble Chat shows the subagents of Codex also when Codex 0.180.0 records them in its second form: with their name, their task, their steps and their result.
- In Ensemble Chat, the button that puts a message back in the message field now also removes that message from the conversation.
- Resume on a Claude Code card no longer opens an empty chat. When you only used a session to open another conversation with `/resume`, Resume opens that conversation. A session with no message is never remembered.
- When you type `/resume` in Claude Code in an Ensemble terminal and pick a conversation that runs in the background, that conversation gets the Ensemble link at once. Its Rafu tools work again, also after a restart or an update of Rafu, and Rafu asks no question. When you leave the conversation, the link goes back.
- When Claude Code shows a conversation that you opened with `/resume` and that runs in the background, its questions now have Allow and Deny in Ensemble Chat, in Up next and in the notch. Before, the chat only said "Rafu does not have the question".
- When Rafu cannot link a Claude Code conversation, its tools now say why and what to do.
- A Codex agent keeps its Ensemble link when it starts subagents. Before, some subagents took the link down for the rest of the turn.
- An agent can send a message to another agent of the same Ensemble with no link: Rafu makes the message link, sets it live and sends the message. Agent control decides: Off refuses, Ask asks you one time, Allow runs at once. A link that you paused stays paused, and a link that you removed does not come back until you say so.
- The chat no longer flickers while an agent works. Grok Build writes its whole conversation file again for each step, and Rafu emptied the chat each time.
- The page of an agent in Ensemble Chat no longer goes empty at the end of a long answer. Before, its messages came back only when you went to another agent. A long chat now opens with its newest messages, and earlier ones come in when you scroll up.
- A message to Antigravity goes out as soon as Antigravity shows its prompt. Before, Rafu could hold it for up to one minute after a start.

## [0.1.40-beta] - 2026-12-29

### Changed

- The Dynamic Island / Live Activity feature needs macOS 27.3 or later.

### Fixed

- When you type `/resume` in Claude Code and pick a conversation that already runs in the background, Ensemble Chat shows that conversation. The state on the card, the replies on the board, the notch and Up next follow it too, and Resume opens it after a restart of Rafu.
- A very long conversation opens faster in Ensemble Chat. The chat shows the newest part of it.
- Rafu no longer types a chat message while it types another line in the same terminal, for example a change of the model. The message waits and goes after that line.
- When an idle Claude Code agent does not record your message, Ensemble Chat says so after 30 seconds and not after 90. A message that is not confirmed now has a button that puts it back in the message field. Rafu never sends it again by itself.

## [0.1.39-beta] - 2026-12-29

### Added

- Settings has a new window: a sidebar with 11 pages, a search for each setting, and pictures that show what a choice does before you select it. Marks show what leaves this Mac, what costs money and what gives an agent more access.
- Agent replies show on the Ensemble board as small glass slips, and a click opens the text without a move to another view. Messages between agents show too. Settings ▸ Appearance has Flow, Slips and Off.
- What's New: after an update, Rafu opens a short tour of the new features one time, with pictures and a button to try each one. Help ▸ What's New in Rafu opens it at any time.
- Settings ▸ Appearance is a new page for the look of Rafu. It has three looks to start from (Quiet, Rafu and Playful) and a live preview that shows each choice at once. Undo and Reset take a choice back.
- Settings ▸ Appearance ▸ Interface text and Density set the size of the text in all windows (Standard, Large or Larger) and the spacing of the rows (Compact or Comfortable). Code, terminal, chat and note sizes stay their own options.
- The sidebar has new styles (Float, Grow and Top, beside Dock), and a terminal card has new looks, with two glass looks (Bent screen and Real frost) for a card that does not have the keyboard focus.
- An agent's effort has its own controls (Slider, Rail or Ladder), and Fun mode gives the playful forms of them (Gear lever, Dial or Stitches). Fun mode is off, and it is on in the Playful look.
- A note on the Ensemble board takes a cover, an icon and pictures, and it has a slash menu for its blocks. Live Markdown, which hides the Markdown signs away from the caret, is a new option that is off by default.
- The icon of a note comes from the large icon picker, with a search, recent icons, emoji and symbols. The cover comes from a gallery with 12 drawn covers, or it is a picture of yours. Type `/icon` or `/cover` in the note, or use Format ▸ Choose Icon… and Choose Cover…. Command-V also puts a picture in a note that you only read. A link to an agent or a card shows as its name in Edit mode too, and Command-click goes to it.
- An Ensemble board has a floating message field (Control-Command-K) and a mascot beside it.
- Ensemble Chat shows the subagents of a run, takes images and files that you paste or drop, has a model picker, and an explicit Start takes up the last conversation again.
- A web card can show any website that you type, in an address bar on the card. There is no limit of two pages, and a page that you do not use goes to sleep.
- Three new themes: Moss, Slate and Chalk.
- Ensemble Chat has frames in its side panel. You can draw in a frame, or ask an agent to fill it with a diagram.
- After a restart of Rafu, tell any agent on the board "resume all your links". It starts the stopped agents again with their last conversations and sets its message links live. With Agent control on Ask, Rafu asks you one time for all of them.
- Resume All Agents, in the Ensemble menu and in the bar of the board, starts all stopped agents one after the other. A Codex conversation with Full access stays stopped until you select Resume on its card.
- Tell an agent on the board to stop other agents ("stop Codex", "stop all agents"). Their cards and conversations stay, so a later resume continues them.
- Tell an agent to pause all links, to remove more than one card with one question, to tidy up or rename the Ensemble, or to take back its own last change. It never undoes a change of yours.
- Tell an agent "show me Codex" or "open this beside the chat". Rafu changes the view, and your keyboard, your tab and the app in front stay as they are.
- An agent can give a note a cover and an icon, sees which cards you selected, and finds a card by its text.
- An agent can read the last reply of another agent on the same Ensemble.
- An agent can add a web page from the internet to the board. Rafu shows you the full address and asks each time, also with Agent control on Allow, and the page stays on that site.
- An agent can change the model, the effort or the speed of an agent that you started. Rafu asks you each time.
- Control-Command-1 to 6 add a note, file, image, web page, frame or diagram, also when the side panel of Ensemble Chat is closed. Control-Command-N opens the Add list, which shows these keys.
- In Ensemble Chat, a click on a mention in a note opens the chat of that agent, or that card in the side panel.
- When a second Claude Code session in a terminal asks for the Ensemble link, for example after you move your session to the background, Rafu asks you which one has it: Use New Session or Keep. Waiting messages go to the session that you choose. Only you can answer.
- The Dynamic Island / Live Activity feature needs macOS 27.3 or later.

### Changed

- Rafu asks before it removes a provider, an API key or a custom language server, and before it uninstalls a language server.
- At a medium zoom, each card on an Ensemble board has its state colour, a state label and one useful line. A stopped agent shows when it was last active, and a large card has its Resume button.
- Moving and zooming an Ensemble board does less work for each step: a card draws again only when it changes, and a long pan makes only a few saves.
- Rafu is now an optimized (Release) build, so the download is smaller. Before, the download held a Debug build.
- When nothing waits for you, Up next shows Rafu as a 3D ball of yarn. It walks from side to side while agents work. At other times it jumps, rolls over, ducks and shakes a tangle out one time, and then it sleeps until you point at it. It follows your theme colour, and it stays still with Reduce Motion or with the Calm and Off motion options.
- The mascot on an Ensemble board, on a stopped card, in an empty Ensemble, in the notch, in the Dynamic Island and in the Live Activity is now the ball of yarn too. In the notch it is still when nothing happens. With Increase Contrast you see the earlier drawing, and the Live Activity keeps the Indigo colors in every theme.
- When Ensemble messages wait for a Grok Build or Antigravity agent, the notch card has a Deliver button too. After a Deliver that typed nothing, the button stays, and the card, Up next and Ensemble Chat show the reason beside it.
- When Grok Build updates to a version that Rafu did not check for direct delivery, the waiting-message row says so and gives the version. Rafu then types its note at the empty prompt.
- A web page that an agent adds from the internet loads as soon as you approve its address. Before, it also needed a click on Load. A page on this Mac still waits for that click.

### Fixed

- A tab in the side panel of Ensemble Chat has a close button. The card stays on the board, and the menu of the tabs opens a closed tab again.
- macOS no longer asks again and again if Rafu may read "Claude Code-credentials". Rafu now reads the sign-in with the same macOS program as Claude Code, and only after you connect Claude in Settings ▸ Usage.
- The icon of Gemini CLI shows again.
- Shift-Command-Z redoes a change on an Ensemble board.
- A question from a Grok Build agent on the board says Grok Build, not Claude.
- A stopped agent is no longer an empty box on a zoomed-out Ensemble board after a restart of Rafu.
- The label of a short message link is no longer cut. It shows its symbol, and all of the label when you point at it.
- Ensemble Chat no longer says that an agent did not run when the agent runs.
- Text, state and Git colors in Notion Light, GitHub Light, Dracula, Notion Dark and GitHub Dark are easier to read, also on a selected row.
- A Grok Build agent continues its last conversation after a restart of Rafu. Before, the empty session that Grok Build makes at each start could replace it, so the agent started a new conversation.
- With the light look of the system, you can see the buttons of a question in the notch.
- Rafu recognises the empty prompt of Grok Build 2.0.25, so Deliver works there again. It does not type while Grok Build opens an earlier conversation or has a line in its queue.
- When Rafu refuses the Ensemble link of an agent session, the agent gets the reason. Before, it always got a general text about the connection.
- Rafu does not type the start command of an agent into a terminal that has printed nothing yet. The command waits for the first output of the shell.

## [0.1.38-beta] - 2026-12-20

### Added

- The Dynamic Island / Live Activity feature needs macOS 27.3 or later.

### Fixed

- Antigravity: the background wait task now works. Rafu asks the agent to run it outside the agent's command sandbox, which blocked its connection to Rafu. Before, the wait task stopped after 2 seconds and Rafu typed the reminder.

## [0.1.37-beta] - 2026-12-17

### Added

- The Dynamic Island / Live Activity feature needs macOS 27.3 or later.

### Fixed

- When a Rafu terminal cannot find an agent program (for example after a Codex update that did not finish), it now says so, gives the likely cause and shows the commands to try in the same terminal. Before, it showed only "The Ensemble agent launch could not be prepared."

## [0.1.36-beta] - 2026-12-16

### Added

- The Dynamic Island / Live Activity feature needs macOS 27.3 or later.
- Settings ▸ Notch ▸ Live Activity ▸ "Name beside the mascot" sets the name in the island. Choose Off, a script (Gujarati રફૂ, Hindi रफ़ू, Bengali, Gurmukhi, Telugu, Kannada, Malayalam, Odia, Sinhala, Japanese or Korean), or a custom name of at most 2 characters.
- Grok Build gets the Ensemble message reminder through its own local service. Rafu does not type into the terminal for it. If Rafu cannot use that service, it types the reminder as before.
- Antigravity: Rafu can ask an idle agent to run a small wait task in the background, so that the agent wakes when an Ensemble message arrives. This is an early version. When the wait task does not run, Rafu types the reminder as before.

### Changed

- The island shows no name beside the mascot by default. To see રફૂ again, choose Gujarati in Settings ▸ Notch ▸ Live Activity.

### Fixed

- Grok Build gets Ensemble messages after a long idle time. Before, the recap that Grok shows after an idle time stopped the delivery, and Deliver did nothing.
- A Codex link recovers when Codex goes back to the linked conversation. Before, the link could stay disconnected after Codex showed another conversation.

## [0.1.35-beta] - 2026-12-16

### Added

- The Dynamic Island / Live Activity feature needs macOS 27.3 or later.
- Rafu shows in the Dynamic Island of your Mac as a Live Activity.
- The island shows one of four states: an agent request, a meeting recording, agent activity, or usage. Settings ▸ Live Activity sets which states show and their order.
- Answer an agent request from the island with Allow or Deny, when the island can show the full request. For a question set, the island shows the first question and an Answer button that opens Up next.
- Pause or stop a meeting recording from the island.
- The usage view shows a ring for each agent and the time to the next reset. Click an icon tab to see one agent.
## [0.1.34-beta] - 2026-12-13

### Fixed

- Rafu does not quit when your Mac is very low on memory. Before, this could occur after you opened Meetings one time, also with no meeting active.
- Rafu does not quit when a terminal pane in a split Terminal Group has focus and macOS reads the menus in the background.

## [0.1.33-beta] - 2026-12-08

### Changed

- The disk image opens in a Rafu window. Drag Rafu onto the Applications folder beside it.

## [0.1.32-beta] - 2026-12-08

### Changed

- Rafu comes as a disk image (.dmg). Open it and drag Rafu to Applications. There is no zip download.

### Fixed

- macOS does not say that Rafu is damaged when your Downloads folder syncs with Google Drive, Dropbox, iCloud or OneDrive. If an older copy shows this message, delete it and install from the disk image.

## [0.1.31-beta] - 2026-12-07

### Added

- Rafu updates itself. It looks for a new version one time each day. It installs an update only after you click Install.
- The update window shows the changes in the new version.
- The status bar shows "Update available" when you did not install a new version. Click it to see the update.
- Rafu is signed and notarized by Apple. You do not remove the quarantine flag by hand.
- Every installed agent, also Antigravity, can start on an Ensemble from the Agents list, the board's Add menu, the menu bar and the command palette. You can also drag an agent to the board.
- Grok Build replaces the Cursor CLI in the Agents list. Rafu shows its activity, its usage, its sessions in Agent History, and its questions in Up next and the agent peek, where you can answer them.
- Grok Build gets Ensemble messages. When the Ensemble switch is on, Rafu tells an idle Grok Build or Antigravity agent that a message waits.
- Help ▸ Export Diagnostics… saves Rafu's log for this run to a file. The file has no file contents or messages. Review it before you share it.

### Changed

- This is the first signed version. macOS can ask for the permissions of Rafu again one time.
- Version 0.1.30-beta cannot update itself. Download this version by hand one time.
- The Agent History filter shows agent icons, so all agents fit.

### Fixed

- Codex installed with npm connects in an Ensemble.
- The Deliver button works for an Antigravity agent that you started with `agy` in a terminal, also before its first turn.
- The `rafu` command in the terminal and the Antigravity tools continue to work after Rafu moves to the Applications folder.
- Ensemble messages reach an idle Antigravity agent after its first turn. Before, Deliver changed to "Open terminal".
- "Open terminal" on the agent peek and in Up next goes to the agent's node on the Ensemble.
- The Meetings pane in Settings can be selected again.

## [0.1.30-beta] - 2026-12-05

### Added

- Antigravity agents get Ensemble messages when a turn ends. An idle agent gets a message with the Deliver button or, if you turn it on, with a typed line.
- Settings has a Permissions pane. It shows Accessibility, Screen Recording, Automation, Microphone and System Audio. A guide helps you add Rafu to a list in System Settings.
- After an update, Rafu shows the agents that you must connect again.
- Rafu offers to move itself to your Applications folder when it runs from Downloads or the Desktop.
- The app icon of a beta version has a BETA ribbon.
