# Brand and naming

Kivigi - Phase 6, Stream 6.4 (6.4-D14)

How the product is named, described and written about. This exists so that the
report a customer receives, the documentation they read, and the repository they
audit all sound like the same product.

---

## 1. The name

**Kivigi** -- one word, capital K, the rest lower case. Said "kee-vee-gee" in
both languages. It echoes *cle* (the USB stick) and *vigie* (the lookout).

| Correct | Wrong |
|---------|-------|
| Kivigi | KiVigi, Ki-Vigi, Kivigi Pro |
| Kivigi | kivigi *(in prose)* |

`kivigi` is the repository and release-artifact name. It is correct in a
URL, a filename, or a command. It is wrong in a sentence.

The name is not translated. In French documentation it stays **Kivigi**.
A test whitelists it as a permitted non-translated string in the locale bundle
rather than silently dropping it, so a genuine untranslated string cannot hide
behind the brand exception.

### Former name

The product was called **FieldOps Pro** up to v0.11.0. The name was dropped
because unrelated software was already sold under it. Released changelog
entries keep the old name; nothing else does.

### Trademark

Apache 2.0 **section 6 grants no trademark rights**. The `NOTICE` file states
this. A fork may use the code; it may not present itself as Kivigi.

---

## 2. What it is, in one line

> A portable Windows diagnostic and ANSSI compliance toolkit that runs from a USB
> stick, with no installation on the machine being examined.

Longer, when there is room:

> Kivigi evaluates a Windows machine against the 42 rules of the ANSSI
> *Guide d'hygiene informatique* and produces a signed, bilingual report that
> distinguishes what was verified from what could not be. It runs air-gapped from
> a USB stick, installs nothing, and works on any hardware.

**Lead with the compliance report.** Diagnostics are the mechanism; the evidence
is the product.

---

## 3. Claims we make, and how they are worded

Everything below is defensible. The wording is deliberate, and loosening it makes
it false.

| Claim | Wording that is accurate |
|-------|--------------------------|
| ANSSI coverage | "Evaluates against the 42 rules of the ANSSI Guide d'hygiene informatique" |
| Portability | "Runs from a USB stick. Nothing is installed on the target machine" |
| Offline | "Every core function works air-gapped" |
| Hardware | "Runs on any Windows PC. Probes that cannot answer degrade rather than guess" |
| Bilingual | "French and English at full parity, enforced by test" |
| Report integrity | "Each report embeds a SHA-256 of its own delivered bytes" |
| AI | "Optional. No feature requires it. It never decides compliance" |

### What we never say

- **"ANSSI certified" or "ANSSI approved."** It is neither. The `NOTICE` file
  disclaims endorsement explicitly. Implying otherwise is a false claim about a
  government agency, and a French enterprise buyer will know it is false
- **"Guarantees compliance."** It evaluates and reports. Compliance is the
  customer's, and depends on rules no endpoint scan can assess
- **"Tamper-proof."** The signature is a correspondence check between a report
  and its content. Someone who regenerates the report regenerates the hash
- **"Anonymous."** The AI audit log uses a **pseudonymous** technician id -- a
  hash, which is stable and therefore linkable
- **"AI-powered diagnostics."** The diagnostics are deterministic. The AI
  narrates

**The discipline behind this table is the product's actual differentiator.** A
toolkit that reports honestly about its own limits is the one an auditor can
use. Overclaiming in the marketing undermines the exact quality the software was
built to have.

---

## 4. Vocabulary

| Use | Not |
|-----|-----|
| technician | user, operator |
| the machine, the target machine | the endpoint, the asset |
| finding | issue, problem |
| verified / partially verified / out of scope | pass / warn / fail |
| report | output, results |
| playbook | runbook, SOP |
| stick | drive, key, dongle |

The status vocabulary matters most. `cv` / `pv` / `hp` are **not** a traffic
light, and describing them as pass/warn/fail collapses the distinction the whole
product exists to preserve.

### French

French documentation and reports use the ANSSI guide's own terminology:
*conforme verifie*, *partiellement verifie*, *hors perimetre*. Where the guide has
a term, we use the guide's term rather than a better-sounding synonym -- an
auditor reading the report should recognise the vocabulary from the guide they
already know.

---

