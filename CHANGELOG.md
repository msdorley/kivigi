# Changelog

All notable changes to Kivigi are recorded here. The product was called
FieldOps Pro up to v0.11.0, and entries up to that version keep the names they
shipped with.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
as qualified in `VERSIONING.md`.

Entries are reconstructed from merged pull requests. Where a change corrects an
earlier defect, the defect is described rather than elided -- a changelog that
only lists additions is a marketing document.

---

## [Unreleased]

### Added

- **The launcher opens a window.** Its home page shows this PC, its customer, its
  past scans and one next step, chosen by six written rules. Every tool of the
  menu opens from it, and the engines, verdicts, scores and reports do not
  change. Customers are picked from a list or created on purpose, so a stray key
  no longer becomes a customer. French and English, offline, nothing to install.
  The step Prove opens today's tools for now.
- **The window suggests the customer of a new PC** from its domain, its Microsoft
  Entra organisation or the organisation registered in Windows, and says which.
  It never chooses by itself: a wrong customer would mix two histories.
- **The window shows this PC and what is connected to it, live.** Processor,
  memory, internal disks, USB sticks and external drives, screens, printers and
  network drives. A drive plugged in or taken out shows within a few seconds, and
  free space and free memory follow. Drives carry the name and letter Explorer gives them. Every
  drive with a letter is shown, including a pool of disks, a mounted disk file and
  a volume whose disk Windows does not name. What Windows does not answer says
  "not read".
- **When the encryption of a drive is not known, the window says why**: no administrator
  rights, no answer from Windows, a drive BitLocker does not list, or a dynamic disk,
  which BitLocker cannot protect. A suspended BitLocker is no longer called "not
  encrypted".
- **The window says what to do on this PC, in one ordered list.** Defects, disks and
  changes stand together, each with its reason and a button to the right place. The
  order follows written rules, with no score behind it. Defects that add up are said
  together, such as a USB stick plugged in on a PC that lets a stick start a program.
  It says what the last scan has new or corrected, and, from three scans that agree,
  when a disk would be full: an estimate, and labelled as one.
- **Free space is judged by gigabytes as well as by percentage**, and more strictly on
  the Windows disk. The message names another disk with room, and says when that one
  is not encrypted.
- **Each scan records the same hardware**, beside the scan in `REPORTS`. It changes
  no verdict and no score, and stays out of the reports, their anonymised version
  and the dashboards. No serial number of a drive is read.
- **The home page opens on a drawing of this PC**: a laptop or a desktop, opened
  over its processor, memory and disk, with the drives plugged into it, each with
  its name, its free space and its encryption. Kivigi's own drive stands on the
  left and the last one plugged in on the right. The drawing illustrates; every
  word and figure beside it was read on the PC. The details are below it, with the
  42 rules by theme and the defects by name.
- **The page Correct shows one defect at a time**, the PC as the scan found it and
  as it will be once corrected, with what the scan read, the tool that corrects
  it, how long it takes, who does it and what will prove it. Left and right go
  from one defect to the next.
- **The window follows the scan**: its five steps, the time so far, then how it
  ended, with the log when it failed or was closed. The console of a scan stays
  minimised, and the one the window was started from is given back.
- **The scan has its own screen.** While it runs, Diagnose shows which tool is
  reading, and what each one wrote once it is done. The 42 rules then stand as 42
  blocks, by chapter: no verdict is shown before it is given. A block opens its
  rule, with what the scan found, in the language of the window, and the verdict
  of the scan before. The panel says what comes first, what changed and what was
  not read. A scan can be stopped from the window, which asks first. When a scan
  fails or is stopped, the last complete result stays, with its date.
- **If one part of the window cannot be drawn, the rest still is.** The window says so
  in plain words, and writes the technical detail to `LOGS\window.log`. Its tests run
  with American and French number formats.
- **The window says who corrects what.** It sends a defect to AutoFix only when
  AutoFix has a correction that ends it, and to its card in the command guide
  otherwise. A test proves each correction on the code that judges the rules.
- **The black menu stays**, and opens by itself where a window cannot: in WinPE,
  or where a company policy limits PowerShell. `-Console` asks for it, and
  `-Tool <key>` runs one tool of the menu and ends.
- **Undo for AutoFix** (launcher key **U**, `Invoke-AutoFixUndo.ps1`). Before
  each change, AutoFix and AutoFix Plan record the previous state of that PC in
  `REPORTS\Undo`, including "the setting did not exist". Undo puts it back and
  reads the PC again to confirm. It refuses when the record is missing, damaged
  or from another PC, and leaves alone a setting changed since. A fix whose
  previous state cannot be recorded is not applied.
- **The highest score a scan can show stands beside each score**, for ANSSI,
  NIS2 and ISO 27001: on the fleet dashboard, its PDF, the curve, the estimate
  and the message for the customer. Some rules need proof that is not on a
  workstation, so even a perfect one never reached 100 %, and nothing said so.
  The figure is worked out from the rules each scan read. The scores
  themselves do not change.
- **The ANSSI report says how many rules its diagnostic could verify at most**,
  and how many NIS2 and ISO 27001 points it could show with nothing found.

### Changed

- AutoFix shows its fixes in the language of the console. Its points are named for
  what they are, its own weights and not the ANSSI score.
- AutoFix names the fixes that cannot be undone before you confirm. It no longer
  calls all the SAFE fixes "fully reversible", which was not true of eight of them.

### Fixed

- On Windows PowerShell, AutoFix showed all its fixes under an empty "[]" and its
  menu "by domain" offered one nameless domain that held them all.
- A text with a count of zero showed its raw form, such as
  `{count} {count|defect|defects}`.
- Where a company policy limits PowerShell, the launcher filled the screen with
  red errors and lost its French texts.
- A long model or processor name pushed the right border of the menu's header out
  of line.
- **The fleet dashboard shows days on the technician's own clock.** They were
  those of UTC: in France, `-AsOf 2026-07-20` read "19 July", and a page made
  just after midnight was dated the day before. Scans, the replay, the exported
  list and the message follow. The data keeps UTC.
- `-AsOf` with a date alone now covers that whole day, scans included.
- The message for the customer said "estimés, une fois corrigé" under the
  expected score; it now says "score estimé après ces corrections".
- The dashboard now says that the message for the customer is left out of the PDF
  on purpose.
- **The AutoFix rollback script did not restore the PC.** It wrote the same
  standard values on every PC, whatever was there before. It is replaced by the
  record above. Do not rely on `Rollback_*.ps1` files AutoFix wrote earlier;
  the rollback script of Snapshot and Diff is another tool and does not change.
- Two fixes, script block logging (SEC-005) and memory integrity (SEC-012),
  emptied their registry key when it already existed, which erased the other
  settings in it. They now change their own value only.
- AutoFix Plan never detected an active guest account (SEC-001) or missing logon
  auditing (SEC-017): the probes those rules need were not loaded.
- **Q** in AutoFix Plan went on to the next fix instead of stopping.

## [0.17.0] - 2027-01-01

MINOR release: a redesigned fleet dashboard that says what to do first, one
history per customer, a live view, and a score change that compares the same
workstations. v0.16.0 was prepared but never published; this release includes
it. One verdict of the ANSSI report changes: R10, in French (see Fixed).

### Changed

- **The fleet dashboard is redesigned.** It opens with the answer in one
  sentence, the ANSSI score with its curve and where the plan would take it,
  the next step, and a tile for each workstation with a ring of its 42 ANSSI
  rules. NIS2 and ISO 27001 stand beside ANSSI. It follows
  `CONFIG\brand.json`, and fits phones, desks and wide screens.
- What to correct first is a grid of corrections by workstation, ranked by risk
  and worded as actions ("Repair Windows Update") with the rule number beside
  them. The ranking is Kivigi's, not ANSSI's, and the page says so.
- The rest of the page is in plain words: under the curve, the defects that
  appeared and were corrected at each date, and beside it the part of each
  workstation in the change of the score; what got worse is named by the
  defect, with its risk and the scans between which it appeared; the rule grid
  starts with the rules in defect and counts them.
