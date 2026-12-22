# Stock-take: rules, and how to stop adding them

16 December 2026. A design study, not a change to what the app does. The question,
in the owner's words: "it feels like we're still accumulating a set of special
conditions we recognize and handle. How do we generalize the process?"

Short answer. Yes, the feeling is right, though not for the reason one might
fear. The rules are not overfitted: on held-out scans the last two days' work
gained as much as on dev (section 2). The trouble is cost and brittleness:
every new kind of scan needs new rules, and verdicts sit so near their limits
that they flip. This pull request adds the tools to measure both (scans moved
per rule; scans that flip under noise). The measuring was cut short by the
token budget: four rules of 27 were run, and they moved 3, 0, 1 and 2 of 84 dev
scans. The cause is one habit of design, described below. The cure is not a document classifier. It is to make
every decision a comparison of candidates on one score, with the candidates
coming from many cheap proposers and the picking done by a judge of the result.
The first stage is the page finder, and it can be proven on the dev set without
a rewrite.

Everything measured for this study is on the dev set. Held-out scans were not
run or looked at here; the held-out figures quoted in section 2 are the Mac
session's audit, by group only.

## 1. Inventory

How big it is (main, 16 December):

| File | Lines | Branches (`if`, `guard`) | Numbers compared against | Named options |
|---|---|---|---|---|
| `PageEdges.swift` | 2,350 | about 290 | about 220 | 20 |
| `SheetMesh.swift` | 2,655 | 237 | about 150 | 95 |
| `Trim.swift` | 1,540 | about 190 | about 100 | 32 |
| `FlattenCapture.swift` | 1,550 | about 175 | about 60 | 25 |
| `CreaseWitness`, `CreaseLayer`, `CuspHeight` (off; since deleted) | 2,150 | 216 | about 130 | 55 |
| `ParallaxRelief.swift` (off) | 1,080 | 73 | about 75 | 34 |
| `FoldFit`, `SmoothProfile` | 1,490 | 126 | about 80 | 23 |
| `Shading`, `SeamLight` | 1,190 | 98 | about 100 | 28 |
| `EdgeStraighten.swift` | 680 | 62 | about 45 | 20 |
| `LinePolish.swift` | 430 | 25 | 14 | 14 |

The last two columns tell most of the story. The net has 95 named options and
nearly every number in it is one of them, in metres, with a comment saying what
it is the size of. The page finder has 20 named options and about 220 numbers
compared against: nine in ten of its limits are bare numbers in the code, in
units of "score" or "share", that nothing can sweep or switch.

### The rule clusters

Each row is a group of rules and limits that do one job. Classes:

- **G** a generator: proposes an outline, a shape or a fix.
- **E** evidence: scores a candidate.
- **S** a sensor-error patch: makes up for a known way depth, the photo or the
  text reader is wrong.
- **P** physics or a prior: paper does not stretch, a sheet is a rectangle, print
  is straight.
- **X** a special case: a test with limits fitted to a few scans.

"Moved" is the number of dev scans (of 84) whose outline changes by more than
1 mm, or is found in one run only, when the rule is switched off
(`tools/ablate.py --fast`). "Not run": the switch exists and the run was
stopped to save tokens. A dash: no switch.

**Finding the page** (`PageRegion`, `PageEdges`, the checks in `FlattenCapture`)

