# Using Kivigi

Kivigi - Phase 6, Stream 6.4 (6.4-D5)

What each tool does, when to reach for it, and what it leaves behind.

---

## The launcher

```powershell
powershell.exe -ExecutionPolicy Bypass -File E:\SCRIPTS\Kivigi-Launcher.ps1
```

It opens the Kivigi window. The home page shows this PC, its customer, its past
scans and **one next step**, chosen by six rules that *Why this step?* lists:

1. Not administrator: reopen Kivigi with those rights.
2. No customer: choose one.
3. No scan, or one more than 7 days old: scan.
4. Changed by AutoFix since the scan: scan again.
5. Defects not yet handled: correct them.
6. Otherwise: hand over the report.

The home page opens on a drawing of this PC and what is connected to it: disks, USB
sticks and external drives, screens, printers and network drives. Drives carry the
name Explorer gives them, such as *DATA (D:)*. The drawing shows two external drives
at most and names the letters it leaves out; *All the details*, below it, lists every
one. This part is live. Plug a
drive in and it shows within a few seconds. The time of the last reading is written
at the top, and what the last scan saw is on a line of its own. Each scan
keeps this list in `REPORTS`, in the customer's history. It is for you only: it is
not in the report, its anonymised version or the dashboards. Without administrator
rights, Windows does not say whether a drive is encrypted, and the window says so.

Beside the drawing, *To do, in this order* is one list for the whole PC. The order is
fixed: a failing disk, a disk almost full, defects that add up, new defects, little
room left, the other defects, drives that are not encrypted, then what changed since
the last scan. A click opens the correction, or the right page of Windows.

| Free space | Windows disk | Other internal disk |
|---|---|---|
| Almost full | under 10 GB, or under 10 % and 50 GB | under 5 % and 20 GB |
| Little room | under 20 GB, or under 15 % and 100 GB | under 10 % and 100 GB |

A date when a disk would be full is an estimate. It needs three scans over two weeks
or more that agree, and it is not given beyond 180 days.

The window changes nothing on the PC. Each button opens the same tool as the
menu below, in a console of its own, and the window reads the PC again when you
close it. **Ctrl+K** finds a tool by its name, **F5** reads the PC again, and on
the *All tools* page the keys below work too. The customer you choose for a PC is
kept in `REPORTS\window.json`, and the next scan is filed under that name.

A PC that was scanned before is recognised without a question. For a new one, the
window suggests a customer when Windows names a company: its domain, its Microsoft
Entra organisation, or the organisation registered in Windows. It says which of
them it found, and files nothing until you click. Names any PC may carry, such as
`WORKGROUP` or the maker's, are ignored, and so is a work account added to a
personal PC. The clue is kept in `REPORTS\window.json` to suggest the same customer
on its next PC. It is not sent anywhere and is not copied into a report.

A copy that is not a published release says *test copy* beside the version.

During a scan the home page shows its five steps and the time so far. The console
of the scan is minimised: closing it stops the scan. The home page then says
whether the scan finished, failed or was stopped, and links to its log. If you
close the window during a scan, open Kivigi again: it finds the scan.

The page Correct shows one defect at a time, as the scan found it and as it will be
once corrected. Click another one below, or press the left and right arrows. The
picture after the correction is a promise, not a result: only a new scan confirms it.
For each defect, the page says what ends it: an AutoFix fix, by its
number, or a card of the command guide when AutoFix has none. Cleaning files or
hardening Windows with AutoFix does not change those defects.

The black menu opens by itself where the window cannot: in WinPE, or on a PC
whose company policy limits PowerShell. To ask for it:

```powershell
powershell.exe -ExecutionPolicy Bypass -File E:\SCRIPTS\Kivigi-Launcher.ps1 -Console
```

