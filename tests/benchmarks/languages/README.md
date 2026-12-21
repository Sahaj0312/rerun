# Multilingual import checks

Checked December 21, 2026 with the macOS import harness. The app detects the dominant language from spoken lines and stores a language code when confident. It can sample an individual role separately. Neither hint determines a character’s accent. Speaker labels, scene names and dialogue stay in the source language. The direction of each displayed line follows its first strong directional character.

## Full plays

| Edition | Acts | Scenes | Printed roles | Dialogue words checked | Differences |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Molière, L’Avare](https://www.gutenberg.org/ebooks/6318) | 5 | 44 | 13 | 20,861 | 0 |
| [Jacinto Benavente, Señora ama](https://www.gutenberg.org/ebooks/67726) | 3 | 33 | 20 | 20,181 | 0 |

The reference reader in `score.py` reads the pinned French and Spanish text editions independently of the app. It compares each scene’s ordered pairs of words and speakers, including a shared cue. It checks the detected language and section count. Punctuation, whitespace, typography, precise line breaks, heading names and stage direction fidelity are outside the full-play score. These editions informed development. New layouts and scans may behave differently.

The [five English plays](../plays/README.md) retained their previous results across 95,949 scored words. The six words without a clear printed speaker remained flagged.

## Short scripts

The fixtures in `examples.json` cover Arabic, Chinese, French, Hebrew, Hindi, Japanese, Russian and Spanish. Each has two scenes, two characters, six speeches and an action. The offline Swift tests check the headings, speech text, speaker order, action, language, persistence and recovery from missing model labels. A separate example covers Arabic and English in the same scene and reply.

A one-page selectable PDF of each short example was also rendered using AppKit and imported through the live service. All eight saved scene arrays matched their text counterparts. The Arabic, Hindi and Russian PDFs had damaged text layers on this system. The importer sent an image of each affected page for transcription and recorded the page for review. These are small examples. Font encodings vary and the damage checks can miss errors or trigger additional transcription requests.

## Reproducing the checks

Run `bash tests/import.sh` from the project root on macOS for offline checks. To download the two full plays and import them through the production client, run the following with the private beta access file available. The harness checks the source hashes before import. Requests to the live analysis service can incur charges if the importer needs help.

```sh
work=$(mktemp -d)
bash tests/benchmarks/languages/run.sh --live "$work/sources" "$work/results"
```

To rescore the saved results without provider calls, use `python3 tests/benchmarks/languages/score.py "$work/sources" "$work/results"`.