## 5. Voice

**Precise, plain, and unafraid of a limitation.**

Write for a competent technician who is short of time. State what a thing does,
what it does not do, and what happens when it fails. Explain the reasoning behind
a decision that would otherwise look arbitrary.

Do not use: *seamless, robust, powerful, cutting-edge, revolutionary,
enterprise-grade, best-in-class, leverage, unlock, empower*.

Prefer a concrete fact to an adjective:

> Not: "Robust hardware compatibility"
> But: "Runs on any Windows PC. Where a probe cannot answer -- no TPM, no
> BitLocker, a VM with no SMART data -- the affected rule reports as partially
> verified rather than failing or reporting a false pass."

The second is longer and does more work. It tells the reader what actually
happens, which is what they wanted to know.

---

## 6. Visual identity

Sections 1 to 5 describe how the product sounds. This section describes how it
looks, and exists because the absence of it let `brandColor` sit in
`CONFIG/technician.template.json` as a purple that nothing renders and that
contradicts the navy the report template has used since before v0.6.0.

### The reasoning

Security tooling converges on one visual language: shields, padlocks, dark
dashboards, neon cyan, traffic lights. That vocabulary says **defence** -- a
perimeter, an adversary, a threat.

This product defends nothing. It **measures and reports**. Its visual lineage is
the scientific instrument, the calibration certificate and the survey map, not
the fortress. That is not a stylistic preference; it is the same distinction the
status vocabulary makes, carried into the page.

### The mark

A K in white on a square in the seal colour. The two arms of the letter open
like a field of view, and the point between them is what is being looked at:
*vigie*, the lookout in the name. Two strokes and a point, no gradient and no
detail that disappears: it reads at 16 px in a running head and prints in black
and white.

It lives in `CONFIG/brand.json` (`markSvg`). `{size}`, `{seal}` and `{on}` are
replaced when the report is rendered. `{on}` is the colour that reads on the
seal: white, or ink when a customer's colour is too light for white text. On the
cover panel the two are swapped, so the mark stays visible on its own colour.

### Palette

| Token | Value | Use |
|-------|-------|-----|
| Ink | `#111B2B` | Headings and body |
| Paper | `#FFFFFF`, `#F3F6FB` | Page, and the light band of tables and notes |
| Seal | `#17365D` | The single brand colour: mark, cover, banners, table heads |
| Ecart | `#C0272D` | State only. A defect that was observed |
| A completer | `#8F5600`, `#A86400` as a fill | State only. Something missing, or to check elsewhere |
| Verifiee | `#137547` | State only. Read directly on the workstation |
| Hors perimetre | `#56647A` | State only. The absence of a judgement |
| Terminal | `#0D1C33` | A command to copy, and nothing else |

The tones of the banners, the light blue on them and the blue of links and
labels are computed from the seal (`Get-BrandTones`). A customer changes one
value in `CONFIG/brand.json`; a test checks that text keeps a contrast of 4.5
on every tone. A brand colour too light for white text stays flat, with ink.

**The rule that structures everything: the brand colour never touches a
verdict, and a state colour is never decoration.** The seal used to be a dark
red, next to a red that meant "defect": a reader could not tell identity from
alarm. It is navy for that reason. Two things carry a colour of their own: a
caution sits on a cream strip, and a command sits on a dark block, blue label
when it only reads, orange when it changes the workstation.

**Four states, not a traffic light.** `pv` in the data covers two opposite
situations: a guest account left enabled, and a network diagram nobody can read
from a workstation. The page separates them, on the finding class: *ecart* or
*a completer*. The four figures add up to 42 and appear in the same order on
the cover, in the summary and in the overview.

### Typography

| Face | Licence | Use |
|------|---------|-----|
| Inter 400, 500, 600 | SIL OFL | Everything a reader reads |
| JetBrains Mono 400, 700 | SIL OFL | What a machine reads: commands, file names; 700 for the findings fingerprint |

One family, three weights, sentence case. No tracked capitals, and no italic:
a weight that is not embedded is drawn by the browser, and it shows.

**Both must be embedded in the report, never linked.** The product claims
every core function works air-gapped; a report that fetches a stylesheet from a
CDN breaks that claim the first time it is opened on an isolated machine. OFL
permits embedding. This is a build step in `RELEASE.md`, not a `<link>`.

