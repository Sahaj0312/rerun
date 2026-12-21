# Script analysis for the Rerun private beta

The Worker uses GPT-6 Luna (`gpt-6-luna`) for text classification and transcription and GPT-6.1 Terra (`gpt-6.1-terra`) for a second pass over every new PDF. Both use reasoning effort `none`. Previously saved breakdowns stay on the device and do not need to be regenerated.

The app keeps the imported document in Application Support. Selecting **Analyze script** first checks the layout on the device. Consistently formatted passages with explicit speaker cues and supported continuations can be assembled locally. For ambiguous passages or irregular layouts the app sends numbered excerpts to the separate `rerun-analysis` Worker. For PDF pages with no extractable letters or signs of damaged font encoding it sends a JPEG for transcription first. The app flags these pages for review. Language identification uses dialogue on the device. See the [multilingual import checks](../../tests/benchmarks/languages/README.md). The Worker calls the OpenAI Responses API with `store` disabled and replies with layout markers, a transcription or suggested discrepancies. The Worker has no database binding, account creation or script logging. Provider processing remains subject to [OpenAI data controls](https://developers.openai.com/api/docs/guides/your-data/).

The Swift client assembles dialogue from source rows, keeps completed requests in memory for retries while the review sheet remains open, and saves the final breakdown next to the library. Removing a script also removes its breakdown. A fresh import starts from scratch. The [five-play benchmark](../../tests/benchmarks/plays/README.md) covers normalized dialogue and speaker attribution.

## PDF verification

For every PDF, **Analyze script** shares the contents of all pages with OpenAI through Cloudflare. The app matches the assembled draft back to the original pages in reading order, splits cross-page speeches for comparison and flags uncertain positions. Empty drafts are checked too. It sends each page and its draft to `/v1/verify`. Selectable pages use single-page PDF files. Scans, annotated pages, oversized exports and rejected PDF encodings use rendered JPEGs. TXT and RTF imports skip verification.

Terra compares the page to the draft and returns issues. The app maps each issue to a page and, when available, an editable line. These suggestions never replace source dialogue automatically. Check the original page before accepting edits. The cast screen keeps the page findings separate from the parser’s existing scene review flags. The page count indicates completed checks, not a guarantee of accuracy.

Up to three page checks run concurrently. The app paces inference and verification separately and waits a minute before retrying a rate limit once. An interrupted import cannot save a partially verified PDF as complete. Retrying with the review sheet open reuses completed requests. Each page adds a paid verification request, plus any retries or transcription. The Worker accepts up to 500 draft rows and 2.1 MB of decoded PDF or JPEG data per verification request.

## Preparing the cast

After selecting a role, open **Rehearse → Prepare voices → Generate voices**. Voice preparation always covers the entire script, even when the actor wants to start midway through. Luna chooses the accent and delivery.

- `/v1/cast` sends Luna up to four short dialogue samples and three context excerpts for each uncast partner. With `clarify` enabled, each role receives either a voice or one question about ambiguous gender or conflicting age clues. A literal role label can resolve a redundant gender question. The actor must select an answer for each question before continuing. No answer is preselected. The answers stay with the local breakdown and accompany the next request for that role. Already cast characters keep their assignments. No direction or synthesis starts until casting finishes.
- The Worker validates the result against the 21 premade voices in `voices.json`. Matches for explicit answers take priority over avoiding voice reuse. Accent and delivery can vary. Legacy imports keep their existing cast and saved direction data. New casting and direction requests use automatic settings even for older imports.
- `/v1/direct` sends Luna up to 60 rows or 20,000 UTF-16 units at a time from each scene. Actor dialogue and stage directions provide context. Luna can return only a delivery cue from the fixed vocabulary for each performable row. OpenAI requests have `store: false`.
- `/v1/speech` sends eligible scene partners’ dialogue and delivery cues to [ElevenLabs speech synthesis](https://elevenlabs.io/docs/api-reference/text-to-speech/convert) using Eleven v4 at 64 kbps MP3. The phone splits long lines at 2,000 UTF-16 units. Stage directions and unconfirmed lines are skipped. On shared lines only the other speakers are voiced. The Worker returns audio with `no-store`. Provider data policies still apply.
- Direction and casting share 30 requests per minute. Speech has a separate 90 per minute limit. The app queues one speech request at a time. Explicit pause finishes the active request and saves the result. Closing the app or a network interruption can still lose an in-flight response. Only planning requests automatically retry once on 422 or 5xx.
- The app keeps cast, cues and validated MP3s under `Scripts/.voices/<script filename>/v1`, excluded from backup. After an edit, run preparation again to fill gaps. Unchanged speech requests reuse local clips, including clips from a previous single-scene import. Deleting the script removes its voice folder. In a prepared scene use the play buttons to hear saved lines offline.

## Rehearsal

Use **Try a sample script** on the Scripts tab to import *The Last Train*. Analyze it, choose Ellie, and prepare the voices. Tap **Done** and **Start rehearsal**. James speaks first. Start at the beginning, resume a saved line or choose any scene or line. Tap the scene title during rehearsal to move around. Pause and resume restart the current line. The eye button hides the actor's lines, with an optional hint and reveal. The app saves a bookmark and preferences for each role under `Scripts/.rehearsals`. Deleting the script removes its bookmarks.

With **Listen for my cues** enabled, the app requests microphone permission and buffers the start of each solo turn locally while it connects. An authenticated `POST /v1/listen` with an empty JSON object issues a single-use ElevenLabs token. The Worker requests a 600-second session limit and rate-limits token requests separately. The app streams 16 kHz mono PCM directly to ElevenLabs Scribe v3 Live during the actor's turns. Rerun does not save the microphone audio or transcripts. Processing by ElevenLabs is subject to the provider's data policies.

The app compares revised transcripts with the expected words and waits for a short pause. A pause alone never advances the script. Shared and unconfirmed lines wait for manual advancement. Tap **Next** or **Finish** at any time, including during a recording. Switching off the microphone keeps saved cast playback available offline. Permission, connection and recognition failures leave the manual controls available.

## Private development

From the repository root, install dependencies with `npm ci --prefix backend`. Supply `OPENAI_API_KEY` or `OPENAI_KEY` from a trusted environment. Run `node backend/analysis/deploy.mjs` with the authorized Wrangler profile named `rerun`. The deploy script uploads the OpenAI credential and an import token. Supply `ELEVENLABS_API_KEY` in the environment on first voice setup or rotation. Omitting this variable preserves the existing ElevenLabs secret. Provider keys belong only in Worker secrets. The original registration Worker remains disabled.

The token is separate from provider credentials. It is stored locally in the ignored `rerun/AnalysisAccess.plist` file and bundled for local development. Release builds exclude it and prompt for a private access code. A deployment without this file generates a new token and invalidates previous copies. Treat the debug build and access file as private. Before public distribution replace this shared beta token with per-device verification and usage budgets. Rate limiting is a secondary control, not a spending cap.

## Checks and limits

- Run `bash tests/import.sh`, `bash tests/voices.sh`, `bash tests/cues.sh`, `bash tests/listener.sh`, `bash tests/rehearsal.sh` and `npm test --prefix backend` on macOS for offline checks.
- Use `cd backend && npx wrangler deploy --dry-run --config analysis/wrangler.jsonc --profile rerun` to check the analysis deployment.
- Excerpts have at most 90 rows and 12,000 UTF-8 bytes. The client caps imports at 500 PDF pages, 2 MB of extracted text and 240 excerpts. Scans add one transcription call per image page. Users should check scanned dialogue and speaker assignments against the original.

The optional macOS test `bash tests/benchmarks/voices/run.sh --live "$(mktemp -d)"` uses the private beta file. It makes paid planning requests and two short speech requests using a synthetic scene. It then reopens the local files to check offline retrieval.

The optional macOS test `bash tests/benchmarks/rehearsal/run.sh --live "$(mktemp -d)"` imports the bundled sample and uses paid APIs for planning, five cast recordings and five live Scribe connections. It decodes the recordings silently and supplies Ellie's lines using the Mac's Samantha voice. Test actual microphone routing, playback volume and interruptions on a physical iPhone.