| # | Rule cluster | Class | Came from | Moved |
|---|---|---|---|---|
| 1 | Plane near the middle of the view, 4 cm band, connected blob, rim eroded | G, S | first design | – |
| 2 | Edge pixels, the page's direction, straight line candidates in two families (28 a side) | G | first design | – |
| 3 | Other directions tried when the commonest gives no page | G | PR 85: a note on a table with a grain | not run |
| 4 | Sides that wander 2 mm; a second search whose sides may kink 8 mm | G | folded pages | not run |
| 5 | Every four lines round the centre, the best 3,000 scored in full | G | first design | – |
| 6 | Score: edge pixels along the sides, one colour inside, another outside (0.55, 0.15, 0.20) | E | first design | – |
| 7 | Score: a side with the page's paper beyond it counts less (`t-paper-outside`); 0.12 off for each such side with no depth step (`t-unproven`) | E | a printed rule taken for a side | not run |
| 8 | Score: depth steps down across a side: +0.025, and the side counts as seen (`t-depth`, `t-step-down`) | E, S | white paper on white | not run |
| 9 | Score: rim of many colours (`t-rim`); side ends that run on (`t-runs-on`) | E | outlines pieced from several things | not run |
| 10 | Score: a common paper size +0.02, larger +0.06, off square −0.025 a degree | P | first design | not run |
| 11 | A step in height inside the outline: two things, thrown out (`cliff`) | P | a page and the sheet behind it | 3 |
| 12 | ...unless the steps are a small patch off the middle height (`cliff-patch`) | X | PR 22: a lifted scrap | 0 |
| 13 | ...or all lie in 15% of the outline (`patch`) | X | PR 85: a hand on a book | 1 |
| 14 | ...or lie along one line down the middle (`middle`) | X | PR 85: a book's gutter | 2 |
| 15 | Take the larger: cut short at a line, three sides shared (`cut-short`) | X | PR 22 | not run |
| 16 | Take the larger: a band of print along one side (`band`) | X | a header band | not run |
| 17 | Take the larger: across a band of colour or a spine (`carry`) | X | PR 85: a booklet | not run |
| 18 | Take the larger: a block of print with a margin round it (`print-block`) | X | PR 22 | not run |
| 19 | Take the larger: one panel of a folded sheet (`whole-sheet`) | X | PR 16 | not run |
| 20 | Take the larger: the page goes on past a side (`runs-past`) | X | PR 22 | not run |
| 21 | Take the larger: a leaning outline round the choice (`leaning`) | X | PR 22: crumpled sheets | not run |
| 22 | Take the smaller: a sheet lying on a larger thing (`inner`) | X | PR 85: a note on an envelope | not run |
| 23 | Two searches; the first one's outline stands unless... (three branches) (`prior`) | X | the answer flipping on noise | not run |
| 24 | Confidence = (score − 0.50) / 0.30, accepted at 0.5 | E | first design | – |
| 25 | Each side again in the unrolled sheet, in a narrow band | G | first design | – |
| 26 | ...and up to 16 mm off when the outline is not a rectangle | X | a page that bulges | – |
| 27 | After the fit: not a rectangle ×0.8, not one sheet ×0.4, page runs past a side ×0.4; under 0.5 the outline is dropped and everything near the page is shown (`check-…`) | P | first design, PR 22 | not run |
| 28 | Depth within 4 mm of the outline left out of the fit | S | depth mixes page and table at the rim | – |

**The shape** (`Stacking`, `FoldFit`, `SmoothProfile`, `SheetMesh`)

| # | Rule cluster | Class | Came from | Moved |
|---|---|---|---|---|
| 29 | Tracking believed or not; pose-free; one reading | S | first captures | – |
| 30 | Clipped mean of readings, robust alignment with priors | S | depth noise 2 mm a reading | – |
| 31 | "The page moved": the readings nearest the photo, else one | S | first captures | – |
| 32 | Too near, too far, depth jumped: warnings | S | LiDAR under 25 cm | – |
| 33 | Panels counted by a fit-against-parameters score, noise taken as correlated | E | first design | – |
| 34 | A smooth curve or panels, by the same score | E | curled letters | not run |
| 35 | Points 3.5 sigma off dropped | S | first design | – |
| 36 | A narrow steep end panel is depth falling off a lifted edge | S | PR 28: thirds 5 to 12% too long | not run |
| 37 | Lighter smoothing beside a kink (off) | S | depth rounds a crease | – |
| 38 | One crease direction for the whole sheet | P | first design (a limit, not a rule) | – |
| 39 | Net: strings keep their length | P | the net | – |
| 40 | Net: bending costs, a crease is cheap; freer at the quick pass's creases | P | the net | – |
| 41 | Net: depth pulls, 1.5 mm, robust; ×3 with one reading | E | the net | – |
| 42 | Net: lines of print straight, parallel, columns square | E | the net | – |
| 43 | Net: margins straight | E | the net | – |
| 44 | Net: sides a rectangle; the paper's size when named or plain from the shape | P | the net | – |
| 45 | Net: paper found beyond the outline is taken in; a side moves only past 3 mm | G | curled edges cut off | – |
| 46 | Net: depth within 3 pixels of a lifted rim left out; floors at lifted ends (off) | S | ends read 2 to 5 mm low | – |
| 47 | Net: back to the quick pass where no print is near and depth agrees with it | S | the net following depth's smooth error | – |
| 48 | Net: depth counts 0.4 near print, 0.05 where print has raised the net | S | the same | – |
| 49 | Net: raised where print lines bend as over a ridge depth missed | S | PR 16 | – |
| 50 | Net: raised where two opposite sides bend together | S | PR 28 | – |
| 51 | Net: print and sides together raise at most 12 mm | X | "a larger figure is the print being odd" | – |
| 52 | Net: a string across a crease is the fold's chord (off) | P | paper lost at creases | – |

**Creases and photos, all off** (`CreaseWitness`, `CreaseLayer`, `CuspHeight`, `ParallaxRelief`; the
first three deleted 2026-12-22, see HISTORY)

| # | Rule cluster | Class | Came from |
|---|---|---|---|
| 53 | Five witnesses of a crease; two that disagree change nothing; one alone 10 mm off changes nothing | E | PR 32 |
| 54 | A crease as a set line with sprung flanks | P | PR 32 |
| 55 | Cusps laid over the net; both sides must show one, the same way up | S | PR 39: a 6 mm net cannot hold a notch |
| 56 | Cusp heights only where the photos measured them | S | reading got worse |
| 57 | Some forty knobs of the crease fit | X | tuning on the thirds sheets |
| 58 | Heights from how print shifts between photos | E | parallax |
| 59 | Needs two other photos, 6 mm of motion (12 mm to "measure") | S | a flat sheet given relief |
| 60 | Length cap, strip guard, a refit that grows the sheet refused | P | one line of text drawn a third taller |
| 61 | Floors and reaches of the relief | X | tuning |

