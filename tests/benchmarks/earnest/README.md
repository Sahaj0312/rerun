# Rerun import benchmark · The Importance of Being Earnest

One live GPT-6 Luna run on December 21, 2026. The macOS harness used Rerun’s Swift PDFKit importer, assembler and local store. It called a local copy of the analysis Worker for token accounting, using the production prompt, schema and model with reasoning disabled. The test excluded Cloudflare routing, rate limits, device UI and voice generation.

## Results

| Measurement | Result |
| --- | ---: |
| PDF pages with selectable text | 84 of 84 |
| Sequential requests | 35 successful, 0 retries |
| Import through save and reload | 65.92 seconds |
| Acts represented in saved scenes | 3 of 3 |
| Real roles detected | 9 of 9 |
| Entries in the saved cast | 12 |
| Correct speaker markers at expected cue starts | 877 of 879 |
| Reference dialogue words matched in order to the expected speaker | 17,812 of 18,156 |
| Speeches with all expected words matched to the expected speaker | 816 of 879 |
| Matched words assigned to other roles | 107 across 6 speeches |

The saved cast includes PREVIOUS twice in dialogue, plus two pairs represented as separate roles. On page 12, a missing boundary gives Jack’s whole reply to Algernon. On pages 48 and 71, continuations go to PREVIOUS. These are rehearsal errors even when most speaker cues are correct.

## How to read the review sheet

[Review the flagged cues](review.csv). Each row gives the one-based cue, PDF page and chunk where that cue begins. The error can occur later in the same speech. The 66 rows include 63 speeches with alignment or attribution differences, one additional missed cue whose words stayed with the right speaker, and the two shared cues.

The [Lafayette PDF](https://theater.lafayette.edu/wp-content/uploads/sites/59/2018/01/The-Importance-of-Being-Earnest.pdf) and [Project Gutenberg text](https://www.gutenberg.org/cache/epub/844/pg844.txt) agree on the ordered sequence of 877 individual and two shared cues. The cue check compares the expected PDF row and speaker to the returned marker. It measures recall and allows additional markers.

For dialogue, the comparison excluded headings, speaker labels and bracketed directions from the reference. It matched lowercase alphanumeric runs in order with Python SequenceMatcher and autojunk disabled, expanding æ and œ. Each match also had to agree on speaker. Shared labels counted as matches when both names agreed. The score measures coverage. It does not penalize extra words, check punctuation or guarantee that an actor can select a shared line.

Of the 18,156 reference words, 237 did not align in sequence. Differences include extraction order and edition differences. They cannot all be counted as deletions. The saved dialogue also had 133 unmatched words. Some reordering was evident in PDFKit output before model processing. A manual check of the page layout is needed to attribute individual differences.

## API cost

OpenAI returned 58,020 input tokens, including 57,915 short cache writes, zero cache reads and 10,106 output tokens. At [standard Luna rates](https://developers.openai.com/api/docs/models/gpt-6-luna), the calculation in USD is (105 × 0.10 + 57,915 × 0.125 + 10,106 × 0.50) / 1,000,000 = **$0.012302875**. This is a usage-based calculation before any account discounts or taxes. It excludes audio.

## Source fingerprints

| File | SHA-256 |
| --- | --- |
| PDF | 4a264c01a4acefb0f02524703ff30bb6839dc7e0c7e93578629cc283d616ec91 |
| Reference text | 1b8a58099bb1cdef6a845277a4bacf2f4a268702c165bde30124d4b5105d1851 |
