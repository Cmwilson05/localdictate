# LocalDictate

Dictation that stays on your device. An iPhone app and a Mac menu bar app that turn speech into text with Cohere Transcribe 2.0 Nano, running entirely on the device. No account, no server, no analytics.

## What it does

- **iPhone:** start from the app, or from the Action Button through a shortcut, and stop from the app, the Live Activity on the Lock Screen, or the same shortcut. Speech is transcribed in pieces while you talk, so the text is ready soon after you stop. Copy or share it from the app.
- **Mac:** hold Control-Space to talk and let go to paste the text at your cursor, or tap once to keep recording and tap again to finish. Change Shortcut in the menu picks other keys.
- **Prompts:** Copy with (and Share with, on the iPhone) puts a prompt before the transcript, such as "This is a raw meeting transcript. I would like a summary with action items here in chat." The transcript reaches a chat app already asking for what you want. The two apps can use one list of prompts: each has a Share Prompts in a Folder choice that keeps the list in a `Prompts.txt` file in a folder you pick, such as one in iCloud Drive. Any other `.md` or `.txt` file in that folder is a prompt too, named after the file, so a long prompt with its own headings can stay a file of its own.
- **Clean or verbatim:** clean, the default, leaves out fillers like "um" and repeated words. Verbatim writes everything as spoken.

English only.

## Privacy

- Speech becomes text on the device. The only time either app uses the network is the one-time model download (about 530 MB) from Hugging Face, which sees that request like any download.
- No account, no analytics, no tracking.
- Audio is deleted as soon as its transcript is written. A recording that fails or finds no speech keeps its audio for one hour so you can retry it, then that is deleted too.
- Transcripts stay until you delete them, one at a time or all at once with Clear All.
- Sharing prompts between the two apps is off until you turn it on. It keeps the prompt text in a file in a folder you pick, so whatever syncs that folder (iCloud Drive, for example) stores your prompts. Transcripts and audio never go there, and the apps themselves still only read and write a file on the device.
- Transcripts are kept out of backups: iCloud and Finder backups on the iPhone, Time Machine on the Mac. A device restored from a backup comes back without them. Other backup tools on a Mac may still copy them.

## Recording other people

In many places, recording a conversation needs everyone's consent, and deleting the audio afterward doesn't change that. Dictate your own thoughts, or ask first.

## Getting it

There's no App Store version. You build it yourself on a Mac with Xcode:

- **Mac app:** `cd mac && ./build.sh --install`. Details in [mac/README.md](mac/README.md).
- **iPhone app:** open `ios/LocalDictate.xcodeproj` in Xcode and run it on your phone with your own Apple account. Details in [ios/README.md](ios/README.md).

Each app downloads the model once, at first use.

## How it was made

Built with Claude Code in one day, December 9, 2026. The history is the record: it comes from two private repos, one per app, merged here with every commit kept, and each commit names Claude as co-author. The build plans, with the reason for each decision, are `ios/PLAN.md`, `mac/PLAN.md` and `mac/PORT-PLAN.md`.

| Folder | What's in it |
| --- | --- |
| `ios/` | The iPhone app, its Live Activity, and `Core`, the engine both apps share |
| `mac/` | The Mac menu bar app, built against `../ios/Core` |

## Support

A personal project, shared as is. You're welcome to open an issue, but there's no promise of support or updates.

## Credits

- **Cohere Transcribe 2.0 Nano**, the speech model, by Cohere Labs ([model page](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano)). Apache 2.0.
- **FluidInference**, for the [Core ML version of the model](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) and [FluidAudio](https://github.com/FluidInference/FluidAudio), the Swift library that runs it. Both Apache 2.0.
- **Simon Willison's [cohere-transcribe-ui](https://github.com/simonw/cohere-transcribe-ui)**, the starting point. The first version of the Mac app was a menu bar wrapper around its server. Both apps are now native Swift and include none of its code. Apache 2.0.

LocalDictate isn't made or endorsed by Cohere, FluidInference or Simon Willison.

## License

Apache 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
