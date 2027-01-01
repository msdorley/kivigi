# Fleet dashboard

Kivigi - Phase 8.2 (from design 6.3)

A single ANSSI report describes one machine on one day. The fleet drift
dashboard puts every machine a stick has visited side by side and over time,
and shows what is getting worse, where, and on how many machines. It reads the
same 42 ANSSI findings, along with their NIS2 and ISO/IEC 27001 reading (see
[MULTI-FRAMEWORK.md](MULTI-FRAMEWORK.md)).

---

## How the history builds itself

Every run of `Build-ANSSIData.ps1` writes `REPORTS\report-data.json` as it
always has, and also files a copy in the fleet history:

```
REPORTS\Fleet\
  fleet-manifest.json      one entry per machine: status, first and last scan
  fleet-secret.json        the fleet salt -- keep it with the folder
  machines\<id>\scans\<UTC time>.json
  dashboards\<UTC time>\   each dashboard you build
```

- A machine's id is a salted SHA-256 of its hostname and serial number. The
  same machine always gets the same id in this store, and an unrelated id in
  any other store.
- A stored scan is the report data byte for byte, so its integrity digest
  still checks.
- Filing is best effort. If it fails (a full or read-only stick), the scan
  still completes and prints `[WARN] Fleet history: scan not filed`.
- `-NoFleetArchive` turns filing off for a run, and `-FleetStore` puts the
  history somewhere else.

**One history per customer.** When a report names a customer, its scan is filed
in `REPORTS\Fleet-<customer>` instead of `REPORTS\Fleet`, so a dashboard never
shows one customer the workstations of another.

**Keep `fleet-secret.json` with the folder.** Without it, every machine gets a
new id on its next scan and its history splits in two.

The history holds hostnames and serial numbers, so treat `REPORTS\Fleet` as
you treat the reports themselves.

### Several sticks, one fleet

To merge history from another stick or a shared folder, give `-Import` the
`report-data.json` files or any folder that contains them:

```powershell
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Import E:\REPORTS
```

Filing the same scan twice does nothing. Files that are not report data are
skipped and counted.

## Building the dashboard

Use launcher option **R**. When there are histories for several customers, it
asks which one. Or run:

```powershell
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1                   # last 90 days
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Days 180 -OpenReport
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -AsOf 2026-06-30  # rebuild a past view
```

`-Client "Cabinet Exemple"` reads that customer's history; `-Store` reads any
folder. If one history holds scans of several customers, the run says so.

Each run writes three files:

- `fleet-drift.html`, a single file that loads nothing from the network. Its
  one script is part of the file, and the page refuses to run any other.
- `fleet-drift.pdf`, the same content laid out for A4, printed by Edge or
  Chrome. `-NoPdf` skips it.
- `fleet-drift.json`, the same figures as data.

The page follows the console language, and `-Language fr|en` overrides it. Name,
logo and colour come from `CONFIG\brand.json`, as in the ANSSI report.

### The live view

```powershell
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Client "Cabinet Exemple" -Live -OpenReport
```

Option **R** of the launcher offers it too. While the Kivigi window stays open,
the page updates itself a few seconds after a scan is filed in that history: a
report made on the same PC, or on another one that writes to the same shared
folder. It keeps your ticks and your place, and a panel says what the scan
changed on which workstation. **Q** stops it, and the page then says so.

- It follows the history, not the workstations. A setting changed on a PC
  appears once that PC is scanned again.
- It writes `dashboards\live\fleet-drift.html` and, beside it, `fleet-live.html`:
  a number, a time and nothing else. The page looks at that file every four
  seconds. There is no server, no open port and nothing leaves the folder.
- It has no PDF and no JSON, and does not go with `-Anonymize`, `-Narrate` or
  `-SummaryFile`. Build a normal dashboard for a file to send.

## What is on the page

1. **The overview:** how many workstations are getting worse and which way the
   score goes, one main score with its curve and where the plan would take it,
   the next step, and a tile for each workstation. The ring of a tile has 42
   segments, one for each ANSSI rule, always in the same place, in the colour of
   its state. Up to ten workstations have a tile, the ones to look at first; the
   others are small squares with their score. **Replay the period** shows the
   tiles as they were at each date, with the defects that appeared or were
   corrected.
