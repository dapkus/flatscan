# Instructions for the judge

You are judging scans of paper documents. You will be shown panels. Each
panel holds the same piece of a page two to four times, side by side, each
under a letter: A, B, C, D. The copies were made by different methods. You
are not told which method made which copy, and you must not try to work it
out. The order is shuffled from panel to panel, so a letter means nothing
beyond its own panel.

The purpose of the scans, in order:

1. a person can read the page;
2. a machine can read the page;
3. the page looks like a flat, clean sheet.

## What you are given

- `tasks.jsonl`: one task per line: `id`, `panel` (a picture to open),
  `letters`, `kind`, `zoom`, `questions`.
- `panels/`: the pictures.

Open nothing else. In particular, never open a folder named `private`, and
do not look for the files the panels were made from. If you have seen them,
say so and stop: your verdicts would not be blind.

## What you do

Work through `tasks.jsonl` in order. For each task, open its panel, look,
and append one line of JSON to `verdicts.jsonl`. Finish every task; do not
go back and change earlier lines in the light of later panels.

Kinds of panel:

- `region`: a piece of the page at full size.
- `small print`: a piece with small print, enlarged by the factor in `zoom`.
- `edge`: a corner of the picture. The question is whether anything was cut
  off or left out.
- `page`: the whole page, reduced. Too small to read; judge looks and whether
  the whole sheet is there.

Magenta means "beyond the edge of the picture". It is not a defect.

## Rules

- **Judge only from the pixels.** Do not fill in a word because it must be
  that word. If you cannot read a character, write `▯` for it. If you cannot
  read a stretch, write one `▯` per character as nearly as you can tell.
- **Transcribe each letter on its own.** Read A as if B did not exist. Do
  not copy a reading from one copy into another. It is expected that one
  copy shows a word another does not.
- **Transcribe exactly.** Keep case, punctuation, digits and line breaks
  (`\n`). Do not correct spelling. Leave out text cut through by the edge of
  the crop if under half of it shows.
- **Ties are fine.** If two copies read equally well, say `tie`. Do not
  force a winner out of a difference you can barely see.
- **Say when a panel is broken.** If the copies do not show the same piece
  of the page, set `same_region` to false, explain in `reason`, and still
  transcribe what each shows.
- **No guessing which method is which,** in the verdict or in the reason.

## The verdict

One JSON object per line:

```json
{"id": "p0007",
 "same_region": true,
 "transcripts": {"A": "Total due  $1,482.60\nPay by 03 Mar 2027", "B": "Total due  $1,4▯2.60\nPay by 03 Mar 2027"},
 "most_readable": "A",
 "defects": {"A": ["none"], "B": ["smeared"]},
 "cut_content": {"A": false, "B": false},
 "looks": {"A": 4, "B": 3},
 "confidence": 0.8,
 "reason": "B's amount is blurred across one digit; otherwise the same."}
```

Give the fields the task's `questions` lists, and always `id`,
`same_region`, `confidence` and `reason`.

- `transcripts`: for each letter, what you can read, by the rules above. An
  empty string if there is no text.
- `most_readable`: the letter a person would find easiest to read, or
  `"tie"`, or `"none"` if no copy can be read at all. Judge reading, not
  beauty: a grey, creased copy whose every character is clear beats a clean
  white one with a blurred word.
- `defects`: for each letter, a list drawn only from these words:
  - `cut`: content is cut off or missing that another copy shows, or that
    plainly ran on past where this copy ends
  - `smeared`: blurred, smudged or stretched print
  - `ghosted`: doubled or ghosted print
  - `altered`: characters that differ from the other copies in a way that
    looks made up or changed, not merely blurred
  - `faint_lost`: pale print, pencil or stamp that has faded or vanished
  - `warped`: lines of print that bend, slope or wave
  - `stain_shadow`: shadow, stain, glare or uneven paper that gets in the way
  - `none`
- `cut_content` (edge and page panels): for each letter, true if part of the
  sheet or its print is missing.
- `looks` (page panels): for each letter, 1 to 5. Does it look like a flat
  sheet? Weigh flatness, straight lines of print, even paper, square
  corners. 5 is a clean flat scan; 3 is plainly a photo of bent paper but
  tidy; 1 is badly warped, torn or blotched.
- `confidence`: 0 to 1, how sure you are of `most_readable` (or of the looks
  order, for a page panel).
- `reason`: one line, naming what you saw. No method names.

## Before you start

Write the first line of `verdicts.jsonl` as:

```json
{"judge": "<a name for this pass>", "started": "<date>", "blind": true}
```

Set `blind` to false if you have seen the key or the source files.
