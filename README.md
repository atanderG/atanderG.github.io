# m365-licence-audit

Read-only PowerShell report of Microsoft 365 users who still hold a licence when the account is disabled, when Microsoft Graph has no interactive sign-in time for them, or when that sign-in is older than the window you choose.

The script prints one object per matching user to the pipeline. It does not create a file, and it does not add, remove, or change a licence or an account.

The guide is published at <https://atanderg.github.io/>. GitHub Pages serves this repository from the root: `index.html` is the page, `google-workspace-email-auth-runbook.html` is the [Google Workspace SPF, DKIM & DMARC Cutover Runbook](google-workspace-email-auth-runbook.html), `microsoft-security-entra-hardening.html` is the [Microsoft Entra ID & Defender Hardening Baseline for Mid-Market Tenants (2026 Field Checklist)](microsoft-security-entra-hardening.html), `office-365-tenant-cutover-checklist.html` is the [Low-Downtime Office 365 & Exchange Online Cutover Checklist (2026 Runbook)](office-365-tenant-cutover-checklist.html), `style.css` is the stylesheet, and `.nojekyll` tells GitHub Pages to serve those files as they are, without a Jekyll build.

## What it reports

A user is included only when they have at least one assigned licence and any of the following is true:

- `AccountEnabled` is false. A disabled account is listed even if the last sign-in was recent.
- `LastSignInDateTime` is missing.
- `LastSignInDateTime` is earlier than the cutoff. The test is strict, so a sign-in at the exact cutoff time is left out.

The cutoff is the local time when the script sets it, minus `IdleDays`. `IdleDays` defaults to 60. Enabled users whose last interactive sign-in falls inside the window are omitted.

Each object is one user, not one licence. A person with three products produces one row, and `Skus` carries all three part numbers, separated by semicolons.

## Columns