### The report fingerprint

Every report carries a SHA-256 of its own findings, in full, with the first
eight characters in the seal colour. Those eight are what both signatories copy
by hand: that is the use of the fingerprint.

The hash is never drawn. A pattern derived from it used to sit beside it, and
readers took it for a second logo. A report has one mark, and it is Kivigi's or
the customer's.

What is drawn on the attestation page is what the fingerprint stands for: a seal
with one segment for each of the 42 rules, in the order of the guide and the
colour of its state, a wider gap between two modules, and the mark in the middle.
The fine lines are the same on every report. The seal claims nothing: no word such
as "certified", nothing that looks like a code to scan. The panel uses flat colours
and opaque strokes only, because Acrobat has left out pictures laid on a gradient
or on a transparent frame.

The other drawings are the ring of the 42 rules, which is a
chart, the open angle of the mark on the cover, and the icons described below.

### Cards and icons

A finding is a card, in the report and in the command guide: a navy head with
the icon of the rule, who and how long, the workstation before and after, then
numbered steps. The number of a step has the colour of its command: blue to
inspect, orange to apply, green to check, grey to go back.

An icon names one concrete thing on that card: an account, a shared folder, a
disk. It never stands for the product and never carries a verdict alone; the
word is always beside it. All icons come from Lucide, one line width per size,
and live in `CONFIG/command-cards.json`. The cover of the guide carries the one
large drawing: a screen, the three kinds of command, and a tick on a shield. It is
the only shield that is not the icon of a rule.

The fleet dashboard uses the same seal colour, type and four states, on white
cards over a pale blue ground. One panel only has the seal colour, the next
step. The ring of 42 segments, one for each rule, stands for a workstation: each
segment keeps its place, so two workstations compare at a glance. Each state keeps its sign (a cross,
a dash, a dot, an empty cell), so the grid reads without colour. Flat opaque
colours only: Acrobat can drop what a gradient or a transparency touches.

### Commands

One paragraph per line, and nothing inside it but text. A reader breaks the line
between two pieces of a PDF: a block of preformatted text is one piece, and five
lines are copied as one; a coloured word is a piece of its own, and one line is
copied as nine. So a printed command has one colour, light blue to inspect
(`#CFE6FF`) and light amber to apply (`#FFE3BD`), and the colours of PowerShell
exist on screen only. The findings fingerprint follows the same rule: one text,
with a line drawn under the eight characters the signatories copy. Undo commands are light grey. Every command is
also in a text file next to the report, with plain quotes and ordinary spaces. Each line
but the last also ends with `;`, `|`, `{` or a comma, so that a paste that loses
its line breaks still means the same thing. The HTML version has a copy button
on every command.

### What we never do

- No shield, padlock or circuit board as the mark of the product. On a card,
  a padlock means that something is locked, and nothing more
- No traffic-light palette on status
- No stock photography
- No gradient on a verdict
- No colour as the only signal: every status carries a word as well as a colour,
  because the report is printed in black and white more often than it is not

### The line

> Ce qui a ete verifie, et ce qui ne l'a pas ete.

One sentence, no adjectives, in the voice section 5 requires. It is the product.

---

## 7. In the interface

- Console output is ASCII: `[OK]`, `[WARN]`, `[FAIL]`, `[INFO]`. No emoji, no box
  drawing, no colour as the only signal -- WinPE and redirected output are both
  real environments
- Every user-visible string comes from the locale bundle. A hardcoded English
  string is a test failure
- Errors say what failed, why, and what to do next. "An error occurred" is not an
  error message

---

## 8. Documentation conventions

- Second person for instructions: "Run the self-test", not "The user should run"
- Present tense: "The report embeds a SHA-256", not "will embed"
- Commands in fenced blocks with the language tagged
- `--` rather than an em dash in any file under `SCRIPTS\`; audit A1 fails on
  non-ASCII source
- Cross-references by path (`DOCS/INSTALL.md`), not by phrases like "see above"

---

## Related

- `NOTICE` -- attribution, trademark reservation, ANSSI non-endorsement
- `DOCS/USING.md` -- the vocabulary in use
- `VERSIONING.md` -- how releases are numbered
