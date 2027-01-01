# Kivigi

**A portable Windows field toolkit that runs from a USB stick.** Diagnose,
repair and document the machine in front of you, without installing anything
on it.

[![Tests](https://github.com/msdorley/kivigi/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/msdorley/kivigi/actions/workflows/tests.yml)
[![Release](https://img.shields.io/github/v/release/msdorley/kivigi)](https://github.com/msdorley/kivigi/releases/latest)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1-blue.svg)](#requirements)
[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)

Kivigi is for field technicians and managed service providers. It covers
hardware and disk diagnostics, network repair, security posture, software
deployment, directory enrolment, VPN setup, guided fixes, incident and fleet
reports, and a compliance report you can hand to a client.

The core diagnostics and reports work offline, in English and French.

[Quick start](#quick-start) ·
[What it does](#what-it-does) ·
[Compliance report](#the-compliance-report) ·
[Requirements](#requirements) ·
[Documentation](#documentation) ·
[Limits](#what-kivigi-is-not)

---

## Why Kivigi

Many field tools report only pass or fail. When a probe cannot run, the
hardware is missing, or the answer needs human judgement, they pick one of the
two and move on.

The Kivigi compliance report does not. Each rule gets one of three verdicts:

| Verdict | Meaning |
|---------|---------|
| **Verified** | The toolkit observed the control directly |
| **Partially verified** | The control is not fully established. The report says whether it found a gap, saw only part of the answer, or could not read the setting |
| **Out of scope** | An endpoint scan cannot assess it: staff training, HR procedures, physical security |

A machine with no TPM cannot demonstrate hardware-backed authentication.
Calling that a pass is false, and calling it a failure implies a defect that is
not there. A probe that returns nothing never counts as a pass.

The security, network and PC health diagnostics follow the same idea: a check
that could not be read can be shown as **Undetermined**. Not every tool does
this yet.

---

## Quick start

Download the zip from the
[latest release](https://github.com/msdorley/kivigi/releases/latest), then open
Windows PowerShell as administrator. Replace `E:\` with your USB drive.

```powershell
# 1. Extract the release to the root of the USB stick
Expand-Archive .\kivigi-v0.17.0.zip -DestinationPath E:\ -Force

# 2. Check the stick before you rely on it
powershell.exe -ExecutionPolicy Bypass -File E:\SCRIPTS\Core\Test-Installation.ps1

# 3. Start the launcher
powershell.exe -ExecutionPolicy Bypass -File E:\SCRIPTS\Kivigi-Launcher.ps1
```

The self-test reports **READY** or names what is wrong. Run it again on any
stick copied from another stick.

Full instructions: [DOCS/INSTALL.md](DOCS/INSTALL.md)

---

## What it does

| Area | What you get |
|------|--------------|
| **Diagnostics** | PC health, network, security posture, disk and SMART. Each writes an HTML report |
| **Guided fixes** | You choose the fixes and confirm before they run. A plan-first mode shows the risks of each fix and keeps a record of your decisions |
| **Snapshot and diff** | The state of the machine before and after your work, across 16 categories, from services and registry to drivers and WMI persistence |
| **Deployment** | Guided software installation, Azure AD (Entra ID) join and VPN setup |
| **Playbooks** | Ready-made sequences for hardware audits, new-hire setup, routine maintenance, security hardening and malware remediation |
| **Reports** | Incident report, single-file dashboard, and a 90-day fleet report |
| **Fleet drift** | Compliance results compared across machines and over time |

**Snapshot and diff** shows what an intervention changed within those 16
categories, and what it left alone. Changes are classified and, where they
match a known pattern, mapped to MITRE ATT&CK techniques. Kivigi also writes a
rollback script for the changes it knows how to reverse. Review that script
before you run it.

Full tour: [DOCS/USING.md](DOCS/USING.md)

---

## The compliance report

Kivigi assesses a machine against the 42 rules of the ANSSI
*Guide d'hygiène informatique*, the IT hygiene guide published by the French
national cybersecurity agency. The result is a paginated report in French or
English, as HTML and PDF, with a signature page.

- **26 rules** are assessed on the machine. The other **16** are organisational
  or architectural, and the report lists them as out of scope.
- The same findings are also read against **NIS2 Article 21(2)** and
  **ISO/IEC 27001:2022 Annex A**, as technical posture and not as a compliance
  statement. See [DOCS/MULTI-FRAMEWORK.md](DOCS/MULTI-FRAMEWORK.md).
- Each report carries a SHA-256 fingerprint, so you can check a copy against
  the content it was issued with.

In the launcher, started as administrator on the machine you are assessing,
choose *ANSSI report* (key **H**). It collects what is missing, evaluates the rules and writes the
report. The same thing from Windows PowerShell:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
Set-Location E:\

# -Language fr for French
.\SCRIPTS\Compliance\Invoke-ANSSIReport.ps1 -Client "Customer name" -Language en
```

Add `-Anonymize` to also get a version to share, with the names replaced by
labels. See [DOCS/USING.md](DOCS/USING.md#the-anonymised-version).

---

## Requirements

| Requirement | Details |
|-------------|---------|
| **Operating system** | Windows 10 or 11, any edition |
| **PowerShell** | Windows PowerShell 5.1, included with Windows. PowerShell 7 is not needed |
| **Rights** | Administrator for most diagnostics |
| **Network** | Not required for the core diagnostics and reports. Software downloads, directory join, VPN and the optional AI features need a connection |
| **Hardware** | Any Windows PC, whatever the make or model |

Nothing extra to install: no additional runtime, no agent and no service.

---

## Data and privacy

- **No telemetry.** Kivigi does not send diagnostic results or usage data
  anywhere unless you turn on the AI features.
- **Results stay on the stick.** Reports and logs are plain files that you can
  read, compare and delete. There is no database.
- **No background components.** The toolkit does not install itself on the
  machine. Fixes and deployment tools do change it, because that is their job,
  and only when you choose them.
- **Some tools use the network.** Network repair contacts public test addresses
  to check connectivity, software deployment can download installers, and the
  HTML dashboard loads its fonts from Google when it is opened online.

Reports describe the weaknesses of a named machine. Store and share them
accordingly.

---

## Optional: AI assistance

AI is off until you add an Anthropic API key. It can then explain a before and
after comparison, assess the risks of a fix before you apply it, and, on
request, summarise fleet drift.

- **Nothing depends on it.** With no key, no network or a failed call, Kivigi
  uses its local rules.
- **It never decides compliance.** The 42 rule verdicts come from deterministic
  code that reads the state of the machine.
- **Costs are capped.** Spending limits are checked before anything is sent,
  and every call is recorded in a local log.
- **Know what is sent.** A comparison sends the machine name, the technician
  name, the ticket number and up to 30 changes. A fix assessment sends the
  proposed fix, the machine name and basic system details. The fleet summary is
  checked for machine identifiers first, and is not sent if any are found.

Configuration, limits and the call log:
[DOCS/AI-INTEGRATION.md](DOCS/AI-INTEGRATION.md)

---

## What Kivigi is not

- **Not certified or endorsed by ANSSI.** Kivigi is an independent
  implementation of a published guide. See [NOTICE](NOTICE).
- **Not a guarantee of compliance.** It reports what it observed on one machine
  at one moment. Many rules depend on people and processes that no scan can see.
- **Not tamper-proof.** The SHA-256 fingerprint shows whether a report matches
  its content. Someone who rebuilds the report can also rebuild the fingerprint.
- **Not code-signed yet.** The self-test checks every file in a release against
  its SHA-256 manifest.

---

## Quality

Every pull request and every change to `main` runs the full test suite on
Windows PowerShell 5.1. For v0.12.0 that was 1,226 tests: 1,225 passed and 1 is
skipped on purpose. The suite needs no network and no API key.

It covers the compliance rules with fixed cases and randomised input, keeps
English and French complete, and checks that no API key reaches a log.

Details: [DOCS/TESTING.md](DOCS/TESTING.md)

---

## Documentation

| Document | What it covers |
|----------|----------------|
| [Installation](DOCS/INSTALL.md) | Preparing and configuring a stick |
| [Using Kivigi](DOCS/USING.md) | What each tool does and when to use it |
| [NIS2 and ISO/IEC 27001](DOCS/MULTI-FRAMEWORK.md) | How the findings map to both frameworks |
| [Fleet drift](DOCS/FLEET-DRIFT.md) | Comparing machines over time |
| [AI integration](DOCS/AI-INTEGRATION.md) | Setup, cost limits and call log |
| [Pilot programme](DOCS/PILOT-EN.md) ([français](DOCS/PILOT-FR.md)) | Trying Kivigi on real jobs |
| [Architecture](DOCS/ARCHITECTURE.md) | How it fits together, and why |
| [Extending](DOCS/EXTENDING.md) | Adding tools, rules, playbooks and languages |
| [Testing](DOCS/TESTING.md) | How the test suite works |
| [Changelog](CHANGELOG.md) | What changed in each release |
| [Versioning](VERSIONING.md) | What the version number covers |

---

## Contributing and support

- Questions and bugs: [open an issue](https://github.com/msdorley/kivigi/issues)
- Contributions: [CONTRIBUTING.md](CONTRIBUTING.md)
- Security problems: report them privately, as described in
  [SECURITY.md](SECURITY.md)

---

## Project status

Kivigi is at **v0.17.0** and has not reached 1.0. Report formats, verdicts,
script parameters and the folder layout are treated as a public contract, and
breaking changes are called out in the [changelog](CHANGELOG.md). See
[VERSIONING.md](VERSIONING.md).

---

## Licence

[Apache License 2.0](LICENSE). You may use, modify and redistribute the code,
including commercially. The licence does not grant rights to the Kivigi name.
See [NOTICE](NOTICE).