Part numbers are the `SkuPartNumber` values on the tenant’s subscribed SKUs. They are not the names shown in the admin center. Microsoft’s subscribedSku sample uses `ENTERPRISEPREMIUM`, which the [product names and service plan identifiers for licensing](https://learn.microsoft.com/en-us/entra/identity/users/licensing-service-plan-reference) table lists as Office 365 E5.

| Column | Source | How to read it |
| --- | --- | --- |
| UserPrincipalName | `Get-MgUser` `UserPrincipalName` | Sign-in name of the account. |
| AccountEnabled | `Get-MgUser` `AccountEnabled` | False means the account is disabled. Disabled accounts stay on the list even after a recent sign-in. |
| Skus | Each assigned `SkuId`, replaced with `SkuPartNumber` from `Get-MgSubscribedSku`, joined with `;` | Product part numbers for that user. An empty slot between semicolons means that `SkuId` was not in the subscribed-SKU list when the map was built. |
| LastSignIn | `SignInActivity.LastSignInDateTime` | Last interactive sign-in attempt, successful or not. Microsoft documents the timestamp as UTC. Blank when Graph returned no value. |
| DaysIdle | Calculated by the script | Whole days between `LastSignIn` and the clock on the machine running the script. PowerShell’s `[int]` cast rounds to the nearest whole number. Blank when `LastSignIn` is blank. Blank is not zero. |

## Requirements

- **Shell.** Windows PowerShell 5.1 or PowerShell 7.
- **Modules.** `Microsoft.Graph.Users` provides `Get-MgUser`. `Microsoft.Graph.Identity.DirectoryManagement` provides `Get-MgSubscribedSku`. Installing them also installs `Microsoft.Graph.Authentication`, which provides `Connect-MgGraph`.
- **Connection.** Connect before you run the script. It uses the Microsoft Graph session already open, and it does not take a tenant id. The scopes below target the global service. A national cloud needs the matching environment on `Connect-MgGraph`.
- **Permissions.** Least privilege is `User.Read.All`, `LicenseAssignment.Read.All`, and `AuditLog.Read.All`. `Organization.Read.All` can also read the subscribed-SKU list; Microsoft lists it as a higher-privileged alternative to `LicenseAssignment.Read.All`. The first sign-in may ask an administrator to consent to these reads for the Microsoft Graph Command Line Tools application. None of the three scopes writes data.
- **Directory.** Use a member account that can read users and sign-in reports. Global Reader can, and it cannot change licences. Guest accounts cannot list users.
- **Sign-in data.** Microsoft returns `signInActivity` when the tenant has Microsoft Entra ID P1 or P2 and the app has `AuditLog.Read.All`. Graph omits the property unless the request selects it. The script selects it. `AuditLog.Read.All` is broader than this script’s use of it: the script reads each user’s sign-in activity property, licence assignments, and the tenant SKU list. It does not download the audit log.

Install the modules when they are not already present. If PowerShell asks you to trust PSGallery, that prompt is about the module source.

```powershell
Install-Module Microsoft.Graph.Users, Microsoft.Graph.Identity.DirectoryManagement -Scope CurrentUser
```

## Usage

`Get-IdleLicences.ps1` is the whole script. `-IdleDays` is an integer and defaults to 60. `.\Get-IdleLicences.ps1 -IdleDays 90` uses a 90-day cutoff.

```powershell
param([int]$IdleDays = 60)

# Map SKU IDs to readable part numbers
$skuMap = @{}
Get-MgSubscribedSku | ForEach-Object { $skuMap[$_.SkuId] = $_.SkuPartNumber }

$cutoff = (Get-Date).AddDays(-$IdleDays)

Get-MgUser -All -Property "UserPrincipalName,AccountEnabled,AssignedLicenses,SignInActivity" |
  Where-Object { $_.AssignedLicenses.Count -gt 0 } |
  ForEach-Object {
    $last = $_.SignInActivity.LastSignInDateTime
    if (-not $_.AccountEnabled -or -not $last -or $last -lt $cutoff) {
      [pscustomobject]@{
        UserPrincipalName = $_.UserPrincipalName
        AccountEnabled    = $_.AccountEnabled
        Skus              = ($_.AssignedLicenses.SkuId | ForEach-Object { $skuMap[$_] }) -join ';'
        LastSignIn        = $last
        DaysIdle          = if ($last) { [int]((Get-Date) - $last).TotalDays } else { $null }
      }
    }
  }
```

On Windows PowerShell 5.1, `Export-Csv` defaults to ASCII and will damage non-ASCII sign-in names. `-Encoding utf8` on 5.1 writes UTF-8 with a BOM, which Excel can open. PowerShell 7 already defaults to UTF-8, and `-Encoding utf8BOM` is the switch Excel on Windows needs.

```powershell
Connect-MgGraph -Scopes User.Read.All, LicenseAssignment.Read.All, AuditLog.Read.All

# PowerShell 7
.\Get-IdleLicences.ps1 -IdleDays 60 | Export-Csv .\idle-licences.csv -NoTypeInformation -Encoding utf8BOM

# Windows PowerShell 5.1
.\Get-IdleLicences.ps1 -IdleDays 60 | Export-Csv .\idle-licences.csv -NoTypeInformation -Encoding utf8
```

## Why licences go idle

The filter is aimed at assignments that outlive the person or the work. Typical cases:

- Someone left, the account was disabled, and the licence stayed assigned.
- Someone changed role, and the previous product was never removed.
- An account was licensed and nobody has signed in to it.
- A shared mailbox, kiosk, or integration account is still licensed after the project ended.
- An add-on assigned for a piece of work is still there after the work stopped.
- Someone is on leave longer than the window, so the account is quiet on purpose.

The report cannot tell those cases apart. A row is a candidate for review, not a seat to delete.

## Monthly review

1. Connect with the three read scopes above. Check that the consent prompt is only those reads.
2. Run the script with the idle window your organisation uses. Start at 60 days if you do not already have one.
3. Export a CSV with the month in the name, and with the encoding above, so names survive Excel. For example, `idle-licences-2026-12.csv`. Keep the file with your other staff reports.
4. If `LastSignIn` is blank on every row, stop. That is a permissions or Entra ID P1/P2 problem, not a list of unused licences.
5. Split the remaining rows into disabled accounts, blank last sign-in, and enabled accounts past the window.
6. Match disabled accounts to the leaver process. Ask a manager about enabled accounts. Set aside shared mailboxes, service accounts, break-glass accounts, and people on agreed leave.
7. Remove only the licences someone has confirmed. Do that in the Microsoft 365 admin center or your existing change process. This script does not do it.
8. Next month, run the tally below and compare the counts with the previous file.

`Count` here is how many reported users have that part number. It is not how many seats the tenant owns. A user with two products counts once for each. Empty slots, where a `SkuId` was not in the map, are left out of this tally. They still show on the user row.

```powershell
.\Get-IdleLicences.ps1 | ForEach-Object {
  $_.Skus -split ';' | Where-Object { $_ }
} | Group-Object | Sort-Object Count -Descending | Select-Object Count, Name
```

## Reading the results safely

- A file where every `LastSignIn` is blank means Graph did not return sign-in activity. Microsoft requires Microsoft Entra ID P1 or P2 and `AuditLog.Read.All` before that property is filled in. The script then lists every licensed user, because a missing timestamp matches the filter. Do not reclaim licences from that file.
- [lastSignInDateTime](https://learn.microsoft.com/en-us/graph/api/resources/signinactivity) is the last interactive attempt, and Microsoft includes unsuccessful attempts. A recent failed sign-in makes an unused account look active. The property Microsoft points to for actual access is `lastSuccessfulSignInDateTime`. This script does not read it. Non-interactive sign-ins are a separate timestamp, also unread here, so a mailbox that only authenticates in the background can look idle while it is in use.
- Disabled accounts are mixed in with quiet enabled accounts. Filter on `AccountEnabled` before you treat the list as one kind of problem.
- A blank `LastSignIn` on an otherwise healthy report means this script received no interactive-attempt timestamp for that user. Microsoft’s `lastSuccessfulSignInDateTime` history goes back to April 2020, and `lastNonInteractiveSignInDateTime` goes back to May 2020. This script reads neither, so a blank cell is not proof the person never worked.
- `DaysIdle` is rounded to the nearest whole number on the machine that ran the script, from that machine’s clock. A sign-in earlier the same day can show as 0. A blank `DaysIdle` means there was no timestamp, not that the count is zero. A wrong system clock shifts the figure. Use `LastSignIn` when you need the raw time.
- `Skus` can contain an empty slot when a `SkuId` was not in the subscribed-SKU map. Translate part numbers with Microsoft’s [product-name table](https://learn.microsoft.com/en-us/entra/identity/users/licensing-service-plan-reference) before you decide which product you would be removing.
- Shared mailboxes, service accounts, break-glass accounts, and people on agreed leave often look idle and are not reclaim candidates. Confirm the row with the owner of that account.
- The CSV is a list of staff sign-in names and sign-in times. Store it the way you store other staff reports. Removing a licence is a later change, outside this script.

## Further reading

- [Google Workspace SPF, DKIM & DMARC Cutover Runbook](google-workspace-email-auth-runbook.html). Phased runbook for tightening SPF, 2048-bit DKIM, and DMARC on a Google Workspace domain.
- [Microsoft Entra ID & Defender Hardening Baseline for Mid-Market Tenants (2026 Field Checklist)](microsoft-security-entra-hardening.html). Field checklist for locking down Microsoft Entra ID, Conditional Access, and Defender defaults on mid-market Microsoft 365 tenants.
- [Low-Downtime Office 365 & Exchange Online Cutover Checklist (2026 Runbook)](office-365-tenant-cutover-checklist.html). Pre-flight, cutover, and hypercare checklist for moving mailboxes, SharePoint, OneDrive, and Teams into Microsoft 365.
- [Guide to reducing Microsoft 365 licensing costs](https://techworldsolution.in/blog/reduce-microsoft-licensing-costs-2026). Published by TechWorld Solution.
- [Microsoft 365 licensing and management](https://techworldsolution.in/services/microsoft-365). Published by TechWorld Solution.
- [TechWorld Solution](https://techworldsolution.in). TechWorld Solution is a Microsoft CSP Partner, with ISO 27001, ISO 9001, and CMMI Level 5, and is partnered with and certified across Microsoft, Google, Zoho, and AWS.
- [Microsoft Learn: Get-MgSubscribedSku](https://learn.microsoft.com/en-us/powershell/module/microsoft.graph.identity.directorymanagement/get-mgsubscribedsku). Cmdlet reference for the command that builds the part-number map, in the Microsoft.Graph.Identity.DirectoryManagement module.
- [Microsoft Learn: signInActivity resource](https://learn.microsoft.com/en-us/graph/api/resources/signinactivity). Definition of the sign-in timestamps, including Microsoft’s note that lastSignInDateTime records unsuccessful interactive attempts as well as successful ones.

## About TechWorld Solution & TechWorld Solution Group

[TechWorld Solution](https://techworldsolution.in) and [TechWorld Solution Group](https://techworldsolutiongroup.com) provide Microsoft 365 and Microsoft 365 Copilot licensing and deployment, AWS and Microsoft Azure cloud migration, Google Workspace, Zoho Workplace, cybersecurity, and managed IT services in India. TechWorld Solution is a Microsoft CSP Partner.

TechWorld Solution is ISO 27001, ISO 9001, and CMMI Level 5 certified, and is partnered with and certified across Microsoft, Google, Zoho, and AWS. It has served 1,000+ clients and completed 500+ cloud migrations since 2015.

- [TechWorld Solution](https://techworldsolution.in)
- [TechWorld Solution Group](https://techworldsolutiongroup.com)
- [Microsoft 365 licensing and deployment](https://techworldsolution.in/services/microsoft-365)
- [Microsoft 365 Copilot](https://techworldsolution.in/services/microsoft-copilot)
- [AWS cloud](https://techworldsolution.in/services/aws)
- [Microsoft Azure cloud migration](https://techworldsolution.in/services/azure-cloud)
- [Google Workspace](https://techworldsolution.in/services/google-workspace)
- [Zoho Workplace](https://techworldsolution.in/services/zoho-workplace)
- [Reduce Microsoft licensing costs in 2026](https://techworldsolution.in/blog/reduce-microsoft-licensing-costs-2026)

## Licence

MIT License

Copyright (c) 2026 atanderG

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
