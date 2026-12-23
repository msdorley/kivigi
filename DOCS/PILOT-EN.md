# Kivigi Pilot

**Portable Windows field toolkit for work on the machine in front of you**

Product version: see `CONFIG/version.json` · Licence: Apache 2.0
Companion document in French: `DOCS/PILOT-FR.md`

---

## 1. What this is

Kivigi runs from a USB stick and puts sixteen tools in the hands of the
technician standing at a machine: PC health, disk and SMART, network repair,
security posture, software deployment, directory join, VPN setup, a
before/after snapshot with a rollback script, incident report, 90-day fleet
report, remediation playbooks, guided self-healing, and a per-machine
compliance report.

**Nothing is installed on the machine being examined, nothing leaves it, and
everything works offline.** The console and the reports are available in
English and French (`-Language en` or `fr`, or `Language` in
`CONFIG\technician.json`).

### The compliance report

- **ANSSI hygiene:** the 42 rules of the ANSSI *Guide d'hygiène informatique*,
  as a paginated report in French or English, with an attestation page to sign.
- **The same findings read against NIS2 and ISO/IEC 27001:**
  the ten points of NIS2 Article 21(2), with the sections of Implementing
  Regulation (EU) 2024/2690 behind each, and the 40 ISO/IEC 27001:2022 Annex A
  controls that at least one ANSSI rule backs. The other 53 are named as not
  covered. `-Frameworks none` gives the ANSSI-only report. Details:
  `DOCS/MULTI-FRAMEWORK.md`.

Regulation 2024/2690 names managed service providers explicitly, so an MSP is
concerned twice: for its customers, and for itself.

### What sets it apart

Field tools answer *pass* or *fail*. When a probe cannot run, when the hardware
is absent, or when the answer needs human judgement, they pick one anyway and
move on.

Kivigi has a third verdict, and it is the reason to use it.

| Verdict | Meaning |
|---------|---------|
| **Verified** | The control was observed directly. |
| **Partially verified** | Evidence is incomplete: probe unavailable, hardware absent, or human judgement required. |
| **Out of scope** | Not something an endpoint examination can establish. |

A machine with no TPM cannot demonstrate hardware-backed authentication. Calling
that a pass is false; calling it a failure implies a defect that is not there.
A machine is never reported compliant because a probe returned nothing.

### Where that discipline stands today

The compliance module applies it in full, across all 42 rules and in the
NIS2 / ISO reading. **The other engines do not yet**: they still show a binary
result. Bringing them under the same contract is planned work, and your
feedback decides the order.

---

## 2. What the pilot asks of you

| | |
|---|---|
| **Duration** | Six weeks, on real interventions |
| **Volume** | At least twenty machines, at two or more of your customers. Below that the spread of configurations is too narrow to learn anything |
| **Tools** | Use the ones that serve you, not the ones we put forward. If you never open the compliance module, that is a result, not a failed pilot |
| **Customer report** | If compliance is part of what you sell: at least one ANSSI + NIS2/ISO report handed to a customer. A report that satisfies its author and one that survives a customer's scrutiny are different objects |
| **Feedback** | A 20-minute mid-point call and a final questionnaire (15 minutes). The questions are in section 6 |
| **Commitment** | None: no exclusivity, no obligation to continue, no public reference. Stop whenever you like, without giving a reason |

---

## 3. What you get

- **The full product**, nothing held back. It is Apache 2.0: you may already
  use it commercially, including to bill your services. What the pilot adds is
  direct access to the author.
- **Named support** by email, within 48 business hours.
- **Your fixes first**, ahead of the rest of the roadmap.
- **Reports in your colours, free:** set the name and colour in
  `CONFIG/brand.json`. The provenance page then notes that the report is built
  with Kivigi. The self-test lists the edited file under *Customised
  files* and still reports the stick as verified.