2. **The action plan:** the corrections by risk, as a list to tick, with a
   column for each workstation (a bar beyond twelve). Beside it, the ANSSI, NIS2
   and ISO 27001 scores to expect, and the workstations that would still have a
   high-risk defect. A button copies the ticked corrections as text, for a
   ticket. Each line says the points it brings alone, and opens on a picture of
   what the defect exposes and what the correction changes.
3. **What the scans reveal:** what no single report shows, each with a small
   drawing made from the scans (see below).
4. **The fleet over time:** the scores, and under each date the defects that
   appeared, those corrected and the workstations counted. Beside it, **Why the
   score moved**: the part of each workstation in the change shown at the top of
   the page, which compares only the workstations seen at both ends.
5. **Workstation by workstation:** score at the start and at the end of the
   period. Search, filter by state, sort, export to CSV, and open a row for its
   defects and changes.
6. **Rule by rule:** each rule on each workstation, with the four states of the
   ANSSI report. The rules in defect come first, by risk, with the number of
   workstations concerned; a box shows the others. A cell opens the workstation.
7. **What got worse over the period:** the defect in plain words, its risk, and
   the two scans between which it appeared on each workstation.
8. **The update for your customer:** a short email written from the same
   figures. Change the text in place, then copy it with its layout into your
   mail program. It is not in the PDF, and nothing is sent from the page.

The ANSSI, NIS2 and ISO 27001 buttons switch the scores, the list of
workstations and the changes. The PDF leads with ANSSI and lists the NIS2 and
ISO 27001 points concerned.

### How the corrections are ranked

The ranking is Kivigi's own: the ANSSI guide gives its rules no order of urgency.

| Risk | What it covers | Rules |
|---|---|---|
| High | A way into the workstation: accounts, passwords, shares, protections, updates | R8, R9, R10, R12, R14, R17, R34, R35 |
| Medium | Makes an attack go further: stolen passwords or disk, elevation, interception | R11, R15, R20, R21, R29, R31 |
| Limited | Traces and organisation | the others |

At equal risk, the defect on the most workstations comes first. Silent
workstations are not counted, because their state today is not known.

### What is estimated, and what is observed

The score to expect is an estimate: each ticked rule is counted as the next scan
can show it once corrected, and everything else stays as it is. For R9, R11, R12,
R15, R17 and R21 one scan cannot show the whole rule: the defect goes, the rule
stays to complete, and the plan says "0 pts". The average is then made
the same way as the score. A NIS2 or ISO 27001 point follows
through the cross-reference: it counts once all its defects are corrected, and not
while one of its rules is, or stays, incomplete. Only a new scan can confirm it.

The signals come from the scans alone, with no AI and nothing sent anywhere:

| Signal | When it appears |
|---|---|
| Defects that open the way to one another | On one workstation, all the links of a chain from Kivigi's own list are in defect: R15 or R12, then R29, then R11; R8 then R9; R21 then R10. It says what is possible, not that it happened |
| Lost at the same time | One rule got worse on two workstations or more, between dates that overlap, and is still worse |
| Back again | A defect was found verified, then came back during the period, and is still there |
| Worse at every scan | Something new at each of the last two scans or more, not corrected since |
| Fell at once | Three rules or more got worse between the same two scans of one workstation |
| A few hold most | At least 60% of the defects on at most 40% of the workstations scanned recently, from five workstations and five defects |
| Needed on most | The same defect on at least three workstations, and half of those scanned recently |
| Waits for evidence | A rule that no workstation shows in full |
| Out of sight | Silent workstations |

A scan gives a date, not the moment of a change: the page says "between" two
dates. A likely cause is marked "To check". Six signals at most are shown, two
of a kind; `fleet-drift.json` has them all, with the scans behind each
(`trace`).

## Reading it

**States.** Each machine is compared with its last scan before the window
starts (or its first scan inside the window, if it is newer):