| Key | Tool |
|-----|------|
| **1** | PC Health Diagnostic |
| **2** | Network Repair & Testing |
| **3** | Security Scan |
| **4** | Disk Analysis & SMART Health |
| **5** | Software Deployment |
| **6** | Azure AD Join Workflow |
| **7** | GlobalProtect VPN Setup |
| **8** | Incident Report (HTML) |
| **9** | Compliance Snapshot & Diff |
| **D** | Build HTML Dashboard |
| **F** | Fleet Report |
| **R** | Fleet dashboard |
| **H** | ANSSI Hygiene Report (HTML + PDF) |
| **P** | Run Playbook |
| **A** | AutoFix (guided remediation) |
| **N** | AutoFix Plan-Before-Execute |
| **U** | Undo AutoFix |
| **T** | Portable Tools |
| **L** | Logs |
| **Q** | Quit / Reboot / Shutdown |

Every script also runs directly, which is what you want for scripted or repeated
use. The launcher is a convenience, not a dependency.

---

## The compliance report

This is the deliverable a customer keeps. Everything else supports it.

Kivigi evaluates the machine against the **42 rules of the ANSSI Guide
d'hygiene informatique** and produces a bilingual report, as HTML and as PDF.

### Three outcomes, and why there are three

| Status | Meaning |
|--------|---------|
| **cv** *(conforme verifie)* | The control is in place and the toolkit observed it directly |
| **pv** *(partiellement verifie)* | Evidence is incomplete -- the probe could not run, the hardware is absent, or the rule needs human judgement |
| **hp** *(hors perimetre)* | Outside what an endpoint scan can assess: staff training, HR procedure, physical security |

**`pv` is not a soft failure and `hp` is not an excuse.** A machine with no TPM
cannot demonstrate hardware-backed authentication, and reporting that as either
a pass or a fail would be a lie. An auditor needs to know which rules were
actually verified and which were not, and a report that cannot distinguish those
is not evidence.

This is why the toolkit never reports a control as satisfied on the basis that
its probe returned nothing.

### Report integrity

Each report embeds a SHA-256 of its own delivered bytes. A report whose content
has been altered no longer matches its signature. That makes the report suitable
to hand to a third party who needs to know it is the one you produced.

### Running it

Menu key `H`, or directly, from an administrator PowerShell:

```powershell
.\SCRIPTS\Compliance\Invoke-ANSSIReport.ps1 -Client "Customer name"
```

It reuses Security Scan, PC Health and Network Repair results less than 12
hours old and runs whichever is missing, then evaluates the 42 rules and writes
the report to `REPORTS\`. It reads the machine and changes nothing.

| Option | Effect |
|--------|--------|
| `-Refresh` | run the three collections again, whatever their age |
| `-MaxAgeHours <n>` | accept results up to that old |
| `-Client <name>` | keep this customer's history in its own folder, `REPORTS\Fleet-<Client>\` |
| `-Language fr` or `en` | language of the report |
| `-NoPdf` | HTML only |
| `-Anonymize` | also write a version to share, without the names |

Without administrator rights the encryption, accounts and audit policy cannot be
read; the report then names those rules as not verified.

**The PDF** is printed by Microsoft Edge, or Google Chrome when Edge is missing.
To use a browser carried on the stick, set `KIVIGI_PDF_BROWSER` to the full path
of its executable. When no browser can print, the HTML report is still written.

### What a report says about the workstation

The report names the workstation: computer name, serial number, model, Windows
version, domain or Microsoft Entra ID organisation when it is joined to one, and
the names of the customer and technician you typed. It never contains passwords,
BitLocker recovery keys, the content of personal files, or IP and MAC addresses.

### The anonymised version

`-Anonymize`, or `Y` when key `H` asks, also writes a second version to
`REPORTS\Anonymised\`. The full version stays with the customer; the second one is
for a supplier, a forum or a tender.

| Replaced or removed | Kept |
|---------------------|------|
| computer name, serial number, domain, organisation, customer, technician | the state of the 42 rules and the findings fingerprint |
| names of shared folders, VPN connections, proxy servers, devices | model, Windows version, date of the reading |

The same workstation keeps the same label (`Workstation A`) from one report to
the next. The labels are matched to the real names in `REPORTS\report-labels.json`.
**Do not send that file.**

What is kept can still identify a workstation in a small fleet, so give this
version only to people who need it. If one of the original names is still found
in the finished document, nothing is written and the command says so.

---

## Snapshot and diff

The compliance engine has a second mode that answers a different question: **what
changed on this machine?**

```powershell
# Before your work
.\SCRIPTS\Core\Invoke-ComplianceDiff.ps1 -Mode Before

