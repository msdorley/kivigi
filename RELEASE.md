# Release process

Kivigi - Phase 6, Stream 6.4 (6.4-D12)

How a release is cut. Written as a checklist because releases are cut
infrequently, which is exactly when steps get forgotten.

Read `VERSIONING.md` first to decide which number you are cutting.

---

## 1. Before you start

A release is only worth cutting from a tree that is already green. If the suite
is red or `main` has uncommitted work, stop here.

```powershell
git checkout main
git pull
git status              # must be clean
.\tests\Run-AllTests.ps1
```

All tests pass, or the release does not happen. There is no "known failure we
will fix after shipping" -- that is how a known failure becomes a shipped one.

---

## 2. Decide the version

| Question | Answer |
|----------|--------|
| Did a published schema lose or rename a field? | MAJOR (MINOR while pre-1.0) |
| Did a script parameter change meaning? | MAJOR (MINOR while pre-1.0) |
| New engine, language, playbook, or optional parameter? | MINOR |
| Only fixes and translations? | PATCH |

**Then ask the question SemVer does not**: can this release change a rule's
verdict on unchanged hardware? If yes, it needs a named changelog entry saying
which rule and in which direction, regardless of the number you chose.

---

## 3. Update the changelog

Move `[Unreleased]` to the new version heading with today's date, and open a
fresh `[Unreleased]` above it.

Write entries from **merged pull requests**, not from memory:

```powershell
git log --merges --pretty=format:"%ad | %s" --date=short v0.5.2..HEAD
```

Include what was fixed, in the words a customer would use. A changelog listing
only additions reads as marketing and gets skimmed; one that names a defect
honestly gets read.

Update the comparison links at the bottom of the file.

---

## 4. Check the version string everywhere

The version appears in several places, and one disagreeing with the others is
the kind of detail an evaluator notices.

- [ ] `CHANGELOG.md` heading
- [ ] Release zip filename
- [ ] Git tag
- [ ] GitHub release title
- [ ] `DOCS/INSTALL.md` deployment example
- [ ] Report footer, if it carries a version

---

## 5. Verify the tree

```powershell
.\TOOLS\Apply-LicenseHeaders.ps1        # stamps anything new; idempotent
.\tests\Run-AllTests.ps1                # green, including Slow audits
.\SCRIPTS\Core\Test-Installation.ps1    # must report READY
```

Then check by hand for things no test covers:

- [ ] No `.bak`, `.tmp` or scratch files in the tree
- [ ] `REPORTS\` and `LOGS\` empty of real machine data
- [ ] `CONFIG\technician.json` carries **no API key and no real name**
- [ ] `LICENSE` and `NOTICE` present at root
- [ ] No absolute developer paths in any deployed script (audit A5 covers this, but look anyway)

**The configuration check is the one that matters most.** A release zip
containing a live API key is an incident, and it is exactly the kind of thing
that gets missed because the file is normally correct on the developer's machine.

---

## 6. Build the release zip

Build it from a **clean checkout**, never from the working tree. A working tree
carries editor artifacts, stale reports and local configuration; a fresh clone
carries only what is committed.

```powershell
$ver = 'v0.6.0'
$stage = "$env:TEMP\kivigi-$ver"
Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue

git clone --depth 1 --branch $ver . $stage
Remove-Item "$stage\.git" -Recurse -Force

# The stick does not need the test suite or the developer tooling.
Remove-Item "$stage\tests"           -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item "$stage\schemas"         -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item "$stage\SCRIPTS\Archive" -Recurse -Force -ErrorAction SilentlyContinue

# Sign every deployed script (7.3-D1). Azure Artifact Signing: sign in
# first (az login); metadata.json names the account and certificate profile
# and stays off the stick. See "Signing" below for the one-time setup.
.\TOOLS\Invoke-ReleaseSigning.ps1 -Root $stage -Mode ArtifactSigning `
    -SignToolPath $signtool -DlibPath $dlib -MetadataPath $signingMetadata

# Last step before compressing: a SHA-256 for every shipped file (7.3-D2).
# Anything that changes a file after this, signing included, must come first.
.\TOOLS\New-ReleaseManifest.ps1 -Root $stage -Version $ver

Compress-Archive -Path "$stage\*" -DestinationPath ".\kivigi-$ver.zip" -Force
```