- It can be used, not only read: search, filter by state, sort, open a
  workstation, switch between ANSSI, NIS2 and ISO 27001, export to CSV. The one
  script is inside the file and pinned by its fingerprint; nothing is loaded
  from the network.
- The report renderer and the dashboard share their brand, font and PDF code
  (`SCRIPTS\Compliance\Kivigi-ReportKit.ps1`).

### Added

- A PDF of the dashboard at each run (`fleet-drift.pdf`; `-NoPdf` skips it).
- `Invoke-FleetDrift.ps1 -Client` reads one customer's history, and launcher key
  R asks which customer when there are several. Key R used to read the shared
  history only, so the scans filed under a customer's name were missing from it.
- The fleet dashboard draws conclusions, from the scans alone:
  - an action plan to tick, with the ANSSI, NIS2 and ISO 27001 scores to expect
    and the workstations that would still have a high-risk defect, marked as an
    estimate that counts only what the next scan can show as verified, and a
    button to copy it as text;
  - signals that no single report shows: a rule lost on several workstations at
    the same time, a defect that came back, a workstation that gets worse at
    every scan, a few workstations with most of the defects, a
    defect shared by most, rules no scan can settle;
  - defects that open the way to one another on one workstation, as a
    hypothesis;
  - what the score is made of: verified, to complete, in defect;
  - an update for the customer, laid out as an email, ready to edit and to copy
    with its layout.
- Each correction of the action plan says the points it brings alone, and opens
  on a picture of what the defect exposes and what the correction changes, with
  who, how long, restart and undo. The first ones are in the PDF.
- The fleet can be replayed on the page, scan after scan, up to today.
- `Invoke-FleetDrift.ps1 -Live`, also offered by launcher option R: one page that
  updates itself when a scan is filed, and shows what that scan changed. It uses
  two local files, with no server and no open port, and does not watch the
  workstations.
- `fleet-drift.json` (schema 1.2) gains the priorities, `outlook`, `signals`, and
  for each workstation its defects, its changes, its scores at each scan and the
  state of each rule.

### Fixed

- In a French report, a compliant password policy (R10) was read as a defect,
  because its sentence contains the word for "failures". Reports made with
  earlier versions may show it; a new scan corrects it. The verdict is now stated
  by the rule itself, as it is for R15, R20 and R32.
- The change of the fleet scores compared two averages over different
  workstations. A weak workstation going silent looked like progress. The
  change now compares the same workstations and says how many.
- An empty fleet, or one with no recent scan, no longer reads as a fleet with
  nothing to correct.
- The dashboard could mix French and English, and show a bare `{days}`, in a
  PowerShell window opened before an update: the window kept the old texts in
  memory. The texts are now read again at each run. If the files themselves do
  not match the program, the whole page is in English and the console says so.
- The demonstration fleet showed results that no real scan gives: R4 or R19 in
  defect, R9 or R12 verified. It now says of each rule only what the report can
  say, so its scores are lower.

## [0.15.0] - 2027-01-01

MINOR release: a command guide with every report, an anonymised version to
share, and proxy passwords kept out of what the tool writes. The number 0.14.0
was used during development and never released: its changes are listed here.

### Security

- **Earlier versions could print a proxy password.** When the proxy setting of
  Windows contained an account and a password (`http://user:password@proxy`),
  rule R22 of the ANSSI report printed them, and the Network Repair log and
  report stored them. They are now removed when the setting is read. Files
  written by an earlier version keep what they contain: see the release notes.
- The ANSSI report no longer prints IP or MAC addresses, nor the server and
  tunnel address of a VPN.

### Behaviour changes

- R32 can go from "to complete" to verified on an unchanged machine. A connected
  GlobalProtect tunnel was reported as installed but inactive, because its
  network adapter says "Up" where Windows VPN connections say "Connected".

### Added

- A command guide next to every report, as PDF and HTML
  (`<report>-guide.pdf`, `<report>-guide.html`). One card for each correction:
  who, how long, whether to restart, a picture of the workstation before and
  after, then the steps in order: inspect, apply, check, go back. The HTML has a
  copy button on every command and a box to tick, which the browser remembers.
- How to go back. Every correction says whether it can be undone, and gives the
  command where one exists. The undo commands are in the report, in the guide and
  in the text file.
- An anonymised version of the ANSSI report, to share (`-Anonymize`, or the
  question asked by key `H`). The names of the workstation, domain, organisation,
  people, shared folders, VPN connections, servers and devices are replaced by
  labels or removed; the findings and their fingerprint do not change. The
  finished document is searched for every original name, and nothing is written
  if one remains. It says itself what can still be recognised.
- The cover of the full version shows the domain and the Microsoft Entra ID
  organisation of a joined workstation.
- "The path of correction" in the summary: the first corrections, in order, with
  the time they take.

### Changed

- The findings fingerprint has a panel of its own on the attestation page: a seal
  with one segment for each of the 42 rules in the colour of its state, the eight
  characters to copy in large type, and the full value below, still copied in one
  piece.
- The findings of the report use the same cards as the guide. A defect has a
  sheet of its own, so a report with many defects has more pages.
- The text file of commands uses straight quotes and ordinary spaces, which code
  editors no longer frame as suspicious characters. It is a fallback now: the
  guide is the file to work from.
- The console of the ANSSI report shows the same four figures as the report
  (defects, to complete, verified, out of scope), and the path of the guide.
- Report data built by an earlier version has to be built again before an
  anonymised version can be made from it.

### Fixed

- A finding with neither a command nor a check was measured too short, and its page
  could run onto an extra sheet of the PDF.
- After an update, a PowerShell window left open kept the texts it had loaded
  and showed new lines in English on a French workstation. The texts are read
  again when their file changes.
- With a relative `-DataFile`, the renderer left out the evolution since the
  previous report.

## [0.13.0] - 2026-12-30

MINOR release: the engines read any Windows language, and the ANSSI report is
one launcher key, rewritten for the technician who has to act on it. Verdicts can change on an unchanged machine: see "Behaviour
changes" below.

### Added

- **ANSSI report in one step.** Launcher key `H`, or
  `Invoke-ANSSIReport.ps1`: reuses recent results, runs the missing
  collections, evaluates the 42 rules and writes the HTML and PDF report, with
  one history folder per customer. It took three collections and two scripts,
  and the launcher had no entry for it.
- Windows support dates (`CONFIG/windows-lifecycle.json`). SecurityScan reports
  whether the installed version still receives fixes, and R35 uses it.
- SecurityScan reads shared folders, obsolete protocols (TLS 1.0/1.1, LLMNR,
  NetBIOS, NTLMv1), device management and third-party antivirus.
- PDF through Google Chrome, or a browser carried on the stick
  (`KIVIGI_PDF_BROWSER`), when Edge is missing.
- Measures a technician can carry out: who, how long, the PowerShell commands,
  the precaution to take and how to check the result. The action plan links each
  task to its finding.
- The report names what it found: the shares open to everyone and their rights,
  the drivers that are out of date.
- Commands on dark blocks: "Inspect" only reads, "Apply" changes the workstation.
  The HTML version shows them in PowerShell's colours with a copy button on each
  one. The PDF stores each line as a single piece of text, so that a copy keeps
  the lines as printed. A text file next to the report holds them all.
- The findings fingerprint stands on the signature page in bold beside the mark,
  and is copied in one piece.
- The pages were read one by one in both languages: no table leaves a single row
  overleaf, a group cut by a page says that it goes on, nothing crosses the text
  of the cover, and the HTML version fits a phone. English names the month and
  curves its quotes.
- A report design with a full-page cover, a banner for each section, a ring
  chart of the 42 rules and findings framed in the colour of their state. Every
  tone is computed from the one colour of `CONFIG/brand.json`.
- `{count|singular|plural}` in the language bundles, so that sentences agree
  with their number.
- Issue forms and a pull request template, which `CONTRIBUTING.md` already
  referred to.

### Changed

- The test workflow uses current GitHub actions pinned to exact commits, and no
  longer leaves a token in the checkout.
- `SECURITY.md` and `CONTRIBUTING.md` described an older state: per-script
  versions, no automated tests, scripts saved with a BOM. They now match the
  code.