| State | Meaning |
|---|---|
| Getting worse | At least one new or worsened finding, even if others improved |
| Improving | Findings resolved or eased, nothing worse |
| Stable | Scanned again, nothing changed |
| First scan only | One scan so far: nothing to compare yet |
| Silent | No scan for longer than `-SilentDays` (default 30) |
| Paused / Retired | Set by you; listed, but kept out of every score and count |

**Scores.** The ANSSI score is the share of the observable measures found
verified. The NIS2 and ISO scores are the share of observable controls with no
issue. Measures the probe could not observe, and out-of-scope measures, are
left out of every score. A probe that stops seeing something is a change of
visibility, never drift. A score with nothing observable is shown as a dash,
not 0.

**The highest score.** Beside each score stands the most one scan of the same
workstations could show. Some rules always need proof that is not on a
workstation, so a scan cannot reach 100 %. Kivigi works the figure out from the
rules each scan read: it is not a fixed number, and it is never below the score.

**The change of a score.** It compares the same workstations at both ends of the
period, those with a score on each date. The average of the fleet also moves when
a workstation joins or goes silent, which is not progress. The page says how many
workstations were compared.

**Level.** The overall level is set by thresholds: Critical when 20% or more
of the machines in scope worsened on a severity-3 measure, Action required at
10%, Advisory when any machine is getting worse, and Informational otherwise.

**It is not compliance.** Like the framework section of the ANSSI report, this
page shows technical posture observed on workstations. It says so at the
bottom, and that line should stay in anything sent to a customer.

## Machines that leave the fleet

```powershell
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Machine WS-0142 -SetStatus decommissioned
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Machine 9f2acce1 -SetStatus paused
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Machine WS-0142 -SetStatus active
```

A machine can be identified by its hostname or by an id prefix of 8 or more
characters. A new scan never changes a status you set.

## Sharing it outside the IT team

```powershell
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Anonymize
```

Machines become Machine-A, Machine-B, and so on, and no hostname or machine id
appears in the HTML or the JSON. The mapping back is written beside them as
`anonymization-map.json`. **Do not send that file.**

## The narrative summary (optional, AI)

The dashboard always has a summary written from the numbers. It needs no
network and costs nothing. To add a 200-400 word narrative for a stakeholder
email:

```powershell
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Narrate                  # ceiling USD 1.00
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Narrate -AIBudgetUSD 0.50
```

- **What is sent:** aggregate figures only. That means machine counts per
  state, posture per framework at the start and end of the window, and the
  measures and controls that worsened, with a machine count. No hostname,
  serial or machine id is sent. Before anything leaves the machine, a privacy
  check refuses the prompt if it contains any identifier the fleet knows, an
  IP address, an e-mail address, or a serial-like token. A refused prompt is
  not sent.
- **How the call is made:** through the same AI client as the rest of the
  toolkit, with the same cost ceilings and the same audit record in
  `LOGS\ai-audit.jsonl`.
- **Without a key or network:** the page is written anyway and says why the
  narrative is missing.

**Editing it.** Edit `ai-summary-final.txt` from a run, then build again with
it:

```powershell
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Narrate -SummaryFile .\my-summary.txt
```

The page shows your text and says that it was edited. The model's original
stays in `ai-summary-original.txt`. `-SummaryFile` without `-Narrate` shows
your own text, marked as written by the operator.

## Trying it without a fleet

```powershell
.\TOOLS\New-DemoFleet.ps1 -Count 10 -History 4 -OutputDir C:\Temp\demo-fleet
.\SCRIPTS\Fleet\Invoke-FleetDrift.ps1 -Store C:\Temp\demo-store -Import C:\Temp\demo-fleet -AsOf 2026-07-20 -OpenReport
```

The demo machines are synthetic (`DEMO-` hostnames). Each one plays out a
story: stable, improving, regressing, silent, mixed, or newly imaged and
hardening.

## Not yet

- **Per-day and per-month AI ceilings** for scheduled fleet runs (design
  6.3-R8). Today the per-call ceiling and the client's session ceiling apply.
- **Retention and archiving** of old scans (design 6.3-R15). The history
  grows by about 40 KB per scan (one copy of report-data.json).
