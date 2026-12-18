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
