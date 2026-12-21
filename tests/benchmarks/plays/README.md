# Five-play import benchmark

On December 21, 2026 two fresh runs produced identical saved breakdowns for all five scripts. Each run matched **95,949 of 95,949 speaker-scored words**. All 95,955 reference words aligned in order, including six words in a speech with an uncertain attribution. The app marks that speech for review.

| Source | Format | Words with scored speaker | Sections | Printed roles | Rows to review | Run 1 | Run 2 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [The Importance of Being Earnest](https://theater.lafayette.edu/wp-content/uploads/sites/59/2018/01/The-Importance-of-Being-Earnest.pdf) | 84-page text PDF | 18,156 | 3 | 9 | 2 | 12.7 s | 13.3 s |
| [Lady Windermere’s Fan](https://www.gutenberg.org/ebooks/790) | TXT | 16,446 | 4 | 16 | 13 | 14.8 s | 14.7 s |
| [Romeo and Juliet](https://www.gutenberg.org/ebooks/1513) | TXT | 24,732 | 26 | 33 | 33 | 1.5 s | 1.7 s |
| [A Doll’s House](https://www.gutenberg.org/ebooks/2542) | TXT | 22,607 | 3 | 12 | 0 | 1.8 s | 1.8 s |
| [Uncle Vanya](https://www.gutenberg.org/ebooks/1756) | TXT | 14,008 | 4 | 10 | 39 | 28.7 s | 29.7 s |

The macOS harness uses the app’s Swift importer and the deployed Cloudflare Worker with live Luna for passages requiring model analysis. Fully resolved passages stay on device. Timings include import, parsing, any network requests, saving and reloading from local storage. Each run used a fresh library. Actual iPhone timings may differ.

## Interpretation

The [earlier Earnest run](../earnest/README.md) matched 17,812 words. The new parser recovered the six misattributed speeches, preserved both shared cues and produced no extra roles. The earlier run used a local Worker. Its network timing is only an approximate baseline.

The scorer reconstructs the expected dialogue using an independent Python reader, printed cue conventions and manually annotated paragraph exceptions. It checks normalized word order, omissions, extra words, attribution, the set of printed role names and section counts. It fails on mismatches. Input hashes pin the exact editions.

- For Earnest the reference is [Gutenberg 844](https://www.gutenberg.org/ebooks/844). One word in paragraph 282 differs across editions. The scorer explicitly uses the PDF reading there. The importer has no play-specific corrections.
- For the four text files the reference is derived from the same edition using separately implemented rules. These plays were used during development. The score measures regression performance on familiar layouts.
- The six words in paragraph 644 of Uncle Vanya follow an action with no printed speaker. The scorer requires all six words and an explicit review flag. It does not award credit for guessing the speaker.
- The review counts include potentially ambiguous stage actions and continuations. Some correct lines still require verification. Printed aliases such as RANK and DOCTOR RANK remain separate until an actor merges them.
- The score excludes punctuation, typography, exact speech boundaries, stage direction fidelity and detailed scene placement. It gives no guarantee for new layouts, multilingual text, damaged scans or handwriting.

## PDF verification results

The timings in the table above predate the Terra pass. With verification enabled, a fresh live import of *The Importance of Being Earnest* took 82.1 seconds on the macOS harness. All 84 pages completed and all 18,156 scored words matched. Terra returned zero discrepancies. The two separate parser review flags remained. The full five-play suite still matched 95,949 scored words with six additional words marked for review.

A separate synthetic Spanish page was checked twice with the live Worker. Both runs left the control page clean and flagged the affected rows in all eight altered drafts covering negation, wording, speaker, stage direction, omission, duplication, ordering and scene title. The model classified dialogue assigned to a stage direction as a speaker issue. These are small controlled tests and model output can vary.

To repeat just the Spanish test, run `swift tests/benchmarks/plays/VerifyPage.swift --live`. It uses the private access file, generates a one-page PDF locally and sends nine paid verification requests. Inspect the suggestions as well as the row checks.

## Reproduce

Run `bash tests/import.sh` from the repository root for offline tests. This covers misleading model responses at every boundary of a sample play, shared roles, song continuations, edited data, invalid labels, interruption, cancellation, long Unicode rows, size limits and a 2,400-speech script with zero provider calls.

The following optional macOS test uses the private development access file and incurs normal API charges. It downloads only the named public editions into the supplied directory and checks their hashes before calling the service.

```sh
work=$(mktemp -d)
bash tests/benchmarks/plays/run.sh --live "$work/sources" "$work/results"
```

To rescore saved results offline, run `python3 tests/benchmarks/plays/score.py "$work/sources" "$work/results"`. Keep the input files and saved results outside the repository. If Gutenberg updates an edition, review its changed paragraphs and annotations before updating the expected digest.