- The French of the report is rewritten in the words French administrators use,
  with French punctuation. Default marking is "Diffusion limitée": "Diffusion
  restreinte" is a regulated State marking.
- New report design: one typeface family, one brand colour that no longer looks
  like the colour of a defect, a new mark, and fewer pages. The brand
  colour, the fonts and the mark are described in `BRAND.md`.
- The report separates an observed defect from a rule that remains to be
  completed. Both used to read "partial". The four figures (defects, to
  complete, verified, out of scope) add up to 42 and are the same on the cover,
  in the summary and in the overview. The data file and the verdicts keep their
  three states.
- The summary is always one page, the contents page says where each reader
  starts, the action plan is a table, and the conclusion ends on the next steps.
- In the NIS2 and ISO/IEC 27001 tables, only an observed defect is a defect. A
  gap reads "to complete", as in the ANSSI pages.
- The public contact address is `contact@stackfaro.com` in every document.

### Fixed

- On a French Windows, SecurityScan, PCHealth and AutoFix looked for
  `Administrators`, `Guest` and English command output, and found nothing. They
  now use identifiers that Windows does not translate.
- The verification command printed in the report could never succeed: it hashed
  the file with its own hash inside. The new one answers True, or False once the
  file has changed.
- Commands copied from the PDF can lose their line breaks, and a block of five
  became one line that PowerShell refused. Every block now runs the same with or
  without its line breaks, and no line is long enough for the page to cut it.
- The report separates the commands that only read ("Inspect") from those that
  change the workstation ("Apply"). They were mixed in one block.
- The commands for R9 name the shares found by the scan and ask for the group.
  They used to carry placeholders, and removed access for everyone even when the
  new group had not been granted it.
- Commands that ask for a share, a target, a rule or an account stop with one
  sentence when it does not exist or the answer is empty, before any change. They
  used to print PowerShell errors.
- A report on a fictional machine says so on the cover, in the footer and above
  every command.
- The measure for R36 asked for a larger Security log and left out PowerShell
  script logging, which the finding named. It now gives the commands for both.
- When Windows did not return the SMBv1 state, the check vanished and R21 could
  not say so. It now reads the optional feature, or says that SMBv1 is unread.
- A registered work account read as a joined machine (R7, R16).
- Rules with nothing left to do were counted as findings.
- A check that could not run is `Undetermined`, not a pass or a gap.
- R35 read "verified" without knowing whether Windows was still supported. R16
  read "verified" for any directory join, managed or not. R9, R12, R21 and R29
  now report a defect when the control is off.
- SecurityScan failed on settings that a PC never had set, which is the usual
  case. Removable storage read "Cannot query"; LSA protection, AutoRun and
  AlwaysInstallElevated left the report without a word. AutoFix, for the same
  reason, never offered some of its fixes. Affects R11 and R15.
- Password complexity was asked for under a name that Windows does not know, so
  it read "Unknown" everywhere (R10).
- Azure AD Join listed the enrolment entries Windows creates on every machine
  as existing management.
- The most urgent findings are ranked by severity, defects first.
- The PDF step failed on paths with a space, waited without limit, and took any
  file on disk for a finished PDF. Section titles no longer stay alone at the
  foot of a page.
- `Invoke-ANSSIDiagnostic-POC.ps1` without `-DataFile` rendered the sample
  silently. It now uses this machine's data, or says that it is the sample.
- Demo reports named the sample's source files instead of their own machine's.
- `DOCS/USING.md` said key `9` builds the compliance report. Key `9` is the
  snapshot comparison.

### Behaviour changes

- Verdicts can change on an unchanged machine, and the first comparison with an
  older report shows those differences. R16 and R35 can go from verified to
  partial. R9, R12, R21 and R29 can go from a gap to a defect. Any rule whose
  check could not run is now "not read" instead of a gap. On a French Windows,
  rules that read as unknown can now have an answer.

## [0.12.0] - 2026-12-23

MINOR release: the product is renamed. No diagnostic, rule or verdict changes.

### Breaking changes

- **FieldOps Pro is now Kivigi.** Unrelated software was already sold under the
  old name. Scripts and modules follow: `FieldOps-Launcher.ps1` is
  `Kivigi-Launcher.ps1`, `Invoke-FieldOps.ps1` is `Invoke-Kivigi.ps1`, and
  every `FieldOps-*` module is `Kivigi-*`.
- Environment variables start with `KIVIGI_` instead of `FIELDOPS_`.
- The link protocol is `kivigi://`. Unregister the old one with the old
  `Register-FieldOpsProtocol.ps1 -Unregister`, then register the new one.
- The optional configuration files `FieldOps.config.json` and `fieldops.json`
  are read as `Kivigi.config.json` and `kivigi.json`. `technician.json` is
  unchanged.
- The AI key in Windows Credential Manager is read from the target
  `Kivigi:Anthropic`. Store it again under that name.
- ANSSI report ids start with `KVG-` instead of `FOPS-`, and master reports are
  named `Kivigi_Master_*`. Incident and fleet reports no longer pick up master
  reports made under the old name. The ANSSI fleet history is still read.

Extract this version into an empty folder, not over an older stick, then copy
`technician.json`, `brand.json` and `REPORTS\Fleet` across. In a copied
`brand.json`, change `productName` if it still says FieldOps Pro.

## [0.11.0] - 2026-12-17

MINOR release: a premium pass on the ANSSI report after the first
real-machine run, and two new SecurityScan probes. New options:
`-FleetStore` and `-NoFileProtection` on Invoke-ANSSIDiagnostic-POC.
Reports built from data collected by an older SecurityScan still read R10
and R15 as blind spots; re-collect to clear them.

### Added

- **Verdict on the summary page.** One sentence, derived from the finding
  classes and never a score: "diagnostic to be completed" when rules could
  not be read for lack of administrator rights, "confirmed gaps to correct"
  when a non-compliant rule was observed, otherwise "no confirmed gap".
- **Evolution since the previous diagnostic.** The renderer reads the scan
  history that Build-ANSSIData already files (REPORTS\Fleet, or
  -FleetStore) and lists, rule by rule, what was resolved, improved,
  regressed or newly found since this machine's last diagnostic. Read only.
- **Shared actions counted once.** Rules blinded by the same missing
  administrator rights are lifted by one re-run; the plan and the urgent
  table now say "see R5" for the others, and the effort total no longer
  counts that re-run three times.
- **R10 password policy probe.** SecurityScan reads the local account
  policy through NetUserModalsGet (no elevation, no translated `net accounts`
  output to parse) and, when elevated, the complexity requirement through
  secedit. R10 is compliant at 12 characters with complexity and a lockout;
  below that it is a defect with its measure. Unread complexity joins the
  "re-run as administrator" group. Entra-joined machines get a note that the
  rules cover local accounts only.
- **R15 removable media probe.** SecurityScan reads the removable storage
  policy (deny, read-only, USB storage off, BitLocker To Go required), AutoRun
  and AppLocker from the registry. AutoRun left on is a defect; no
  restriction at all is a policy to define; both with their measure.
  Data collected before these probes still reads as a blind spot for R10 and
  R15, never as compliant.
- **Content-Security-Policy in the HTML report.** No remote resource, no
  network call, no form; only the report's own inline script runs, allowed
  by its SHA-256.
- **Report files restricted to their owner.** The HTML, the PDF,
  report-data.json and the filed history copy are readable only by the
  current account, SYSTEM and Administrators (by SID, so any Windows
  language). On FAT32/exFAT, which keep no permissions, the console says so.
  -NoFileProtection keeps the folder's permissions.

### Fixed

Found on the first real-machine report (FOPS-20261217):

- **R31** One encrypted volume out of two read "no immediate technical
  action". It is now a defect with its own measure (turn on BitLocker, store
  the recovery key off the machine).
- **R32** A missing GlobalProtect client read "VPN client installed but
  inactive (Not installed)", and the Windows VPN connections listed after it
  were never read. Every VPN check is read now; no client reads "no VPN
  detected" with a deployment measure; a client that is merely down at
  collection time is an observation with a re-run measure.