# ... perform the intervention ...

# After: takes the second snapshot and produces the diff
.\SCRIPTS\Core\Invoke-ComplianceDiff.ps1 -Mode After
```

A snapshot covers **16 categories** -- services, registry, scheduled tasks,
firewall, local users, software, listening ports, certificates, startup items,
SMB shares, BitLocker, Defender, WMI persistence, hosts file, environment, and
drivers.

Changes are classified as Improvement, Regression, Neutral or Suspicious, mapped
to **MITRE ATT&CK techniques** where they match a known pattern, and given a risk
score. A rollback script is generated alongside.

**This is the tool that proves an intervention did what it claimed** -- and, more
usefully, that it did nothing else.

With an API key configured, the diff is also narrated in prose. Without one, the
same classification runs on local rules and says so.

### Other modes

```powershell
-Mode Diagnose   # verify configuration and AI connectivity, change nothing
-Mode Compare    # diff two existing snapshot files
-NoAI            # force local rules even when a key is present
```

---

## Diagnostics

**PC Health (1)** -- CPU, memory, disk, temperatures, event log errors, uptime,
pending reboots. The first thing to run on a machine someone says is "slow".

**Network Repair (2)** -- adapters, DNS, DHCP, gateway reachability, proxy
configuration, Wi-Fi encryption. Repairs are offered, never automatic.

**Security Scan (3)** -- Defender status, firewall profiles, UAC, BitLocker,
SMBv1, credential exposure, autologon, LSA protection.

**Disk Analysis (4)** -- SMART attributes, partition layout, free space, volume
health. A failing disk explains most "slow computer" tickets, so run this early.

Each writes an HTML report to `REPORTS\` and a JSON sidecar to `LOGS\`. **The
JSON is what the compliance engine consumes**, which is why running the
diagnostics before the compliance report produces a more complete result.

The compliance report uses only the sidecars of the machine it is built on
(file name and `Hostname` must match, and on that machine the PC Health serial
must match too). A stick that has visited ten machines therefore never mixes
them. A probe that has not run on this machine is shown as **MISSING** on the
console and named in the report's provenance section; its rules are not
verified. To build the report for another machine from a collected `LOGS\`
folder, pass `-ComputerName <name>` to `Build-ANSSIData.ps1`.

---

## Deployment tools

**Software Deployment (5)**, **Azure AD Join (6)**, **GlobalProtect VPN (7)** --
guided workflows for provisioning tasks, aimed at repeatability rather than
speed. Each records what it did so the run can be audited later.

---

## Playbooks

Two different things share the word "playbook".

**Workflow playbooks** (`PLAYBOOKS\*.json`, menu key `P`) chain several engines
into one operation -- `hardware-audit`, `security-hardening`,
`new-hire-deployment`, `routine-maintenance`, `malware-remediation`.

**Remediation playbooks** (`PLAYBOOKS\remediation\RB-*.md`) are written
procedures for a technician to follow, each covering one fix: how to verify the
condition, the steps, the rollback, and what to do when it does not hold. These
are what the AI cites when it recommends a fix, and the citation is validated --
the toolkit will not let a recommendation reference a procedure that does not
exist.

Read `PLAYBOOKS/remediation/SCHEMA.md` before writing one.

---

## AutoFix

**AutoFix (A)** lists the fixes this machine needs; you choose them and confirm
once before they are applied.

**AutoFix Plan-Before-Execute (N)** does the same but produces a risk analysis
per fix *first* -- what it will change, what could break, how to revert -- and
records the whole decision trail. Use this one on a machine you do not own, or
where you will need to explain the intervention afterwards.

Neither changes anything without an explicit confirmation.

### Undoing a fix

Before each change, both tools write the previous state of the settings they are
about to change to `REPORTS\Undo` on the stick, including when a setting did not
exist. If that state cannot be read or written, the fix is not applied.

**Undo AutoFix (U)** puts exactly that state back, last fix first, then reads the
machine again to confirm it. To see what it would do without changing anything:

```powershell
.\SCRIPTS\Core\Invoke-AutoFixUndo.ps1 -List
.\SCRIPTS\Core\Invoke-AutoFixUndo.ps1 -FixId SEC-005
```

It refuses, and changes nothing, when there is no record, when the record is
damaged or was modified, and when it belongs to another PC. The PC is recognised
by its Windows installation and its hardware, not by its name. A setting that
someone changed again after AutoFix is shown and left alone.

What it cannot do:

- Some fixes cannot be undone, and AutoFix lists them before you confirm:
  antivirus activation and signatures, automatic logon (the stored password is
  erased, and no copy is kept), clock and DNS cache, network stack reset, and
  deleted files.
- LSA protection (SEC-011): Windows can lock it in the firmware of a PC with
  Secure Boot. The setting goes back, but the protection may stay on until
  Microsoft's LSA Protected Process Opt-out tool is used.
- Microsoft Defender does not say whether a setting was never set or was set to
  its default value. Undo restores the value it reported.
- `Rollback_*.ps1` files written by AutoFix up to v0.17.0 hold standard values,
  not the previous values of the PC. Do not rely on them.

A record contains the PC name, the technician name and the previous values.
Passwords are never recorded.

---

## Reporting

**Incident Report (8)** -- a structured HTML report for a specific incident,
combining findings with your own narrative.

**Dashboard (D)** -- a single self-contained HTML file summarising the latest
snapshots. Openable anywhere, no server.

**Fleet Report (F)** -- rolls up the last 90 days across every machine whose
snapshots are on the stick. This is how a recurring fault across a fleet becomes
visible when each individual machine looked unremarkable.

---

## Portable tools (T)

Launches third-party utilities carried on the stick -- HWiNFO64,
CrystalDiskInfo, Nmap, Wireshark, Sysinternals, NirSoft. They are not part of
Kivigi and carry their own licences; the menu is a convenience for tools a
field technician already uses.

---

## What gets written where

| Location | Contents | Safe to delete |
|----------|----------|----------------|
| `REPORTS\` | HTML and PDF reports | Yes |
| `LOGS\` | Run logs, JSON sidecars, snapshots | Yes, but you lose diff history |
| `REPORTS\Fleet\` | Fleet scan history and dashboards | Yes, but you lose the fleet's history |
| `LOGS\ai-audit.jsonl` | One record per AI call | Yes, but it is your cost and usage evidence |

**On the target machine: nothing.** No registry keys, no services, no scheduled
tasks, no files outside the report path you chose.

---

## Working without AI

Everything above works with no API key and no network. The AI adds narration,
severity ranking and remediation guidance on top of findings that are computed
deterministically either way.

**The AI never decides compliance.** The 42 rule evaluations come from observed
system state via deterministic code. The model describes and prioritises; it
does not score.

Force local-only with `-NoAI` on any script.

---

## NIS2 and ISO/IEC 27001

The ANSSI report also reads its findings against NIS2 Article 21(2) and
ISO/IEC 27001:2022 Annex A, as technical posture, not compliance. See
[MULTI-FRAMEWORK.md](MULTI-FRAMEWORK.md); `-Frameworks none` turns it off.

## Fleet drift

Every ANSSI scan is also filed in `REPORTS\Fleet\`. Launcher option **R**
builds a dashboard comparing machines and their scans over time, and
`-Anonymize` makes a version that can be shared. See [FLEET-DRIFT.md](FLEET-DRIFT.md).

## Language

Set `Language` in `CONFIG\technician.json`, or per run:

```powershell
.\Kivigi-Launcher.ps1 -Language en
```

French and English are complete and kept at parity -- a test asserts neither
language has a key the other lacks, so a partially translated report cannot
ship.

---

## Related

- `DOCS/INSTALL.md` -- deployment and configuration
- `DOCS/ARCHITECTURE.md` -- how the pieces fit together
- `DOCS/AI-INTEGRATION.md` -- AI configuration, cost controls, audit log
- `PLAYBOOKS/remediation/SCHEMA.md` -- writing remediation playbooks