Note that `TOOLS\PowerShellModules\` stays. It carries the offline Pester bundle,
which is what makes the suite runnable air-gapped by anyone who later clones the
repository.

**`SCRIPTS\Archive\` must be stripped here, and this is not cosmetic.** The A5
machine-path audit excludes the `Archive\` tree and any `Patch-`/`Debug-`/`Apply-`
utility, and justifies that exclusion in its own printed scope by stating they are
never part of the deployed set. If the build does not remove them, that statement
is false and A5 passes over code that reaches customers.

The two exclusion lists -- what A5 declines to audit, and what this build removes
-- must stay identical. `Audit.Repo.Tests.ps1` asserts exactly that, so the pair
cannot drift apart silently.

### Signing (one-time setup, 7.3-D1)

Signed scripts run under `RemoteSigned` and `AllSigned`, so customers no
longer have to bypass their execution policy. The route is **Azure Artifact
Signing** (decided 2026-12-13): the key stays in Azure, there is no token to
lose, and every signature is timestamped so it outlives the certificate.

1. An Azure subscription, an Artifact Signing account and a certificate
   profile for the business entity (identity validation takes a few
   business days; individuals outside the US and Canada are not eligible).
2. The Windows SDK SignTool (10.0.2261.755 or later) and the Artifact
   Signing dlib, both x64. Set `$signtool` and `$dlib` to their paths.
3. A `metadata.json` outside the repository, `$signingMetadata`:

   ```json
   { "Endpoint": "https://weu.codesigning.azure.net",
     "CodeSigningAccountName": "<account>",
     "CertificateProfileName": "<profile>" }
   ```

   The endpoint must match the account's region (West Europe shown).

`Invoke-ReleaseSigning.ps1` refuses to sign a repository checkout, checks
every file is signed afterwards, and stops the release if signing ever
broke the ASCII and no-BOM laws (A1, A2).

**Test once on a genuinely offline machine** before the first signed
release: run the launcher from the stick with networking disabled and
record whether signature or revocation checking delays or blocks it.
Write the result into `DOCS/INSTALL.md`; it decides what we may claim
about air-gapped use.

### Verify the artifact

Extract it somewhere clean and treat it as a customer would:

```powershell
Expand-Archive .\kivigi-v0.6.0.zip -DestinationPath $env:TEMP\kivigi-verify
& "$env:TEMP\kivigi-verify\SCRIPTS\Core\Test-Installation.ps1"
```

It must report **READY**, with a `Release manifest` line saying every file
matches. If it does not, the zip is wrong -- not the self-test.

- [ ] Self-test reports READY from the extracted zip, `Release manifest` OK
- [ ] `Get-AuthenticodeSignature .\SCRIPTS\Kivigi-Launcher.ps1` reports `Valid`
- [ ] `Get-ChildItem -Recurse -Filter *.json | Select-String 'sk-ant'` finds nothing
- [ ] A French report renders with correct accents from the extracted copy

---

## 7. Tag and publish

```powershell
git tag -a v0.6.0 -m "Kivigi v0.6.0"
git push origin v0.6.0
```

Create the GitHub release against that tag. Attach the zip. Paste the changelog
section verbatim -- release notes that paraphrase the changelog eventually
diverge from it.

---

## 8. Deploy to a real stick, and use it

```powershell
Expand-Archive .\kivigi-v0.6.0.zip -DestinationPath E:\ -Force
E:\SCRIPTS\Core\Test-Installation.ps1
```

Then run a full compliance report on real hardware and read it end to end.

**This step is not ceremony.** The self-test verifies structure; only a real run
catches a report that renders with a broken section, a locale that falls back
silently, or an evaluator that degrades where it should not. A release that has
never been run from the medium it ships on has not been tested the way it will
be used.

- [ ] Launcher opens
- [ ] Compliance report renders in French with correct accents
- [ ] Report signature validates
- [ ] English render works
- [ ] Diagnostics write to `REPORTS\` and `LOGS\`

---

## 9. If a release is bad

Do not delete the tag or the release. A version that reached anyone is part of
the record, and quietly removing it means someone running it has no way to find
out it was withdrawn.

Instead:

1. Mark the GitHub release as deprecated, naming the defect
2. Fix forward
3. Cut a PATCH release
4. Record both the defect and the fix in the changelog

---

## Related

- `VERSIONING.md` -- what each number means
- `CHANGELOG.md` -- what changed
- `DOCS/INSTALL.md` -- what the customer does with the zip