- **R21** "Obsolete protocols" in the prose ranked an unassessed aspect as a
  defect found on the machine. SMBv1 enabled is a defect; otherwise a gap.
- **R34, R35** A verified rule with a leftover task (a failed update, old
  drivers) ranked "priority", above rules that could not be read. A verified
  rule now ranks "to handle" at most, in the collector and, for older data
  files, in the renderer.
- **R36** The finding ended in "..".
- English probe values ("Prompt for consent", "0 stored credential(s)") were
  printed in French reports; they are translated through the bundle.
- The provenance lead said the data came "from May" on every report.
- A module title could be left alone at the foot of a page, its first rule
  overleaf; a heading now travels with the block it introduces.

## [0.10.1] - 2026-12-14

PATCH release: fixes from a review of every engine, report and dashboard
before the MSP pilot. No new parameter; the reports read differently because
their text now follows the operator's language.

1189 tests: 1188 pass and 1 is skipped on purpose (A8, with its reason recorded).

### Fixed

- **Collector language (PR 77).** Build-ANSSIData's locale switch never worked
  (wrong parameter names and path), so the ANSSI report's text followed the
  Windows language instead of the operator's choice.
- **Engine reports in French (PR 80).** The SecurityScan, master,
  AzureADJoin, DiskAnalysis, AutoFix, incident, deployment, playbook,
  compliance diff and fleet reports were English whatever the console
  language. Their text now comes from the bundles (`<ns>.html.*`); check
  names, values and JSON data stay English. Run from the master, engine
  reports follow the operator's language too (`FIELDOPS_REPORT_LANGUAGE`).
- **Incident report numbers (PR 80).** It scraped English words out of the
  engine reports, so a French report gave 0 checks. Engines now embed a
  language-free data block that it reads.
- **Master counts (PR 80).** SecurityScan pass/warn/fail were read as 0 and
  PC health had no grade.
- **AzureADJoin (PR 80).** Crashed for a standard user before writing its
  report; the current-WiFi check never ran.
- **DiskAnalysis (PR 80).** Large-file and duplicate scans failed when only one
  of the scanned folders existed (for example OneDrive-redirected Documents).
- **Fleet and incident reports (PR 76).** FleetReport and IncidentReport had
  no engine data to read (master history now stores engines and risk chains);
  the dashboard crashed on a snapshot.
- **technician.json schema 2.0 (PR 74)** is read everywhere, through
  `Get-TechnicianValue` / `Get-TechnicianSetting`.
- **Versions (PR 75).** Every report shows the product version from
  `CONFIG/version.json`; the master report no longer calls itself AI-powered.
- **French accents (PR 78)** restored in `fr.json` and the demo data; new
  `Audit-FrenchAccents`.
- **JSON encoding (PR 79).** Windows PowerShell 5.1 reads BOM-less UTF-8 as
  ANSI: every `Get-Content | ConvertFrom-Json` now passes `-Encoding UTF8`;
  new `Audit-JsonEncoding`.
- **Self-test tests and elevation (PR 82).** Five Audit-SelfTest tests failed
  from an unelevated shell (the pre-push hook) because the self-test rightly
  warns "not elevated"; CI passed only because its runner is elevated. The
  tests now set `FIELDOPS_SELFTEST_ASSUME_ELEVATED=1`, which skips that one
  check and says so in its line. Without it the check is unchanged; four new
  tests guard the real check and that no shipped script sets the variable.

## [0.10.0] - 2026-12-13

MINOR release: a new script, a new launcher option and
new parameters; a single-machine ANSSI report is unchanged apart from the
fleet history it now files.

1065 tests: 1064 pass and 1 is skipped on purpose (A8, with its reason recorded).

Phase 8.2: fleet drift. Scans now build a history, and a drift engine compares
them across machines and over time.

### Added

- **Fleet scan history (8.2a).** `SCRIPTS/Fleet/FieldOps-FleetStore.psm1` keeps
  every ANSSI scan of every machine under `REPORTS/Fleet/`: one folder per
  machine, named by a salted SHA-256 of hostname and serial, holding each
  `report-data.json` byte for byte. `fleet-manifest.json` records each machine's
  first and last scan and its status (active, paused, decommissioned), which
  only the operator changes.
- **Drift engine (8.2a).** `SCRIPTS/Fleet/FieldOps-FleetDrift.psm1` compares two
  scans of a machine measure by measure and control by control (ANSSI, NIS2,
  ISO 27001): new findings, regressions, improvements, resolutions, and changes
  of visibility, which are never counted as drift. Over a window it gives each
  machine a state (regressing, improving, stable, baseline, silent, paused,
  decommissioned) and the fleet a weekly posture series and the list of
  controls that worsened on the most machines. Pure functions, property-tested.
- **Fleet drift dashboard (8.2b).** `SCRIPTS/Fleet/Invoke-FleetDrift.ps1`, launcher
  option **R**. One self-contained HTML page (inline SVG, no script, nothing
  fetched; prints to PDF) and its JSON model: summary and overall level,
  posture over time per framework, machines by state, what worsened and on how
  many machines (ANSSI, NIS2, ISO 27001), ANSSI measure x machine heat map, and
  one row per machine. `-Import` files report-data.json gathered elsewhere;
  `-Machine X -SetStatus paused|decommissioned|active`; `-Days`, `-AsOf`,
  `-SilentDays`. Page and console follow the operator's language (bundle
  section `fleetDrift.*`).
- **Anonymised export (8.2b).** `-Anonymize` labels machines Machine-A,
  Machine-B, ... and leaves every hostname and machine id out of the HTML and
  the JSON. The mapping is written apart, to `anonymization-map.json`, with a
  warning not to send it.
- **Narrative summary, opt-in (8.2c).** `-Narrate` asks the Narration tier of
  the AI client for a 200-400 word stakeholder summary, under a per-dashboard
  ceiling (`-AIBudgetUSD`, default 1.00), audited like every other call. Only
  aggregate figures are sent; `Assert-NoMachineIdentifiersInInput` refuses a
  prompt carrying any fleet hostname, serial or id, an IP or e-mail address,
  or a serial-like token, and a refused prompt is never sent.
  `-SummaryFile` shows the operator's edited text; the model's original is
  kept beside it. Without a key or network the dashboard is written anyway.
  New audit `Audit-NoMachineIdentifiersInAIPrompts` (20-machine fleet with
  awkward names). Guide: `DOCS/FLEET-DRIFT.md`.
- **Demo fleet history (8.2a).** `TOOLS/New-DemoFleet.ps1 -History N` scans each
  synthetic machine N times, 14 days apart, and plays out a drift story per
  profile: stable, improving, regressing, silent, mixed, hardening.

### Changed

- **`Build-ANSSIData.ps1` files every scan into the fleet history (8.2a).** The
  store sits next to the report data (`REPORTS/Fleet/` by default; `-FleetStore`
  to choose, `-NoFleetArchive` to skip). Filing is best effort: a failure prints
  a warning and never fails the scan.

### Fixed

- **Demo fleet verdicts agree with themselves.** `New-DemoFleet.ps1` changed a
  rule's Status but left the sample's FindingClass and Severity, so a rule
  turned partial could still say `ok`. FindingClass and Severity now follow
  the verdict.

---

## [0.9.1] - 2026-12-13

Fixes found while preparing the MSP pilot. PATCH release: the report's 42
verdicts and the NIS2 / ISO reading are unchanged for a stick that only ever
visited one machine.

972 tests: 971 pass and 1 is skipped on purpose (A8, with its reason recorded).

### Fixed

- **Free white-label branding failed the self-test.** Editing
  `CONFIG/brand.json`, as the branding feature invites, made the release
  manifest check report FAIL. The file stays in the manifest (a re-extract
  restores it), but a changed copy is now listed as *Customised files* (OK) and
  the stick still verifies. A deleted `brand.json` is still a FAIL: the report
  needs it. `technician.json` and `secrets.json` were already runtime files.
