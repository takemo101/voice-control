# voice-control (English summary)

**Hold a key and speak, and your Mac does it.** A macOS menu-bar app (and the `vc` command) that runs Mac operations from your voice or text, and answers questions in a chat. The full documentation is in Japanese ([README.md](README.md)); this page is a short English guide. **It is an experiment, not a finished product.**

[Download the latest dmg](https://github.com/takemo101/voice-control/releases/latest) (macOS 26 or later, Apple silicon).

## What it does

| Use | How | What happens |
|---|---|---|
| Ask by voice | Hold a key (default: Shift), speak, release | Tiny-Jev (an on-device 0.6B model) picks a matching skill; only the commands that skill allows are run |
| Dictation | Another key | Your speech is typed into the frontmost app |
| Chat | A chat key, or the Chat window | Questions are answered by Apple's on-device model or an agent you choose (agy, opencode, grok, pi, Claude, Codex…), with optional tools |
| Meeting transcription | A dedicated shortcut (toggle) | Sound playing from your Mac (and, optionally, your microphone) is transcribed into a chat-shaped panel — tidy, save (Markdown, subtitles) and summarize. Transcription only |

Audio never leaves your Mac. Recognized text (tidy, summaries, “Now”) is processed by the model that runs skills: the on-device Apple model by default, a server on your LAN only at a place you approve, never the cloud. Screen contents leave your Mac only if you explicitly choose an external agent (the settings window says so).

## Meeting transcription (experimental)

- **Start / stop** with a dedicated shortcut (Settings > Keys, “Voice input (meeting)”) or the panel button. Needs the Screen Recording permission (audio only; this app's own sound is excluded). A red dot appears in the menu bar while it runs.
- **The other side vs. you**: sound from your Mac is “Other”; turn on your microphone (off by default; headphones recommended) to add “Me”. Copy, export and history keep the two apart. The panel is chat-shaped, ordered by when things were said, with search, per-line copy and delete.
- **Current topic** (off by default; Settings > Voice input (meeting) or “…” in the panel): a banner pinned above the conversation shows what is being discussed now and the key points so far (up to 5; an interim result). Click anywhere on it to open or close it (the topic and one point when closed, all points when open); both the banner and the markers can be copied. It is rebuilt every few sentences or every minute from the previous result plus the new sentences and replaces the old one (earlier points are kept; new ones are highlighted briefly). Each update sends the meeting text to the model that runs skills (a LAN server if that is what you use). Every update also leaves a small “Now” marker in the conversation list (the topic and the points that are new), right after the last sentence that update used, so you can see which part of the conversation it reflects (you can delete a marker). The final result and the changes over time are added to the meeting Markdown; the full summary is the Summary tab.
- **Tidy** (per side, off by default), **export** (Markdown, plain text, SRT/VTT subtitles), **auto-save** to a folder you choose (off by default), and **summaries** in their own tab: whole meeting, a topic or comment, or selected lines.
- **Privacy**: audio is never saved. Text is saved only if you turn history on or choose a folder (files are readable only by you). Tidy and summaries use the model that runs skills (on-device Apple model by default; never the cloud; a LAN server only at a place you approved).
- **Stopping** returns right away; leftover tidy-ups (they pile up when the model is slow) finish in the background, then the summary and the save run.
- **Limits**: Apple's recognizer finalizes a sentence only after a pause, so bubbles hold several sentences and appear a few seconds late; summaries can mix up who owns a task. Real-microphone and long-meeting checks are still pending a human.

## Menu bar

The menu shows only what you use often: status, Open chat, Open Voice input (meeting) (it becomes “Stop transcribing the meeting” while running), Voice input (microphone) ▸ (paste the last input, recent inputs, key to send after typing), Settings… and Quit. Diagnostics, the data folder, the `vc` command and update checks are in the Settings window.

## Chat

- **Queue while it thinks** (like Zed and Codync): if you ask again while an answer is being worked on — by typing or by voice — the new question joins a queue (dashed bubbles in the conversation) and is sent when the current one finishes. Waiting typed messages are merged into one question; spoken ones go one at a time. Each queued message has **Send now** (stops the current question and sends that one first) and **Remove**. When the input is empty the send button becomes **Stop**: it stops the current question and drops the queue (the dropped messages stay in the log as “not sent”). Not included: injecting a message into the answer that is already running (Zed's Steer).
- **Spoken “stop”** (chat key only): saying only “stop”, “cancel”, “never mind”, “wait” (or the Japanese equivalents) stops reading aloud and the current question and drops the queue. It is a whole-utterance word match (no model): a longer sentence such as “stop the music” is an ordinary question. The words are fixed for now (not configurable).
- **Answers can start sooner** (agents that stream over ACP): the text appears while the agent is still answering, and read-aloud starts sentence by sentence. It depends on the agent — measured: opencode streams, agy sends almost everything at once (little gain). Apple's model and non-streaming agents behave as before.
- **“Latest” button** when you scroll up in the conversation, and a **multi-line input** (Return sends, ⇧Return inserts a line break; up to 6 lines).
- **Attach files** (external-agent chats only): drop files on the chat window, pick them with the paperclip button, or paste copied files with ⌘V. They go with the next question only, and **you are asked before every send** (names, sizes, destination). Small text files (up to 100 KB) are passed as content; others are copied into the working folder for the run and passed as a link, only when tools are “+ Read files” or higher. Keys, `.env`, `~/.ssh`, and this app’s data are refused (judged by name and location — the confirmation is the last safeguard).
- Chat history is kept in memory only.

## Dictation extras (experimental)

- **Keys to press after typing** (Settings > Dictation): add as many as you like with “Add a key” (Enter, ⌘Enter, …). The choices are “Don't send” plus those keys; switch with a shortcut, the menu bar, or the “Current key” setting (no restart).
- **Paste the last input again** (shortcut in Settings > Keys, or the menu bar) and **copy a recent input** (the last five are kept in memory only).
- **History** (Settings > History, **off by default**): when on, only the typed text and the time are saved, in `~/.voice-control/history.jsonl` (readable only by you), for 7 days by default. Search, copy, delete one, or delete all. Nothing is sent anywhere.
- **Text cleanup**: remove filler words (um, uh…), and add a space before English text typed right after a word (never for Japanese).
- **Vocabulary** (Settings > Voice input (microphone) > Vocabulary > Edit…; also applied to meeting text): recognition often writes names and English words by sound. Add rows with a **correct spelling** (`GitButler`) and optional **mishearings** (`ギットバトラー、ゲットバトラー`). A mishearing is always replaced by the correct spelling by string match (no language model). The correct spelling is also passed to tidy-up, summaries and “Now”, so that part only helps when a language model runs, and how much depends on the model (measured on synthetic sentences: 0/10 → 8/10 on a LAN model, 0/15 → 3/15 on the Apple model). It is *not* passed to speech recognition itself (tried; no effect on Japanese audio). Only the words you type are stored.
- **Pasting** (Settings > Voice input (microphone)): “Paste, then restore” (default), “Paste, keep the text” (leave it on the clipboard), or “Copy only” (no paste, no Accessibility permission, no key sent afterwards). Kept or copied text may be recorded by clipboard-history apps.
- **Read-aloud voice** (Settings > Voice > Read aloud > Voice source; **default: the Mac voice**): choose a **downloaded model**, Supertonic 3 (31 languages including Japanese, 10 voices, about 140 MB). It makes the voice **on this Mac** (neither text nor audio leaves it). It is downloaded only when you press “Download” (a pinned version, verified by SHA-256, from Hugging Face; it is not bundled). It speaks sentence by sentence while generating and stops immediately when stopped. Loaded, it uses about 330 MB of memory and is released after a minute unused. **If it cannot read (damaged file, load failure), the Mac voice reads instead.** The model weights are under BigScience OpenRAIL-M, which has use restrictions (see THIRD_PARTY_NOTICES.md). Judge how natural it sounds by ear: what was measured is only that synthesized speech, fed back through recognition, returns the same sentence.

## Settings pages

General · Keys · Voice (language, recording, read-aloud) · Voice input (microphone) · Voice input (meeting) · History · Chat · Models · Skills.

## Languages

Two settings, both defaulting to Japanese:

- **Display language** (Settings > General > Language): the UI text (settings window, dialogs, menu, on-screen panel, screenshot selection, chat and Markdown windows, the `vc` command help) is shown in Japanese or English. Skill names/descriptions and agent answers are not translated. Permission prompts (microphone etc.) follow your Mac's language.
- **Speech recognition language** (Settings > Voice > Language: Japanese / English / Auto): the language you speak. **Auto** detects the language from the audio, but only with a downloaded Whisper model; Apple's recognizer must be told a language, so Auto means the Mac's language there. It affects recognition (Apple SpeechTranscriber `en-US`, or the downloaded Whisper model), live captions, the spoken voice, the spoken "yes" for confirmations, and the language the models are told to answer in.

The skill selection was built and measured in Japanese. With the same sentences translated to English it worked (action vs. chat: 19/20 and 20/20 on 40 sentences), but confidence is lower, so you may see more confirmations. The spoken “stop” words work in both Japanese and English; the “end the chat” phrases are Japanese only.

**Languages can be added** (for developers): per-language data (names, spoken “yes”, filler words, “stop” words…) lives in one place, translation tables are per language, and untranslated strings fall back to English. See [docs/development.md](docs/development.md) (Japanese). Adding a language covers the UI, recognition and read-aloud only; the skill selection accuracy has been measured only in Japanese and English.

## Getting started

1. Open the dmg and move `VoiceControl.app` to Applications. If Gatekeeper blocks it: `xattr -dr com.apple.quarantine /Applications/VoiceControl.app`.
2. Open Settings > General and follow the setup checklist (microphone and accessibility permissions, the Tiny-Jev model download, about 1.2 GB).
3. Hold the key, say "Open Calculator" (or the equivalent in your language), release.

## Safety in brief

The language model can only run commands that a skill's `allowed-commands` permits; the check is done in code, not in the prompt. Speech, screen text, and model output are treated as untrusted data. Destructive operations ask for confirmation. Speech and typed text are not written to files or logs, **except** the opt-in dictation history above and a screenshot you take yourself (kept for 3 minutes in a private location). When a command or an agent connection is stopped, the child processes it started are stopped too (next release). See [SPEC.md](SPEC.md) (Japanese) for the requirements.

## License

See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