**The picture** (`Trim`, `EdgeStraighten`, `Shading`, `SeamLight`, `LinePolish`)

| # | Rule cluster | Class | Came from |
|---|---|---|---|
| 62 | The paper's edge at each station: the step from table to paper | E | trim |
| 63 | A side followed only when most stations see a step and the table is plain | E | trim |
| 64 | Overhang: paper followed up to 35 mm past the outline (ten limits) | X | a curled corner |
| 65 | ...not past a clearly darker step on a flat sheet | X | PR 85: a glossy table |
| 66 | Rim cleaned of part-table pixels (6 mm; 1.5 mm on a grey table) | S | mixed pixels at the edge |
| 67 | Picture made again larger when paper reaches its end | X | a lifted edge |
| 68 | Straight-piece trim (off) | P | wavy outlines |
| 69 | The page squared to a rectangle | P | trim |
| 70 | Snapped to a paper size within 4% (5% for a sheet not flat), sides agreeing | P, S | depth's scale reads 2.5 to 3% large |
| 71 | Trimmed edge moved to the straight side, 2.5 mm at most, fading over 12 mm | P | PR 14 |
| 72 | ...with stations set aside, neighbours held, sides left alone, print as judge | X | PR 54: "a guard beats a gain" |
| 73 | The broad part of the same (off) | X | did not pay |
| 74 | Light per panel as a smooth surface through bare paper | P | shading |
| 75 | What is print, shadow or coloured paper in a cell (six limits) | E | shading |
| 76 | Creases found by the light | G | shading |
| 77 | Seams: a step of 3% (8% with no crease in the model), only across the model's creases | X | ink bleached on zigzag mail |
| 78 | Gains held between 0.6 and 3; soft white | P | shading |
| 79 | Lines of print traced, the picture moved by a small smooth field | E | line polish |
| 80 | Nothing done unless worth it; undone if the lines are no straighter | E | line polish |

**Reports and reading** (glanced at): sheet condition, flat or bent or crumpled
by three tuned limits, recorded and not used (X); the scan-quality rules, "every
limit a first guess" (X); the wrinkle report (E); reading order, columns only on
strong evidence (X); text layout, limits not tuned against the app's reader (X);
the scan-until-good rules, about 150 constants, replayed from recorded scans (X).

### Counts

| Class | Clusters | Share |
|---|---|---|
| G generator | 9 | 10% |
| E evidence | 17 | 20% |
| S sensor-error patch | 19 | 22% |
| P physics or prior | 17 | 20% |
| X special case | 24 | 28% |

(86 clusters: the 80 numbered and six under reports and reading. A cluster with
two letters is counted under the first.)

Two things stand out. The special cases are the largest class, and fifteen of
the twenty-four are in the page finder and the trim. And the sensor patches are
the second largest: nineteen places that each make up for depth or the photo
being wrong, each with its own limits.

### What the ablation says

Only the first four rows of the table were run (84 dev scans, quick pass):