- **A report could mix two machines.** `Build-ANSSIData.ps1` took the newest
  log of each probe in `LOGS\` whatever machine wrote it, so on a stick that
  had visited several machines, a probe that failed on machine B was silently
  filled in from machine A. The collector now reads only
  `<Engine>_<ComputerName>_<yyyyMMdd_HHmmss>.json` files whose `Hostname`
  agrees, and on the local machine PCHealth must also carry the live BIOS
  serial (two machines can share a name).

### Added

- A probe with no log for the machine is **MISSING**: the console says so and
  counts the other machines' files it ignored; `report-data.json` records it
  under `Report.MissingSources`; the report's provenance section names it in
  French and English (`report.anssi.provenance.missingSources`). Its rules are
  not verified, and nothing is borrowed from another machine.
- `Build-ANSSIData.ps1 -ComputerName <name>` builds the report for another
  machine from a collected `LOGS\` folder. The default is this machine.

### Changed

- `DOCS/PILOT-FR.md` and `DOCS/PILOT-EN.md` refreshed for the MSP pilot: the
  NIS2 / ISO reading, the bilingual console, free branding, one report per
  machine, and the code-signing status. They predated v0.7.0.

### Tests

- `Manifest.Core`: an edited `brand.json` is Customised, a deleted one is
  Missing. `Audit-SelfTest`: an edited `brand.json` keeps the stick verified
  with `FAIL: 0`. New `MachineLogs.Compliance` (Slow, 8): two machines' logs on
  one stick, a renamed file, the missing probe on the console, in the data and
  in the rendered report (fr and en).

---

## [0.9.0] - 2026-12-13

Phase 8.1: the ANSSI report reads its findings against NIS2 and ISO/IEC 27001.
This is a MINOR release: a new report section and a new `-Frameworks` option.
The 42 ANSSI verdicts, the JSON sidecar and `-Frameworks none` output are
unchanged. Guide: `DOCS/MULTI-FRAMEWORK.md`.

961 tests: 960 pass and 1 is skipped on purpose (A8, with its reason recorded).

### Added

- **Framework mapping data (8.1a).** `CONFIG/frameworks/` describes NIS2
  (Directive (EU) 2022/2555 Article 21(2), points a to j, with the sections of
  the Annex of Implementing Regulation (EU) 2024/2690) and ISO/IEC 27001:2022
  Annex A (all 93 controls). `cross-references.json` maps each of the 42 ANSSI
  measures to both, with a confidence: high when the measure covers the
  substance of the control, medium when it covers one part. All ten NIS2
  points and 40 of the 93 ISO controls are backed by at least one measure.
  Control names are short paraphrases in both languages; the binding texts are
  the Official Journal and the ISO standard.
- **Cross-reference engine (8.1a).** `SCRIPTS/Compliance/FieldOps-CrossReference.psm1`
  turns the 42 verdicts into a posture per control: issue, partial, clear or
  not assessed. A measure that could not be observed never clears a control,
  and the weakest mapping sets the confidence. It reports technical posture,
  not compliance.
- **NIS2 and ISO/IEC 27001 in the report (8.1b).** The ANSSI report gains a
  section after "Rules out of scope": the ten NIS2 Article 21(2) points with
  the Regulation 2024/2690 sections behind each, the 40 Annex A controls the
  scan backs, a posture and a confidence for each, and the 53 Annex A
  controls the scan does not cover, named and grouped by why. It opens with
  the disclaimer that this is technical posture, not compliance. New
  `-Frameworks` option: `nis2`, `iso27001` (both by default) or `none` for
  the ANSSI-only report. If the mapping data cannot be read, the section is
  left out with a warning and the ANSSI report is written as before.

---

## [0.8.0] - 2026-12-13

Stream 7.3 (provenance): a stick can prove it is complete and unmodified, the
release can be signed, and a rebranded report still names its origin. This is
a MINOR release: it adds release tooling and a self-test check. The compliance
verdicts and the JSON sidecars are unchanged.

925 tests: 924 pass and 1 is skipped on purpose (A8, with its reason recorded).

### Added

- **A release now proves it is complete and unmodified (7.3-D2).** The build
  writes `MANIFEST.json`, the SHA-256 of every file it ships
  (`TOOLS/New-ReleaseManifest.ps1`, module `SCRIPTS/Core/FieldOps-Manifest.psm1`).
  The self-test gains a "Release manifest" check: it FAILs and names the file
  when a file was edited or deleted, and WARNs on scripts that an older release
  left behind. Reports, logs, `technician.json` and operator tools in `TOOLS/`
  are runtime files and are not checked. A development checkout (with `.git`)
  is reported as such, not as a failure.
- **Release signing step (7.3-D1).** `TOOLS/Invoke-ReleaseSigning.ps1` signs
  every script of a staged release with Azure Artifact Signing (the chosen
  route) or a local certificate, then checks each file still parses as ASCII
  with no BOM. RELEASE.md now signs before writing the manifest, so the
  manifest covers the signed bytes. It is ready to use once the signing
  account exists; until then releases stay unsigned.
- **A rebranded report still names its origin (7.3-D3).** Branding through
  `CONFIG/brand.json` stays free. When the product name is changed, the
  report's provenance page adds one line saying it is built on FieldOps Pro
  under the Apache License 2.0 and that NOTICE travels with it.

### Fixed

- `SCRIPTS/Core/Config.psd1` carried UTF-8 box-drawing characters in its
  comments. No audit read `*.psd1`, so nothing noticed until the signing test
  refused to ship the file. The comments are plain ASCII now, and the
  ASCII and CRLF audits (A1, A2) cover `*.psd1`.

### Decided

- Code signing through Azure Artifact Signing; branding free for everyone,
  reports signed under a customer's own identity as the commercial tier; the
  release identity signs scripts only, while reports keep their SHA-256
  integrity block. Recorded in `DOCS/PHASE-7-DESIGN.md`.

---

## [0.7.1] - 2026-12-13

Fixes from the first French run of v0.7.0 on a real stick. The JSON sidecars
and the compliance verdicts are unchanged.

879 tests: 878 pass and 1 is skipped on purpose (A8, with its reason recorded).

### Fixed

- **NetRepair could run a fix the operator did not choose.** On the stick
  run, a fix ran after an answer that looked empty. An empty answer already
  left the menu; what was read was keys typed while the previous fix was
  still running, which sat in the console buffer until the next prompt. The
  menu now empties that buffer before every question, shows the number it
  read beside the fix it is about to run, and runs a fix only on an explicit
  Y, YES, O or OUI (it used to accept any answer starting with Y or O).
- **Every check printed a second, empty line** ("[OK]  -", "[WARN]  -") in
  NetRepair, SecurityScan, DiskAnalysis and Azure AD join. They logged
  through `Write-Log -Message`, a parameter the logger does not have, so the
  text was lost and an empty line was echoed. They now record the entry with
  the logger's real parameters and a new `-Quiet` switch, since the check
  line is already on the console.
- **The NetRepair fix menu was English on a French console.** Finding
  titles, details, actions and fix names now come from the bundle. The JSON
  sidecar and the generated remediation script keep the English text.
- **The PC health and NetRepair HTML reports were entirely English.** Their
  titles, labels, column headings, summary and statuses now follow the
  console language, and the page declares it (`lang="fr"`). Check names,
  measured values and details stay English, as on the console: they are the
  same data as the JSON.
- **The reports showed three versions** (v1.0 and v2.0 on PC health, v2.0
  on NetRepair). Both now show the product version from
  `CONFIG\version.json`, the single source (7.0-D2).
- **PC health left Region empty.** `technician.json` schema 2.0 nests its
  fields (`operator.name`, `deployment.region`); PC health read the old flat
  names, so it fell back to the Windows user name and found no region. It
  reads both shapes, ignores template placeholders, and leaves Region out
  of the report when none is set.
- **PC health printed eight words in English on a French console.** The
  labels Manufacturer, Model, Processor, Temperature, Usage, Battery and
  Uptime, and the values Healthy, Reachable, UNREACHABLE, Active, Enabled and
  DISABLED, were one-word strings that the 7.2 audit did not count as prose,
  so they were never routed. They now come from the bundle (13 `pcHealth`
  keys). The findings listed under "Issues found" stay English on purpose:
  they are the same text that goes into the HTML report and the JSON.
- **A long label ran into its value.** A label of 24 characters or more,
  such as "Durée de fonctionnement", was printed with no space before the
  value. The label column now always leaves one.
- **A failed Windows update showed a red FAIL badge on a Warning.** The
  check is recorded as a Warning and counts as one in the summary; the
  console now shows it as a yellow WARN, as the record says.
- **The portable tools menu ([T]) was entirely in English.** 7.2 routed
  every engine the launcher runs but missed the tools menu, which the
  launcher loads from `Core\FieldOps-Tools.ps1`, so the v0.7.0 claim that
  every console speaks the operator's language was false there. Its menu,
  titles, prompts and messages now come from the bundle (170
  `portableTools` keys); tool names, file names and arguments stay as they
  are. Its lookup is `TL`, so loading it no longer risks replacing the
  launcher's own `L`. The yes/no prompts accept O and OUI as well as Y and
  YES, because the French prompt asks for them.

### Tests

- New `Audit-EngineReports` (12 tests): the NetRepair menu empties the
  input buffer and needs an explicit yes; the PC health and NetRepair
  reports read `version.json`, carry no version literal and do not hard-code
  `lang="en"`.
- The logger records with `-Quiet` without printing, and no engine calls it
  with `-Message` (2 tests).
- The console-routing audit now flags a lone capitalised word printed on
  its own (`'Manufacturer'`), which is how the PC health labels got through.
  Console colour names are ignored. Run against the v0.7.0 PC health script,
  it finds exactly the eight words above.
- The audit covers the portable tools menu (7 tests), with a per-tool list
  of product names that stay as they are in every language.

---

## [0.7.0] - 2026-12-12

Every console the launcher opens now speaks the operator's language (Stream
7.2). This is a MINOR release because it adds options: `-Language` on the
compliance diff, and `FIELDOPS_CONSOLE_LANGUAGE`, which a full run uses to keep
its engines in English. Reports, JSON and compliance verdicts are unchanged.

858 tests: 857 pass and 1 is skipped on purpose (A8, with its reason recorded).

### Changed

- **The compliance-diff console speaks the operator's language.** Launched
  from a French launcher, the compliance-diff engine answered in English: the
  bundle held 90 translated `complianceDiff` keys and nothing read them. Every
  line it prints now comes from the bundle, 237 keys in both languages, with
  the English text as the fallback when the bundle cannot be read. The French
  that shipped had every accent stripped; it has been rewritten. Seven keys
  describing a per-model test loop that no longer exists are removed. A new
  `-Language` parameter overrides the language; left empty, the tool keeps
  whatever the launcher chose
- Under a diff category, the change count now reads `12 changes` rather than
  `12 service changes`: the line above already names the category, and one
  wording per count is what lets it be translated
- The cleanup confirmation accepts `O` as well as `Y`, because the French
  prompt asks `(O/N)`
- **The protocol handler and its setup script speak the operator's language
  too.** `Register-FieldOpsProtocol.ps1` and `Invoke-FieldOpsHandler.ps1` read
  their console text from the `protocol` keys, which had no reader either. The
  handler's log lines stay English on purpose: `protocol-handler.log` is a
  record for support, and three keys that translated those log lines are
  removed. The launcher's last five literal lines are routed as well
- **The security scan and network repair engines speak the operator's
  language.** Their banner, section headers, summary and remediation menu come
  from two new bundle sections, `securityScan` (48 keys) and `netRepair`
  (37 keys). Check names, values and findings stay English on purpose: the
  same strings feed the HTML report, the JSON sidecar and the compliance
  evaluators, which match on their wording. Both menus accept `TOUT` and
  `PASSER` alongside `ALL` and `SKIP`, and their confirmation accepts `O` as
  well as `Y`
- The launcher's French carries its accents again: 31 menu, status bar and
  prompt strings had them stripped. The audit found them once the launcher
  was checked in full. Its status bar now shows `No IP` and `Unknown`
  from the bundle, and its English fallbacks match the bundle
- Run on their own, the routed tools no longer print the detected language
  code on their first line
- A full run (`Invoke-FieldOps.ps1`) pins the engines it runs to English
  through `FIELDOPS_CONSOLE_LANGUAGE`. It reads each engine's grade and counts
  from the console text, so a French console would have left a French full
  run without grades. Audited

- **Disk analysis, Azure AD join, AutoFix and the playbook runner speak the
  operator's language.** Their console text reads from four new bundle
  sections: `diskAnalysis` (38 keys), `azureADJoin` (59), `autoFix` (62) and
  `playbook` (61). As with the other engines, check names, values and
  findings stay English. Every yes/no prompt in them accepts `O`, and the
  disk and Azure AD menus accept `TOUT` and `PASSER`. A full run pins disk
  analysis and Azure AD join to English too, for the reason above
- **Every console the launcher opens now speaks the operator's language.**
  PC health, software deploy, VPN setup, the fleet report and the incident
  report read from five new bundle sections: `pcHealth` (79 keys),
  `softwareDeploy` (78), `vpnSetup` (85), `fleetReport` (34) and
  `incidentReport` (26). Boxed menus keep their right border in French. Yes/no
  prompts accept `O`, and VPN removal accepts `OUI` as well as `YES`. PC health
  honours the full run's English pin
- **The full run, the dashboard, AutoFix plan and the installation self-test
  close out Stream 7.2.** The master console (`Invoke-FieldOps.ps1`) reads
  from a new `fieldOps` section (27 keys) and honours the English pin itself.
  Grades, risk levels and health trends stay English, as they go into the
  master report. The dashboard's last console lines are routed. Its French
  carries its accents, and its English fallbacks match the bundle. Two unused
  keys are removed. Test-Installation shows its banner and verdict in the
  operator's language (`testInstall`, 9 keys). Its check messages and the
  `OK / WARN / FAIL` counts stay English, for support and `Audit-SelfTest`.
  If a bundle is broken, the self-test falls back to English
- AutoFix plan printed the raw key, not the English text, for any key missing
  from the bundle, because its lookup passed no default. It now reuses the
  launcher's language, no longer prints the language code on start, and its
  French carries its accents. A missing risk planner is reported in the
  operator's language

### Added

- `Audit-ConsoleRouting`, an audit that each routed tool reads all of its
  console text from the bundle, that every key it asks for exists in both
  languages, and that the bundle carries no key under its prefix the tool does
  not read. It also fails on French with stripped accents. Shown failing
  against the previous version before it was committed. The table of routed
  tools now covers 18 tools; a tool with its own lookup helper
  (the dashboard's `T`) names it in the table

---

## [0.6.1] - 2026-12-12

Truth, and then the report. Stream 7.0 makes true or withdraws the things the
product claimed and did not do. Stream 7.1 rebuilds the deliverable those claims
are about.

723 tests: 722 pass and 1 is skipped on purpose (A8, with its reason recorded).
The suite now runs in CI on every pull request.

### Added

- **The diagnostic is a paginated A4 document.** It declared 22 pages and printed
  37, because the height estimator carried "88 characters per line" over from a
  prototype whose columns were not that wide -- the real column holds 62. Every
  check on the pagination was arithmetic over that estimate, so they agreed with
  each other and all of them were wrong; counting sheets in the produced PDF
  settled it in one command. The A4 prototype is now the template itself, and the
  engine paginates against a model derived from the CSS boxes. Declared pages and
  physical sheets agree, and folios are checked against the contents
- **Two fingerprints, because a reader has two questions.** The *findings digest*
  covers the verdicts alone -- canonicalised, sorted by rule number, independent
  of language and layout -- so the same machine in the same state yields the same
  digest in French and in English. The *document hash* covers the file as
  delivered, computed with the signature fields empty so that signing does not
  invalidate it. Two runs three days apart produced an identical findings digest
  and different document hashes, which is the property that makes it worth printing
- **A provenance page.** Each source's observation date and its gap to the issue
  date, flagged past 30 days. A report issued today from a May collection
  describes the machine as it was in May, and now says so
- **Twelve signature fields**, the only writable elements in the document. Filling
  them changes neither the findings nor their digest, and the page states that
- **Embedded fonts.** 11 subsetted faces, 167 KB, all OFL 1.1 with attribution and
  Modified Version disclosure in `NOTICE`. A compliance report whose pagination
  depends on the reader's font inventory cannot honestly declare its page count
- **Classification** on the cover and on every folio, and branding as
  configuration in `CONFIG/brand.json`
- **PDF identity**: document metadata and a bookmark outline, appended as an
  incremental update so the rendered bytes are not rewritten
- **A guard that an English render contains no French.** All 42 evaluators
  already emitted findings per locale, but nothing would have noticed if they
  stopped. The guard renders in English and fails on French diacritics or
  French-only vocabulary in visible text, using the wordlist the template audit
  uses, so the two cannot disagree on what counts as French (#50)
- **"Could not determine" is a status, not a sentence.** `Test-Observed`, which
  22 of the 42 rules call to decide `cv` versus `pv`, used to pattern-match the
  free text `Cannot query`; rewording one catch block would have flipped 22
  verdicts to *verified*. Seven checks now carry an explicit `Undetermined`
  status, and the same discipline now runs through SecurityScan, PCHealth and
  NetRepair rather than compliance alone. Reports already on sticks keep their
  meaning (#50, #51)
- **Continuous integration.** The full suite runs on every pull request and
  every push to `main`, under Windows PowerShell 5.1 -- the runtime customers
  have, not PowerShell 7. The workflow is itself guarded against the three
  edits that would quietly neuter it (#52)
- **A bilingual pilot pack**, `DOCS/PILOT-FR.md` and `DOCS/PILOT-EN.md`, with an
  audit that keeps the two structurally parallel (#50)
- **Visual identity in `BRAND.md`**: the mark, the palette, and the rule that
  brand colour never touches a verdict (#49)

### Changed

- **The documentation describes the toolkit, not one module of it.** `README`
  said of the ANSSI module "This is the product." Compliance is 3 scripts of 28
  and one launcher entry of sixteen. The docs now describe a portable Windows
  field toolkit with compliance as one module and ANSSI as its first rule set
  (#50)

### Fixed

- **The product displayed fifteen different version numbers.** Ten scripts and
  both locale bundles each carried their own -- v3.2, v2.1, v2.0, v1.2.1, v1.1,
  v1.0, v0.4 -- and none of them was the release version. A technician reading a
  screenshot could not tell which build produced it. `CONFIG/version.json` is now
  the single source; the launcher displays it and nothing else does, because a
  subcommand banner has no business stamping a version. Audit A8 asserts the
  declared version matches the newest heading in this file
- **The release build shipped code the machine-path audit refuses to read.**
  A5 skips the `Archive\` tree and `Patch-`/`Debug-`/`Apply-` utilities on the
  stated grounds that they never reach a customer. `RELEASE.md` stripped `tests`
  and `schemas` but not `SCRIPTS\Archive`, so v0.6.0 shipped 1352 lines of
  superseded code plus three utilities from `SCRIPTS\Core`, carrying `E:\` path
  literals in executable statements. The exclusion did not create the defect; it
  made it invisible. Audit A7 now binds the two exclusion lists together
- **`DOCS/INSTALL.md` documented a configuration shape the toolkit does not
  read.** It showed a flat `TechnicianName` / `OrgName` / `Language` object; the
  shipped template has been the nested schema 2.0 form since before v0.6.0. A
  customer following the install guide produced a file the tools ignore
- **`technician.template.json` described software that is not there.** It stated
  the API key lives in Windows Credential Manager. The AI client -- the single
  transport boundary every call now routes through -- reads `ANTHROPIC_API_KEY`
  then the config files, and has no Credential Manager path at all. The risk
  planner does still check Credential Manager first, so there are two resolvers
  with different orders; the template now says so plainly rather than describing
  one of them as if it were both
- **The compliance-diff banner named a model it would never use, and printed
  part of the API key.** `$AI_MODEL` at banner time is the compiled-in default,
  a model marked `legacy` in the pricing config that the tier mapping will never
  select; the client resolves the model at call time and the report was always
  correct. The banner now says `model resolved at call time`. Two places also
  printed the first fourteen characters of the key while `Test-Installation`
  deliberately printed nothing key-shaped -- an audit now asserts no deployed
  script slices a key variable for display, and it found the second occurrence
  itself
- **The self-test grew quieter as the deployment grew more complete.** Three of
  the four layout loops reported only the absent branch, so `TOOLS`, `PLAYBOOKS`,
  `DRIVERS`, `ISOs`, `REPORTS` and `LOGS` were silent when present. A correct
  stick with all of them in place printed fewer lines than a bare one, and the
  two directories whose absence raises a warning were never confirmed present at
  all. Found by comparing a real exFAT stick against the NTFS fixture line by
  line: of four missing lines, only one was the filesystem. The roster is now
  fixed at nine layout lines and a test asserts the count is identical on a
  sparse and a complete deployment
- **The self-test's file-blocking check printed nothing on exFAT and FAT32.**
  `Zone.Identifier` is an NTFS alternate data stream; on other filesystems the
  probe yielded nothing, the catch set the count to `-1`, and no branch handled
  `-1`. The operator saw a clean run and counted the OKs, with nothing to say a
  check had been skipped. It now reports `not applicable on exFAT` -- a file on
  exFAT cannot be marked blocked in the first place -- and the branch that
  actually failed reports a warning rather than falling through silently. Same
  defect class as the AI configuration line fixed in #43
- Three console boxes rendered crooked, their text one to five characters
  narrower than the rule above them
- **PCHealth reported a failed probe as a pass.** When `Get-LocalGroupMember`
  threw, the report said the machine had no local administrators -- not merely
  a wrong verdict but a reassuring one. It now reports `Undetermined` and says
  to re-run with administrator rights. SecurityScan had the same defect with
  Defender: could-not-look was reported as failed (#50, #51)
- **NetRepair recommended a Winsock reset and a reboot on healthy networking**,
  because the gateway did not answer ICMP, which hardened routers often don't.
  The finding now waits for the whole chain and is only Critical when the rest
  of the chain failed too. A missing latency or MTU measurement is no longer
  scored as a bad one (#51)
- The compliance POC printed PowerShell's unapproved-verb warning mid-run,
  where a technician reads it as an error (#51)
- **The test bootstrap's installed-Pester path had never worked.** It looked
  for `Pester\5.9.0\5.9.0\Pester.psd1`. Every local machine fell through to the
  offline bundle, so nothing noticed until CI took that path on its first run
  (#53)
- The demo fleet was monolingual: it wrote rule detail in one language, while
  the collector it stands in for writes both (#50)

### Known issues

- Letter-spaced headings break the PDF text layer: `ATTESTATION` extracts as
  `AT T E S TAT I O N`, so searching the PDF for it finds nothing. Fixing it
  changes typography chosen on purpose, so it waits for a deliberate decision
- PCHealth gives three answers on gateway severity: the line prints
  `[CRITICAL]`, the summary counts zero critical, and Issues Found lists a
  warning
- Generic HID drivers dated 2006 are flagged as 20 years old on every Windows
  machine. True and harmless, but noise

---

## [0.6.0] - 2026-08-16

Phase 6. Four streams: test infrastructure, localisation completion, AI
integration, and licensing and documentation. The release turns a working
toolkit into a product that can be handed to someone else.

661 tests, no network, no API key.

### Added

**AI integration (stream 6.5)**

- Single AI transport module, `SCRIPTS/AI/FieldOps-AIClient.psm1`. Every provider
  call routes through it, enforced by an audit test asserting exactly one file in
  the deployed tree contains the transport (#23)
- Per-call and per-session cost ceilings, evaluated before the network is touched.
  A call whose estimate exceeds the ceiling is refused, not truncated (#22, #23)
- Pricing configuration as data (`CONFIG/AIModelPricing.json`) with a declared
  snapshot date and staleness thresholds, so prices going out of date is a test
  failure rather than a silent overcharge (#22)
- Audit log at `LOGS/ai-audit.jsonl`: one record per call, published JSON Schema,
  SHA-256 of prompt and response, pseudonymous technician id. Never the API key
  (#24)
- Severity classification of AI findings, validated against labeled fixtures in
  both languages (#25)
- Cross-model fallback that degrades on availability but **never upgrades** to a
  pricier model than the caller asked for (#26)
- Remediation playbook validation. A cited procedure that does not resolve or
  does not conform is reported as invalid rather than passed through (#30)
- Ten remediation playbooks with a published front-matter schema and authoring
  guide (#31)
- Transport and severity fixtures so the AI paths are testable with no network
  and no key (#33)
- `DOCS/AI-INTEGRATION.md`: what is transmitted, what is not, cost controls, and
  how an auditor verifies the audit log hashes (#34)

**Localisation (stream 6.1)**

- Rich-text bundle values (`{parts, separator}`) so structured strings live in
  the bundle as data rather than as markup in the template (#15)
- All 42 ANSSI rule names and 10 module titles routed through the locale bundle;
  a test asserts no evaluator carries a bare hardcoded name (#16)
- Hardcoded-string audit tool with accent folding and CSS masking, plus a
  flattener-parity test proving the audit tool and the locale engine agree on
  what a key is (#17)
- Complete template token routing, French and English at full parity (#18-#20)
- Render-parity suite: both languages render, differ, and leave zero unresolved
  tokens (#21)

**Test infrastructure (stream 6.6)**

- Pester 5.7.1 bundled offline; the suite runs air-gapped (#3, #4)
- Two-tier gate: fast tier on commit, full suite including `Slow` audits on push
  (#13)
- 42-evaluator branch coverage (#10) and property tests running 200 randomised
  adversarial inputs per evaluator (#11)
- Repository audit suite -- ASCII source, no BOM, StrictMode allowlist, exactly
  42 evaluators, no hardcoded machine paths, report schema (#12)
- `DOCS/TESTING.md` (#14)

**Licensing and documentation (stream 6.4)**

- Apache License 2.0, replacing MIT, with SPDX headers on every deployed script
  and a `NOTICE` file carrying an explicit ANSSI non-endorsement (#35)
- `DOCS/INSTALL.md` and `DOCS/USING.md` (#36)
- `SCRIPTS/Core/Test-Installation.ps1` -- verifies a deployed stick before it is
  trusted in the field (#36)
- `DOCS/ARCHITECTURE.md` and `DOCS/EXTENDING.md` (#37)
- `CHANGELOG.md`, `VERSIONING.md`, `RELEASE.md` and `BRAND.md` (#38)
- `TOOLS/New-DemoFleet.ps1` -- six synthetic machines for demos and screenshots,
  reproducible from a fixed seed, with an audit asserting no real hostname,
  username or serial reaches an artifact (#39)
- `README.md`, rewritten from scratch. The previous one predated Phase 6 and
  documented a workflow that no longer existed (#40)
- `COMMERCIAL-LICENSING.md` -- a brief for counsel and the open-core boundary,
  deliberately not a licence (#41)

### Changed

- **Licence changed from MIT to Apache 2.0.** Apache carries an express patent
  grant and a trademark reservation; MIT carries neither. For a French
  enterprise buyer, the difference is a procurement question with a real answer
  (#35)
- Report integrity hash now covers **resolved** content. It previously hashed the
  template before token resolution, which meant the signature did not cover what
  the reader actually received (#20)
- API key resolution converged on a single function. Two resolvers previously
  disagreed, producing a banner reading `AI ENABLED` alongside `NoApiKey` on
  every call (#29)
- `Invoke-ComplianceDiff.ps1` and the risk planner now call the AI client rather
  than the provider directly (#27, #29)
- Design document reconciled with implemented reality, including the playbook
  category rename `AUDIT` to `AUD` -- the published id pattern admits 2-4
  letters, and `AUDIT` is five (#32)

### Fixed

- **R32 reported VPN as connected on machines with no VPN.** The regex
  `'Connected'` also matches `'Disconnected'`, so the check passed silently
  wherever it should have degraded. Found by branch coverage, not in the field
  (#10)
- **Pester bootstrap could not install the module**, leaving the entire suite
  unrunnable. It probed a Documents path that does not exist under a redirected
  profile and treated a partial copy as success (#28)
- Locale flattener exploded rich-text objects into phantom sub-keys, inflating
  the key count and producing false drift reports (#15)
- Pre-commit hook wrote its own file with a BOM, tripping the audit it was meant
  to enforce (#7)
- Test scoping leaked state between files (#6)
- **The shipped report sample named a real person as the technician** who ran a
  compliance scan, in a file that deploys to the stick and that a customer
  reads. A deliberate anonymisation pass in May had missed it; the audit added
  alongside the demo fleet caught it (#39)
- **The installation self-test reported a correct, freshly extracted release as
  "usable, with caveats"** because `technician.json` was absent -- which
  `INSTALL.md` documents as optional and supported. Every customer's first run
  would have shown a warning on a perfectly good stick. Caught by verifying the
  built artifact rather than the working tree, which is why `RELEASE.md`
  requires it
- The self-test's AI configuration line was reported only when a config file
  existed, so a stick without one printed nothing about AI at all -- even with
  `ANTHROPIC_API_KEY` set, which the config file does not govern. A check that
  silently does not run is worse than one that reports the wrong thing

### Security

- API key never appears in the audit log, in any result object, or in any error
  detail. Enforced by both static and dynamic tests, including one that plants a
  key inside a prompt and asserts it does not survive into the record (#24)
- Provider error bodies are redacted and length-capped before being carried into
  a result object (#29)

### Deliberately not done

- **No commercial licence text.** `LICENSE-COMMERCIAL` will ship only after
  qualified legal review. A plausible-looking licence drafted by a non-lawyer is
  worse than none
- **No auto-remediation without confirmation.** Every change still asks

---

## [0.5.2] - 2026-05-25

### Added

- French-perfect ANSSI diagnostic output: all 42 rule evaluations, module
  groupings and report prose reviewed against the ANSSI *Guide d'hygiene
  informatique* wording

### Changed

- Report language handling reworked ahead of the full bilingual pipeline in 0.6.0

---

## [0.4.1] - 2026-05-15

### Added

- `Format-DetailString` helper for consistent evidence formatting

### Fixed

- R8 French translation
- R29 now flattens the parenthetical from the UAC value rather than printing it raw
- R36 capitalisation routed through the Meta field

---

## [0.4] - 2026-05-15

### Added

- ANSSI report renderer, HTML template, and sample report data

---

## [0.1] - 2026-05-04

Initial release.

---

[Unreleased]: https://github.com/msdorley/kivigi/compare/v0.17.0...HEAD
[0.17.0]: https://github.com/msdorley/kivigi/compare/v0.15.0...v0.17.0
[0.15.0]: https://github.com/msdorley/kivigi/compare/v0.13.0...v0.15.0
[0.13.0]: https://github.com/msdorley/kivigi/compare/v0.12.0...v0.13.0
[0.12.0]: https://github.com/msdorley/kivigi/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/msdorley/kivigi/compare/v0.10.1...v0.11.0
[0.10.1]: https://github.com/msdorley/kivigi/compare/v0.10.0...v0.10.1
[0.10.0]: https://github.com/msdorley/kivigi/compare/v0.9.1...v0.10.0
[0.9.1]: https://github.com/msdorley/kivigi/compare/v0.9.0...v0.9.1
[0.9.0]: https://github.com/msdorley/kivigi/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/msdorley/kivigi/compare/v0.7.1...v0.8.0
[0.7.1]: https://github.com/msdorley/kivigi/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/msdorley/kivigi/compare/v0.6.1...v0.7.0
[0.6.1]: https://github.com/msdorley/kivigi/compare/v0.6.0...v0.6.1
[0.6.0]: https://github.com/msdorley/kivigi/compare/v0.5.2...v0.6.0
[0.5.2]: https://github.com/msdorley/kivigi/releases/tag/v0.5.2
[0.4.1]: https://github.com/msdorley/kivigi/releases/tag/v0.4.1