- **A say in the commercial offer.** Signing reports under your own company's
  identity will be paid. Its price and form are not set: the pilot is also how
  they are set, with you. Terms for later commercial use are in
  `COMMERCIAL-LICENSING.md`; they do not condition this pilot.
- **Your findings recorded in the changelog**, if you want them to be and in
  whatever form you choose, including anonymously.

---

## 4. Protocol

1. **Extract** the release archive onto a USB stick. No installation.
2. **Launch** `Kivigi-Launcher.ps1` and run the self-test. It must report
   **READY**: it checks the SHA-256 of every shipped file against the release
   manifest. If it reports caveats, send us that output before going further;
   that is already a pilot result.
3. **Carry the stick on your jobs** for six weeks and use it wherever it earns
   its place. We are not prescribing an order: what you reach for unprompted
   tells us more than a guided tour would.
4. **If compliance is relevant to you**, on each machine: collect with
   SecurityScan, PCHealth and NetRepair, then build the report on that same
   machine (`Build-ANSSIData.ps1`, then `Invoke-ANSSIDiagnostic-POC.ps1`).
   Complete the attestation page and hand it to a customer under your normal
   conditions.

Allow roughly ten to fifteen minutes per machine for the full compliance chain,
most of it automatic collection. The other tools stand alone.

### One report, one machine

A stick keeps the logs of every machine it has visited. The report uses
only the logs of the machine it is built on (file name and recorded
hostname must match, and the PC Health serial must match too). If a probe has
not run on that machine, the console says **MISSING** and the report's
provenance page names it: its rules are not verified, and nothing is borrowed
from another machine. Re-run the probe and rebuild the report.

### Data confidentiality

Diagnostics and reports are **entirely local**. No telemetry. You send us
reports only if you choose to, anonymised if you prefer.

The toolkit also carries AI-assisted analysis features, which transmit a
configuration summary to an external provider. **They activate only if you
configure an API key yourself**: with no key, they do not run. For a pilot, we
recommend not configuring one.

---

## 5. What the product does not establish

This section matters as much as the ones before it. A pilot that discovers these
limits in front of a customer is a failed pilot.

- **Technical posture, not compliance.** No endpoint scan makes an
  organisation NIS2-compliant or ISO/IEC 27001-certifiable. The report says so
  at the top of that section: the mapping is Kivigi's own reading of the
  texts, rated by confidence, not an official correspondence table.
- **Not an ANSSI certification or qualification.** ANSSI alone issues those.
  The project has no affiliation with ANSSI: no accreditation, partnership or
  approval. The *Guide d'hygiène informatique* is a public document; the
  report refers to it.
- **Sixteen of the forty-two rules are out of scope by design**: training, HR
  procedures, network architecture, governance. A single machine cannot attest
  them.
- **The third verdict is complete in the compliance module only.** The other
  engines still show a binary result.
- **A report describes one machine at one moment.** Any later configuration
  change invalidates the finding. The report dates each of its sources and
  flags any collection older than thirty days.
- **The scripts are not code-signed yet** (planned for a coming release). Stick
  integrity is checked by the self-test against the release manifest.

---

## 6. The feedback we want

Six questions. Answer briefly; short and blunt beats an evaluation report.

1. **Which tools did you actually use, and which did you never open?**
   *The question that matters. A tool nobody opens does not exist.*
2. Was there a moment when the tool told you it could not reach a conclusion?
   Did that help, or irritate?
3. What did you have to do with another tool because this one did not do it, or
   did it badly?
4. If you handed a compliance report to a customer: what did they say, and did
   the NIS2 / ISO reading help the conversation?
5. Across twenty jobs, how many times would you have picked the stick up again
   if it had not been provided?
6. Would you pay to sign reports under your own identity? How much, and for
   which customers?

Any format: email, document, or a twenty-minute call if you prefer.

---

## 7. Contact and what follows

Ousman Dorley — <170084095+msdorley@users.noreply.github.com>

Defects and requests: the project's repository, or direct email during the
pilot. Source and documentation: https://github.com/msdorley/kivigi
