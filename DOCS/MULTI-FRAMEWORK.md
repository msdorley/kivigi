# NIS2 and ISO/IEC 27001 in the ANSSI report

Kivigi - Phase 8.1 (from design 6.2)

The ANSSI report reads the same 42 findings against two more frameworks:
NIS2 and ISO/IEC 27001. This page explains what that section says and what it
does not, so it can be put in front of a customer.

---

## What it is, and what it is not

**It is a technical posture.** Each ANSSI rule that Kivigi evaluates on a
workstation also speaks to NIS2 and ISO/IEC 27001 requirements. The report
shows where the findings of this machine land.

**It is not a compliance statement.** No endpoint scan can declare an
organisation NIS2-compliant or ISO/IEC 27001-certifiable. Both frameworks are
mostly about governance, processes and people. The report opens the section
with that disclaimer, and it should not be cut out of a report sent to a
customer.

## Running it

The section is on by default. From the stick:

```powershell
.\SCRIPTS\Compliance\Build-ANSSIData.ps1
.\SCRIPTS\Compliance\Invoke-ANSSIDiagnostic-POC.ps1 -DataFile .\REPORTS\report-data.json
```

| `-Frameworks` | Result |
|---|---|
| *(not given)* | NIS2 and ISO/IEC 27001 |
| `nis2` | NIS2 only |
| `iso27001` | ISO/IEC 27001 only |
| `none` | ANSSI only, as before v0.9.0 |

If the framework data cannot be read, the report says so in the console,
leaves the section out, and is written as usual.

## Reading the section

**NIS2, Article 21(2), points a to j.** Article 21(2) of Directive (EU)
2022/2555 lists ten areas of cybersecurity risk-management measures. For each
point the report gives:

- the **posture** (see below)
- the **ANSSI rules** behind it. A rule in bold was assessed on this machine;
  the others are organisational and outside what a workstation shows.
- the sections of the **Annex to Implementing Regulation (EU) 2024/2690** that
  detail the point. That Regulation binds digital service providers, managed
  service providers (MSPs) and managed security service providers (MSSPs)
  among them. For other entities it is the most concrete published reading of
  Article 21, and it is cited as such.
- the **confidence** of the mapping

**ISO/IEC 27001:2022, Annex A.** The report lists the 40 Annex A controls
that at least one ANSSI rule backs, with the same columns. It then names the
other 53, grouped by why the scan does not cover them: organisational
processes, physical security, development practice, or not observable on a
single workstation. Certification also depends on clauses 4 to 10 of the
standard, which are about the management system and are not in the scan at
all.

### Posture

| Posture | Meaning |
|---|---|
| **Issue** | At least one rule behind it observed a defect on this machine |
| **Partial** | No defect, but something is missing or remains to be checked |
| **Nothing found** | Every rule that could be assessed found nothing |
| **Not assessed** | No rule behind it could be observed on this machine |

"Nothing found" is only as wide as the rules behind it. A control backed by
one firewall rule and marked "nothing found" says the firewall is right, not
that network security is.

A rule the probe could not observe (shown as "blind" elsewhere in the report)
never makes a control "nothing found". Only an observation can.

### Confidence

| Confidence | Meaning |
|---|---|
| **High** | The ANSSI rule covers the substance of the requirement |
| **Medium** | The ANSSI rule covers one part of a broader requirement |

When several rules back one control, the weakest of the ones that were
assessed sets the confidence.

## Where the mapping lives

| File | Content |
|---|---|
| `CONFIG/frameworks/nis2.json` | Article 21(2) points a to j; the Regulation 2024/2690 Annex sections each one owns |
| `CONFIG/frameworks/iso27001.json` | The 93 controls of Annex A, with theme and gap category |
| `CONFIG/frameworks/cross-references.json` | R1 to R42, each with its NIS2 points, Regulation sections, ISO controls and confidence |
| `CONFIG/lang/*.json`, key `frameworks` | Short names of every point, section and control, in French and English |

The names are **Kivigi paraphrases**. The binding texts are the Official
Journal of the European Union (Directive 2022/2555, CELEX 32022L2555;
Regulation 2024/2690, CELEX 32024R2690) and the ISO standard, which is
copyrighted and is not reproduced. Each data file records its sources and the
date they were read.

`tests/audit/Audit-FrameworkCoverage.Tests.ps1` holds the mapping to its claim:

- all 42 rules are mapped once each
- every control and section named exists
- a cited Regulation section belongs to the cited Article 21(2) point
- Annex A has its 93 controls
- every label exists in both languages
- coverage stays above the design floor

## Changing a mapping

Edit `cross-references.json` and run the fast tests. Raise a confidence only
when the ANSSI rule really covers the substance of the requirement. A mapping
that says too much is worse than a gap, because a customer will rely on it.