| Switched off | Scans moved | Which kind |
|---|---|---|
| `cliff` (a step inside means two things) | 3 | a folded test sheet, two books |
| `cliff-patch` (PR 22's exemption) | 0 | none |
| `patch` (PR 85) | 1 | the book with a hand on it |
| `middle` (PR 85) | 2 | two open books |

So of the four, three move two scans or fewer, and one moves nothing at all and
can go (after a look at held-out). PR 85's own table says the same of its other
rules: each mended one to three scans and no other number moved. The remaining
23 rows are one command away: `tools/ablate.py --captures DIR --fast`, about
two hours on a busy four-core machine, no model needed.

### The three worst sites

1. **The outline choice in `findPageOutline`** (rows 11 to 24). One function of
   about 1,400 lines. A score is worked out, the best taken, and then thirteen
   rules in a fixed order may each replace the choice with another candidate.
   Eight of them are the same test with different numbers (below).
2. **Paper or table?** The same question is answered apart, with its own
   limits, in at least eleven places: twice in the outline score (0.22 and 0.16
   of the paper's level), `paperInAnyLight` (0.35 to 1.3 of its brightness, tint
   0.12), the patch test (0.6 to 1.3), `sideThePageRunsPast`, the net's
   `PaperLook` (the only one that learns the paper's colour from the page),
   and five in the trim (20 levels, 30 levels, a quarter of the way to the
   table, a tint of 30). The paper-tone audit of 15 December found nine more
   readings of "bare paper" in the light and look code. The glossy-table
   failure of PR 85 was one of these predicates being wrong where another would
   have been right.
3. **Where depth is wrong.** Rows 1, 28, 35, 36, 37, 46 to 51, 55, 56, 59, 70:
   the rim eroded, 4 mm shrunk, 3 pixels left out, an end panel dropped, floors
   at lifted ends, depth counted 0.4 near print and 0.05 where print disagrees,
   the net raised by print, raised by the sides, cusps, a snap allowance of 4 or
   5%. Each is a patch at one symptom of four known errors: depth blurs a crease
   over 5 to 14 mm, mixes paper with table over 3 to 20 mm at an edge that
   stands clear, reads plain office paper 2.5% far, and has smooth error over a
   centimetre. Nothing holds those four as one model.

## 2. Diagnosis: why the design invites rules

**The choice is made by a cascade, not by the score.** The outline score is a
weighted sum of nine terms. The code says four times, in comments, that the
right outline and a wrong one "score within a hundredth" or "a few hundredths"
of each other. So the score does not decide, and what does is a chain of rules
of one form: *among candidates scoring within D of the choice, take one that is
larger (or smaller) if tests T1…Tn pass*. D is 0.03, 0.08, 0.12, 0.14, 0.2 or
0.25 by rule. Each rule was written for a failure, and each is right about that
failure. But a rule only ever fires on the scans it was written for, and the
next failure needs the next rule. PR 85 is the pattern in one pull request:
five rules, each mending one to three scans, "all 60 older dev cases: no number
changed". Each rule is narrow by design: it must not disturb what works, so
it is fenced with limits until it fires on its own scans only, and so it
cannot help with the next kind of failure either.

**The rules are evidence the score lacks.** Seven of the "take the larger"
rules ask the same thing in seven wordings: is what lies between the two
outlines part of the same sheet (its paper, no table, the surface carrying on
with no step)? That is evidence about a *region*. The score only looks at the
rim. Had the score a term for "what is inside is one sheet and what is outside
is not", the whole page would outscore the page cut short at a printed line by
a wide margin, and there would be nothing for a rule to mend. The rules for a
gutter, a hand and a lifted scrap are the same on the other side: "one sheet"
is tested by a veto (ten cells with a 6 mm step) and then three exemptions are
cut out of the veto.

**Choices sit on their limits, so they flip.** With candidates a hundredth
apart and hard limits everywhere, the answer can turn on noise. The code knows:
rule 23 exists because "which one a search takes can turn on noise in the
photo", and `OutlineStabilityTests` pins it. PR 85 showed the same on two
machines: one scan's outline changed on Linux and not on the Mac, from the same
code and the same capture. `tools/ablate.py --jitter 3` counts the dev scans
whose outline moves when the photo is changed by one grey level of noise; it
is written and was not run (unmeasured).

**One question, many answers.** "Is this pixel paper?", "where does the sheet
end?" and "how wrong is depth here?" are each answered again by every stage
that needs them, with other limits (sites 2 and 3 above). The sheet's boundary
alone is placed eight times: the outline, the sides again in the unrolled
sheet, the runs-past check, the net's grown paper, the net's refitted sides,
the trim's stations, the overhang, and the straightened edge.

**Stages cannot revise each other.** Outline, then folds, then net, then trim,
then straighten, then snap. Each takes the one before as given and may nudge it
(the net moves a side past 3 mm; the trim 8 mm out, 12 mm in). The only way
back is one all-or-nothing restart: drop the outline and show everything. The
plainest proof that this costs accuracy is in HISTORY: the lifted ends and the
folds each carry an error that cancels the other's, so neither can be fixed
alone, and the fix had to be built as a pair behind one switch. A single fit
would not have had two errors to cancel.

**Limits have no units and no source.** "0.12 of score", "ten cells", "0.6 of
the strip". They cannot be checked against the world, only against scans, and
nobody can say what a limit should be for a kind of page not yet seen.

**What the held-out audit says: not overfitting.** The Mac session scored the
build of 14 December against main (version 0.8) on both sets:

| | Dev (82) | Held out (49) |
|---|---|---|
| Placement (sim), mm | 1.59 to 1.46 (−8%) | 1.54 to 1.24 (−19%) |
| Worst twentieth (p95), mm | 3.35 to 3.11 | 3.23 to 2.52 |
| No page found | 7 to 3 | 4 to 2 |
| Marked "to check" | 17 to 13 | 12 to 8 |
| Thirds, sim | 1.87 to 1.34 | 1.63 to 0.95 |
| Folded, sim | 1.89 to 1.62 | 1.97 to 1.42 |
| Crumpled, sim | 1.59 to 1.75 | 1.59 to 1.59 |

Held-out gained as much as dev or more. So the rules of the last two days do
carry over to unseen scans *of the kinds already in the sets*, and this study
does not claim they are fitted to dev. (Held-out has little scored text yet, so
reading is not settled either way; a booklet group and handwriting on dev read
a little worse.) The case for generalising rests on four other things:

- **Brittleness.** Verdicts flip between machines and under noise (above).
- **Cost per new kind.** A book lying on a book, a page of charts and a curled
  paperback all failed this week, after the rules for booklets and open books
  went in. Rules carry over within a kind and not across kinds, and the supply
  of kinds does not run out.
- **No help where it is hardest.** Crumpled paper did not improve at all, on
  either set, through some forty pull requests. Rules that pick among
  candidates cannot help when no candidate is right; that needs a better model
  of the surface and of the sensor (3a).
- **Size.** About 26,000 lines and some 1,400 numbers compared against. Each
  new rule must be checked against every older one, and the frozen copies and
  stability tests kept to pin them are growing too.

What is already right, and should be the pattern: the net (an energy with every
term in millimetres), the fold fit (model chosen by fit against parameters, no
threshold on kinds of page), the line polish and the edge straightening's print
check (do it, measure the result, undo it if no better), and the evaluation loop
with its held-out set.

## 3. How to generalise

### (a) One physical model, one objective

The idea: the page is one surface that does not stretch, with a boundary; fit
surface and boundary together to all the evidence at once. Folds, curls,
gutters and crumples are then shapes of one surface, not kinds with their own
code.

How close the code is: closer than it looks. `SheetMesh` *is* this for the
surface: strings that keep their length, a bending cost that lets a crease
through, depth, print lines, margins, the sides and a paper size, all in one
least-squares solve. Rows 39 to 44 are six energy terms, and none is a special
case.

What stops it being the whole answer today:

- The boundary is not a variable. The net is handed an outline and may only
  nudge it. Everything about "which rectangle" is decided before it, by the
  cascade.
- It starts from the quick pass and is pulled back to it (row 47), and bends
  freely only at the quick pass's creases. So it inherits the quick pass's one
  crease direction.
- Photo evidence that disagrees with depth comes in as separate passes that
  raise the net (rows 49 to 51), with caps and give-backs, not as terms.
- Depth's error is a constant 1.5 mm plus the patches of site 3, not a model.
- A 6 mm net cannot hold a notch (row 55).

What history says: be careful. "Synthetic wins are not real wins." Depth does
not show the notch at a fold at all, and no energy creates information that is
not there; the crease work improved placement and cost reading. And the top
problem today is finding the page, which is recognition, not surface fitting.
So (a) is the right direction for the *surface*, to be reached by replacing
patches with terms one at a time, and it is not where to start.

The one piece of (a) worth doing early is the **depth error model**: for each
depth point a variance and a bias from what is known at that point (distance to
a boundary that stands clear and by how much; curvature; angle of incidence;
the sensor's confidence; number of readings). `endReach(drop:)` in the net is
already a sketch of it for one case. Used by the outline's depth terms, the
fold fit and the net, it would replace rows 28, 36, 46, 47 and 48 and the two
"depth counts less here" weights with one function that can be measured against
the printed sheets, whose true shape is known.

### (b) Propose and judge, not classify and branch

This is the recommendation.

*Propose.* Many cheap generators put candidates into one pool. For outlines:
the four-line search that exists (in every direction it now tries), Apple's
document segmentation and foreground mask (tried by the Mac session, below), the inner
and outer of nested outlines, the outline with each side moved to the next
strong line. A generator may be crude and may be wrong; it costs nothing to add
one, because it does not decide.

*Score.* One function gives every candidate one number, from evidence terms:
the rim terms that exist; a region term (inside is one sheet: one paper model,
one continuous surface; outside is not); the fit of a sheet to the depth
inside; a paper size as a soft prior. The seven "take the larger" rules, the
"take the smaller" rule and the three exemptions of the step veto become terms
of it or disappear.

*Judge the result.* Where candidates stay close, flatten the best two or three
and judge the pictures: are the lines of print straight (`LineScore`), is the
unrolled outline a rectangle, how large are the net's residuals and its
stretch, does the reader read it with confidence, is the size a plausible
paper. All of these exist. Processing is in the background and a page may take
many seconds, so two or three flattenings of a doubtful page are affordable.
The same pattern covers strategies for the surface: panels, curve, net, net
with photo relief are candidates, and the judge picks, where today each has an
on/off switch decided once for all pages.

*The margin comes free.* Best score less second best is a number the app can
use: a thin margin is the honest "to check" mark, and the measure of how near a
flip a scan is.

Against classify-first (book, letter, receipt, crumpled): a classifier guesses
before the evidence is in, its mistakes are silent, every class needs its own
path and its own scans, and the next odd thing (a sign on a cone, a coaster)
is in no class. `SheetCondition` shows the cost: tuned on about five sessions,
right about 80% of the time on flat against bent, and nothing uses it. A judge
decides after, on the result, and needs no list of kinds.

Where something like a class is truly needed, it is for the *outcome*, not the
method, and it should be a measured property, not a named kind:

- **Bound or loose**: a step or steep valley down the middle with pages rising
  on both sides. Needed for the outcome "two pages, split at the gutter, read
  left then right".
- **One item or several.**
- **Rectangle or not** (a coaster): decides whether to square the picture.
- **Smooth, creased or crumpled**; **on a table or on an object**; **size**:
  these should not branch the code at all. They are inputs to the score and
  the judge.

#### What the mask trial says (Mac session, 84 dev scans, photos only)

Three proposers were run beside the line search: Apple's document
segmentation ("doc", 0.03 s a frame on the Mac), its foreground instance mask
("fg", 0.10 s), and "depth stands more than 3 mm clear of the table's plane".

- Where the line search finds a page (78 scans), fg agrees with it closely
  (overlap 0.98 at the median, 0.9 or more on 71) and doc nearly as well (0.96;
  0.9 or more on 62).
- Depth-stands-clear is no finder (overlap 0.30): nothing on a flat sheet, and
  hands and curl elsewhere. It is evidence for the score, not a proposer.
- Each proposer has its own way of being wrong. Doc is right on single flat
  things and wrong on every open spread (a broken quad). Fg is right on spreads
  and takes in whatever the document lies on (the box under a sign, a wallet,
  most of a table). The line search misses things with no four clean lines.
- **Where doc and fg agree (overlap 0.9 or more), that region was the page.**
  That alone finds four scans the rules missed or halved: a sign over a box, a
  small folded note, a spiral-bound cover, an opened booklet.
- None of them knows "this is not a document": both masks give a page for a
  round coaster, where the line search rightly gives none. And none separates a
  paperback lying on a hardback.

This is the case for propose-and-judge in one table: three proposers, none
good enough alone, wrong in different ways, and their agreement worth more than
any one of them. No rule cascade can use that; a judge can.

#### The judge's score, concretely

Every candidate region R (a quad from the line search, a mask's outline, a
mask's best-fit quad, the inner or outer of a nested pair) gets one number: a
sum of terms, each a log-odds of "R is the page", so that terms add and a
missing witness adds nothing.

| Term | What it measures | Exists today as |
|---|---|---|
| Edge support | Share of R's boundary lying on photo edges, less where the same paper lies beyond | score rows 6, 7, 9 |
| Depth at the boundary | A step down just outside R (for), a step up (against) | row 8 |
| One surface inside | Steps in height inside R, as a cost by their length and height, with a fold or gutter (steep valley, both flanks rising) costing little | the veto of row 11 and its three exemptions |
| Paper inside, not outside | From one paper model: share of R that is paper or print on paper; share of a ring outside R that is | the "between" tests of rows 15 to 22 |
| Print inside | Lines of print found in R, and whether they stop short of R's boundary (margins) | not used for the outline today |
| Rectangle and size | How near a rectangle R is once unrolled; a common paper size as a mild bonus; a side under 50 mm or an area over the view as a cost | row 10, row 27 |
| Agreement | For each other proposer, its overlap with R | new |
| Fit | Residual of one unstretched sheet fitted to the depth inside R | row 27 |

A candidate's outside is everything not in it, so "paper inside, not outside"
and "one surface inside" are what choose between nested candidates: the note
against the wallet, the page against its printed block, the spread against one
page. Nothing in the table names a kind of document.

**Rejecting the coaster.** The app must be able to answer "no page". With a
score that is simple: no candidate above a floor means none. The coaster's
candidates do badly on three terms at once: it is no rectangle (a circle's
best quad has a quarter of its boundary off any edge), it has no lines of
print inside, and the line search, which proposes nothing, gives the masks'
regions no agreement. A photographed round object with print would still be
kept, and should be: it is then a thing to scan, and "rectangle or not" decides
only whether to square it.

**What this retires in `PageEdges`.** The line search stays as a proposer:
gradients, directions, Hough, tracing, the enumeration of quads and their rim
score (about 700 lines), and the rectified photo and height map (about 350).
What goes is the deciding: the step veto and its exemptions, the eight
take-the-other rules, the two-search rule, the confidence multipliers and
`sideThePageRunsPast` (about 800 to 900 lines of 2,350), with their tests'
frozen copies, and, as the paper model takes over, most of the eleven
paper-or-table predicates in the trim and the net.

**Not known.** The cost on the phone of the two Vision requests on a 12
megapixel still has not been measured (the Mac figures are for one frame);
both can run on a reduced copy. The masks cannot run on Linux, so the capture
must record them (or the loop score them on a Mac only) before dev and
held-out can judge the judge. Book on book stays unsolved by any proposer; it
needs the print term (two blocks of text of equal width either side of a
gutter) or a second sheet's edge found in depth.

### (c) Learned parts, where the task is recognition

Two small learned parts would each remove a cluster of hand limits. Neither is
a neural dewarper.

- **The score's weights.** Today nine weights and some forty limits are set by
  hand. With a true outline marked on each dev capture (four taps; about 120
  captures), every candidate has a label (how well it overlaps the truth), and
  the weights can be fitted by logistic regression: a handful of numbers, easy
  to read, and it says which terms carry nothing. PLAN's open problem 10
  already expects "a small model on numbers already in the summary". This
  needs stage 1 below first, and it is the cheapest learned part there is.
- **Paper or not, per pixel.** One small model (colour and texture near the
  pixel, relative to a paper colour learned from the page's middle, plus height
  above the plane) in place of the eleven predicates of site 2. Training data:
  the marked outlines give inside and outside for every real capture, and
  `Synthetic.swift` can render sheets of known shape on desks and boards with
  exact truth and far more variety than 82 scans, if it is given real table
  textures, shadows, glare and simulated depth errors. It should be checked on
  real held-out scans only: "synthetic wins are not real wins".

Apple's segmentation needs no training and no licence check. It runs only on
Apple systems, so the Linux loop cannot score it; the app already asks Vision
for the outline on the scan screen, so the capture can record that outline and
the flattener can take it as one more proposal.

Standing rules hold: nothing is fitted to the printed test sheets or uses their
layout; marked outlines are geometry of the paper's edge, which is not the
sheets' content, but the test-sheet captures should still be left out of any
training of the paper model, and splits must be by session, with held-out
scans never used.

### (d) Guards against accretion

1. **A rule must have a form.** A change to how pages are found or shaped goes
   in as a generator, an evidence term with a weight, a part of the sensor
   model, or a physical constraint. "If A and B and C then take the other
   candidate" does not go in. If a failure cannot be mended in one of those
   forms, that is a finding about the score, and the score is what changes.
2. **Limits in physical units with a source.** Millimetres, degrees, levels,
   and where the number came from (measured on which sheets, or the sensor's
   known behaviour). A limit in "score" is a weight and belongs to the fit.
3. **The ablation table is kept.** `tools/ablate.py` (in this pull request)
   prints, for each rule, how many dev scans it moves. A new rule comes with
   its row. A rule that moves two scans or fewer needs a synthetic property
   test showing it is general, or it does not go in. Rules that move nothing
   are deleted.
4. **The margin is kept.** `tools/ablate.py --jitter` counts the scans whose
   outline changes under one level of noise. It should go down, and a change
   that raises it is not an improvement whatever its scores say.
5. **Property tests over a wide random family.** Random sheets (size, folds,
   curls, lifted corners, crumple), random backgrounds (plain, grained,
   cluttered, another sheet, a larger thing under it), random print, simulated
   depth errors (blur at creases, mixing at edges, scale). Assert properties,
   not cases: the outline is within 2 mm; it does not change under noise; it
   does not change when the table's colour does. A rule fitted to three scans
   fails here quickly.
6. **Count first-time-right.** The number that measures generality is the
   share of *new* scans that come out right before anyone has looked at them.
   Each new batch should be scored once, before any work, and that figure
   kept, by group. Held-out audits by group on a schedule do the same job for
   the fixed set.
7. **A rule budget.** The page finder's count of branches and bare numbers is
   printed with the ablation table. It should fall with each stage below.

## 4. Recommendation and path

**Do (b), starting with the page finder. Build the depth error model of (a)
second. Fit the weights of (c) third. Do not build a classifier.**

**Stage 0, this pull request.** The instruments: named switches for every rule
and score term of the page search (`PageEdgeOptions.without`, `--without`), the
ablation table and the noise margin (`tools/ablate.py`). Nothing changes by
default.

**Stage 1: the outline by one score.** In `findPageOutline`:

1. One paper model per search (learn the paper's colour as `PaperLook` does;
   one function says how like the page's paper a pixel is). Used by the score
   and, later, by the net and the trim.
2. A region term in the score: what a candidate holds is one sheet (paper or
   print on it, the surface continuous, steps counted as a cost in proportion
   and not as a veto at ten cells), and what lies just outside is not.
3. All candidates in one pool, from all proposers: the four-line search in
   each direction, nested inner outlines, and (recorded with the capture) the
   two Vision masks. Agreement between proposers is a term of the score.
4. The best score wins. The score and its margin over the next different
   candidate go into `flatten.json`; a thin margin marks the page "to check".
5. Rules 12 to 23 are switched off one at a time as the score takes over each
   one's scans, with the ablation table as the test: a rule may go when
   switching it off moves nothing.

What it deletes when done: eight "take the other" rules, three exemptions, the
two-search rule and its tests' reason to exist, and the three multipliers of
row 27 (they become terms): about 600 of the function's 1,400 lines and some
sixty bare limits.

A first test of the idea is built and not yet run: section 5.

Risks. The whole-page and cut-short candidates really are close on rim
evidence, and a region term must tell a printed block from a second sheet from
a coloured band; where colour cannot (a white page on white paper, a band of
another colour) only depth or a learned mask can, and some scans will still be
wrong. The present rules are known to carry over to held-out scans; a new score
must be shown to do at least as well there, by group, before any rule it
replaces is deleted. A weighted sum fitted to 82 scans can overfit as surely
as rules can, which is why the weights are few and guards 3 to 6 come first. Speed: a region
term costs more than a rim term; it is worked out for the few hundred best
candidates only, with a summed-area table.

**Stage 2: one depth error model** (variance and bias per point), measured
against the printed sheets' true shapes, and used by the outline score's depth
terms, the fold fit and the net. It replaces rows 28, 36, 46, 47, 48 and is the
honest form of `--ends-and-folds`.

**Stage 3: judge the result.** Where the outline's margin is thin, or the net
and the quick pass disagree, flatten the candidates and pick by the judge (line
straightness, rectangle, residuals, stretch, reading confidence). The switches
that are off because they help some pages and harm others (photo relief, crease
witnesses, ends and folds) become candidates the judge may pick page by page.
That is the "tool bag", with the picker a judge and not a classifier.

**Stage 4: fit the weights; the paper model learned.** After marked outlines
exist. Then the boundary as a variable of the net, which is the rest of (a).

How we would know it generalises better, in numbers kept from now on:

| Measure | Today | Wanted |
|---|---|---|
| Rules of the page search that move two dev scans or fewer | 3 of the 4 measured; 23 not run | none left that lack a property test |
| Dev scans whose outline changes under one level of noise | unmeasured (tool written) | falling; 0 for flat pages on a plain table |
| Outline error against marked truth (corner distance, mm), dev and held-out, by group | not measured (no truth marked) | held-out no worse than dev |
| New scans right at first sight, by batch | not counted | counted for each batch before any work on it |
| Random synthetic family: outlines within 2 mm | no such test | above 95%, and no property test failing |
| Branches and bare numbers in `findPageOutline` | about 240 and 200 | halved after stage 1 |

## 5. A small proof

*Deleted 2026-12-22 without having been run; git keeps it (see HISTORY).*

Built, not run. `--one-grow-rule` (`PageEdgeOptions.oneGrowRule`, off) switches
off the seven "take the larger" rules (rows 15 to 21) and puts in their place
the one test they share, in 20 lines: a larger candidate that holds the choice,
scores within 0.14 of it, has no step inside, and has the sheet's paper and no
table between the two, is the page. If the claim of section 2 is right, this
moves few scans:

    tools/ablate.py --captures DIR --fast --variants "--one-grow-rule;--without cut-short,band,carry,print-block,whole-sheet,runs-past,leaning"

The second variant is the control (the seven rules off and nothing in their
place). The proof holds if the first moves far fewer scans than the second;
the scans it does move show what a region term must still learn (a band of
another colour is the known one: what lies between is then not paper). Then
`tools/eval_loop.py --variant "--one-grow-rule"` says whether the moved scans
are better or worse. It is a measurement, not a candidate default.

## 6. Running this on a small token budget

The first days spent most of their tokens on a loop that a strong model is
poor value for: run the set, read long logs, try a limit, run again, in
several sessions at once on one four-core machine (which also made every run
three to five times slower).

Worth a strong model:

- Diagnosis of a failure *kind* from a few scans, once, written down.
- Design of a term, a proposer or the sensor model, and its property test.
- Review of a finished change against sections 3(d) and 4.
- Questions of trade-off for the owner.

Not worth one (scripts, CI, or a small model):

- Running the evaluation, the ablation table and the noise margin. They are
  commands. Run them from CI or by hand, one at a time, and hand the model the
  summary table only (`--summary`), never the logs.
- Sweeping limits and fitting weights: a script with a fixed objective.
- Marking true outlines, transcripts, labels: by hand or a small model.
- Docs upkeep, merges, version bumps, formatting.

Habits that save the most:

- One session at a time on the machine, and one change in flight in page
  finding. Parallel sessions multiplied both the build time and the merges.
- Batch failures. Collect a week's new scans, score them once before any
  work (guard 6), then one design session for the batch. A session per
  failing scan is how the rules accrued, and the dearest way to work.
- Build once per change; cache by kit hash as the loop does; never rebuild to
  read a number that a kept result already holds.
- Stage 1 itself is budget-friendly: after it, a new kind of scan is a new
  proposer or a refit of weights by script, not a diagnosis and a rule.

## Reading

Not used to decide anything above; for whoever builds stages 1 and 2.

- Kim, Koo and Cho, "Document dewarping via text-line based optimization",
  Pattern Recognition 2015: the page's shape as the minimiser of one cost on
  its text lines.
- You, Matsushita, Sinha, Bou and Ikeuchi, "Multiview rectification of folded
  documents", TPAMI 2018: a ridge-aware surface for folded paper from several
  photos; the nearest published thing to the crease and parallax work here.
- Perriollat and Bartoli, "A computational model of bounded developable
  surfaces with application to image-based three-dimensional reconstruction",
  2013: a developable surface *with its boundary* as one model.
- Fischler and Bolles, "Random sample consensus", 1981: propose many, verify
  each against the evidence, keep the best.
- Apple Vision: `VNDetectDocumentSegmentationRequest`,
  `VNGenerateForegroundInstanceMaskRequest`.
